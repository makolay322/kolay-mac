import Foundation

private let chunk = 64 * 1024

/// Serves one connection from a phone: pairing, or one operation of the paired phone.
struct Session {
    let connection: Connection
    let model: LinkModel

    func run() async {
        defer { connection.close() }
        do {
            let certificate = try await connection.open()
            connection.limitLifetime(20)
            try await serve(certificate)
        } catch let failure as Proto.Failure where failure.code == "bad_message" || failure.code == "too_large" {
            await connection.refuse(failure.code)
        } catch {
            // Only the kind of error: messages may quote content.
            NSLog("link: connection ended (\(type(of: error)))")
        }
    }

    private func serve(_ certificate: Data) async throws {
        let hello = try await connection.expect("hello")
        guard Proto.integer(hello["protocol"]) == Proto.version else { return await connection.refuse("version") }
        guard let features = hello["capabilities"] as? [String], let intent = hello["intent"] as? String,
              intent == "pair" || intent == "session" else { throw Proto.Failure("bad_message") }
        let name = String(try Proto.string(hello, "name", 0...64).unicodeScalars
            .filter { $0.properties.generalCategory != .control && $0.properties.generalCategory != .format }
            .map(Character.init))

        if intent == "pair" {
            if let refusal = await model.beginPairing() { return await connection.refuse(refusal) }
        } else if await model.pinned != certificate {
            return await connection.refuse("unpaired")
        }
        do {
            try await connection.send([
                "type": "hello", "protocol": Proto.version,
                "capabilities": ["clipboard", "notification", "file"], "name": model.name,
            ])
            if intent == "pair" {
                connection.limitLifetime(90)
                try await pair(certificate, name)
                await model.endPairing()
            } else {
                connection.limit = Proto.limit
                try await operate(certificate, Set(features))
            }
        } catch {
            if intent == "pair" { await model.endPairing() }
            throw error
        }
    }

    // MARK: - Pairing

    private func pair(_ certificate: Data, _ name: String) async throws {
        let phone = Proto.sha(certificate), desktop = Proto.sha(await model.certificate)
        let commit = try Proto.unhex32(try await connection.expect("pair_commit")["commit"])
        let nonce = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        try await connection.send(["type": "pair_nonce", "nonce": Proto.hex(nonce)])
        let revealed = try Proto.unhex32(try await connection.expect("pair_reveal")["nonce"])
        guard Proto.commit(phone: phone, desktop: desktop, phoneNonce: revealed) == commit else {
            throw Proto.Failure("bad_message")
        }
        let decision = await model.ask(
            Proto.code(phone: phone, desktop: desktop, phoneNonce: revealed, desktopNonce: nonce), name)

        // The phone may answer first; its refusal or silence must also end our question.
        let theirs = Task { () -> Bool in
            let reply = try? await connection.message(timeout: 60)
            let agreed = reply?["type"] as? String == "pair_confirm"
            if !agreed { await decision.resolve(false) }
            return agreed
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(60))
            await decision.resolve(false)
        }
        defer { timeout.cancel() }
        guard await decision.value() else { return await connection.refuse("rejected") }
        await model.waitingForPhone()
        try await connection.send(["type": "pair_confirm"])
        if await theirs.value { await model.paired(certificate, name) }
    }

    // MARK: - Paired operations

    private func operate(_ certificate: Data, _ features: Set<String>) async throws {
        let message = try await connection.message()
        let type = message["type"] as? String
        let feature = ["clip": "clipboard", "pull": "clipboard", "notification": "notification",
                       "file": "file", "pull_file": "file"][type ?? ""]
        guard type == "unpair" || feature.map(features.contains) == true,
              await model.pinned == certificate else { throw Proto.Failure("bad_message") }

        switch type {
        case "clip":
            let id = try Proto.string(message, "id", 1...64)
            let text = try Proto.string(message, "text", 1...Proto.textLimit)
            guard Proto.validText(text) else { throw Proto.Failure("too_large") }
            await model.received(text)
            try await connection.send(["type": "ack", "id": id])
        case "pull":
            guard let clip = await model.pendingText else { return try await connection.send(["type": "empty"]) }
            try await connection.send(["type": "clip", "id": clip.id, "text": clip.text])
            guard try await connection.expect("ack")["id"] as? String == clip.id else { throw Proto.Failure("bad_message") }
            await model.delivered(text: clip.id)
        case "notification":
            let id = try Proto.string(message, "id", 1...64)
            let package = try Proto.string(message, "package", 1...255)
            let title = try Proto.string(message, "title", 0...256)
            let body = try Proto.string(message, "body", 0...2048)
            guard !(title + body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Proto.Failure("bad_message")
            }
            await model.notify(package: package, title: title, body: body)
            try await connection.send(["type": "ack", "id": id])
        case "file":
            connection.limitLifetime(nil)
            try await receiveFile(certificate, message)
        case "pull_file":
            connection.limitLifetime(nil)
            try await sendFile()
        case "unpair":
            try await connection.send(["type": "ack", "id": ""])
            await model.forget()
        default:
            throw Proto.Failure("bad_message")
        }
    }

    private func receiveFile(_ certificate: Data, _ message: [String: Any]) async throws {
        let id = try Proto.string(message, "id", 1...64)
        guard let name = message["filename"] as? String, Proto.validFileName(name),
              let size = Proto.integer(message["size"]), size >= 0 else { throw Proto.Failure("bad_message") }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let free = try? downloads.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free < Int64(size) { return await connection.refuse("rejected") }
        let incoming: Incoming
        do { incoming = try Incoming(in: downloads) } catch { return await connection.refuse("rejected") }

        await model.report(.receiving(name))
        do {
            try await connection.send(["type": "ready", "id": id])
            var left = size
            while left > 0 {
                let data = try await connection.read(min(chunk, left))
                try incoming.write(data)
                left -= data.count
            }
            guard try await connection.expect("end")["id"] as? String == id,
                  await model.pinned == certificate else { throw Proto.Failure("bad_message") }
            let file = try incoming.publish(as: name)
            await model.received(file: file)
        } catch {
            await model.report(.failed)
            throw error
        }
        try await connection.send(["type": "ack", "id": id])
    }

    private func sendFile() async throws {
        guard let file = await model.pendingFile else { return try await connection.send(["type": "empty"]) }
        let descriptor = open(file.url.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return try await connection.send(["type": "empty"]) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)

        try await connection.send(["type": "file", "id": file.id, "filename": file.name, "size": file.size])
        guard try await connection.expect("ready")["id"] as? String == file.id else { throw Proto.Failure("bad_message") }
        var left = file.size
        while left > 0 {
            // A source that shrank or grew ends the connection without `end`.
            guard let data = try handle.read(upToCount: min(chunk, left)), !data.isEmpty else {
                throw Proto.Failure("closed")
            }
            try await connection.write(data)
            left -= data.count
        }
        guard try handle.read(upToCount: 1)?.isEmpty != false else { throw Proto.Failure("closed") }
        try await connection.send(["type": "end", "id": file.id])
        guard try await connection.expect("ack")["id"] as? String == file.id else { throw Proto.Failure("bad_message") }
        await model.delivered(file: file.id)
    }
}
