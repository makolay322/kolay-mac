import Foundation
import Network
import Security

/// One accepted TLS connection. Every wait has a limit; running into it cancels the connection.
final class Connection {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "kolay.link.connection")
    private var lifetime: DispatchWorkItem?
    var limit = Proto.preLimit

    init(_ connection: NWConnection) { self.connection = connection }

    private func deadline(_ seconds: Double) -> DispatchWorkItem {
        let work = DispatchWorkItem { [connection] in connection.cancel() }
        queue.asyncAfter(deadline: .now() + seconds, execute: work)
        return work
    }

    /// Finishes the handshake and returns the other side's certificate.
    func open() async throws -> Data {
        let timeout = deadline(10)
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { [connection] state in
                let result: Result<Void, Error>
                switch state {
                case .ready: result = .success(())
                case .failed(let error): result = .failure(error)
                case .cancelled: result = .failure(Proto.Failure("timeout"))
                default: return
                }
                connection.stateUpdateHandler = nil
                done.resume(with: result)
            }
            connection.start(queue: queue)
        }
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata
        else { throw Proto.Failure("tls") }
        var chain: [Data] = []
        sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) {
            chain.append(SecCertificateCopyData(sec_certificate_copy_ref($0).takeRetainedValue()) as Data)
        }
        guard let certificate = chain.first else { throw Proto.Failure("tls") }
        return certificate
    }

    /// Caps the whole operation; file transfers lift it and rely on the per-read limit.
    func limitLifetime(_ seconds: Double?) {
        lifetime?.cancel()
        lifetime = seconds.map(deadline)
    }

    func read(_ count: Int, timeout: Double = 10) async throws -> Data {
        let timer = deadline(timeout)
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data, data.count == count { done.resume(returning: data) }
                else { done.resume(throwing: error ?? Proto.Failure("closed")) }
            }
        }
    }

    func message(timeout: Double = 10) async throws -> [String: Any] {
        let length = try await read(4, timeout: timeout).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0 else { throw Proto.Failure("bad_message") }
        // Checked before anything is allocated for it.
        guard length <= limit else { throw Proto.Failure("too_large") }
        return try Proto.parse(try await read(length))
    }

    func expect(_ type: String, timeout: Double = 10) async throws -> [String: Any] {
        let message = try await message(timeout: timeout)
        guard message["type"] as? String == type else { throw Proto.Failure("bad_message") }
        return message
    }

    func write(_ data: Data) async throws {
        let timer = deadline(10)
        defer { timer.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    func send(_ message: [String: Any]) async throws { try await write(try Proto.frame(message)) }

    func refuse(_ code: String) async { try? await send(["type": "error", "code": code]) }

    /// Sends what is left, then closes.
    func close() {
        lifetime?.cancel()
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [connection] _ in connection.cancel() })
        queue.asyncAfter(deadline: .now() + 2) { [connection] in connection.cancel() }
    }
}
