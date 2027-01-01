import CryptoKit
import Foundation

/// Wire format of docs/link/PROTOCOL.md in kolay-apps. Everything read here is hostile input.
enum Proto {
    static let version = 1
    static let preLimit = 4096
    static let limit = 2 * 1024 * 1024
    static let textLimit = 262_144
    static let depth = 4
    static let defaultPort: UInt16 = 47821
    static let service = "_kolaylink._tcp"

    struct Failure: Error {
        let code: String
        init(_ code: String) { self.code = code }
    }

    static func sha(_ parts: Data...) -> Data {
        var hash = SHA256()
        parts.forEach { hash.update(data: $0) }
        return Data(hash.finalize())
    }

    static func commit(phone: Data, desktop: Data, phoneNonce: Data) -> Data {
        sha(Data("kolaylink-commit-v1".utf8), phone, desktop, phoneNonce)
    }

    static func code(phone: Data, desktop: Data, phoneNonce: Data, desktopNonce: Data) -> String {
        let digest = sha(Data("kolaylink-code-v1".utf8), phone, desktop, phoneNonce, desktopNonce)
        let value = digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return String(format: "%06d", Int(value % 1_000_000))
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    static func unhex32(_ value: Any?) throws -> Data {
        guard let text = value as? String, text.utf8.count == 64,
              text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Failure("bad_message")
        }
        var data = Data()
        var rest = Substring(text)
        while !rest.isEmpty {
            data.append(UInt8(rest.prefix(2), radix: 16)!)
            rest = rest.dropFirst(2)
        }
        return data
    }

    static func frame(_ message: [String: Any]) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes])
        var length = UInt32(body.count).bigEndian
        return Data(bytes: &length, count: 4) + body
    }

    static func parse(_ body: Data) throws -> [String: Any] {
        // Strict UTF-8 first: the JSON reader would also guess UTF-16 and UTF-32.
        guard String(data: body, encoding: .utf8) != nil, !body.contains(0) else { throw Failure("bad_message") }
        try checkDepth(body)
        guard let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              message["type"] is String else { throw Failure("bad_message") }
        return message
    }

    /// Refuses deep nesting before the parser recurses into it.
    static func checkDepth(_ body: Data) throws {
        var level = 0
        var quoted = false
        var escaped = false
        for byte in body {
            if quoted {
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { quoted = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): quoted = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                level += 1
                if level > depth { throw Failure("bad_message") }
            case UInt8(ascii: "}"), UInt8(ascii: "]"): level -= 1
            default: break
            }
        }
    }

    /// A JSON integer; booleans and fractions are not.
    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(number), number.compare(NSNumber(value: Int.max)) != .orderedDescending
        else { return nil }
        return number.intValue
    }

    /// A string of `range` UTF-16 code units, as the protocol counts them.
    static func string(_ message: [String: Any], _ key: String, _ range: ClosedRange<Int>) throws -> String {
        guard let text = message[key] as? String, range.contains(text.utf16.count) else { throw Failure("bad_message") }
        return text
    }

    static func validText(_ text: String) -> Bool { !text.isEmpty && text.utf8.count <= textLimit }

    /// One plain file name: never a path.
    static func validFileName(_ name: String) -> Bool {
        let forbidden = "/\\:*?\"<>|".unicodeScalars
        guard (1...180).contains(name.utf8.count), name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.hasPrefix("."), !name.hasSuffix(".") else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            let category = scalar.properties.generalCategory
            return category != .control && category != .format && !forbidden.contains(scalar)
        }
    }

    static func selfTest() {
        let phone = sha(Data("phone-certificate".utf8)), desktop = sha(Data("desktop-certificate".utf8))
        let first = Data(0..<32), second = Data(32..<64)
        precondition(hex(phone) == "e83dc6621a725ebb1ccf39108ac75d3da8324c336fcdadd6e895d0bbbbdc7ff9")
        precondition(hex(desktop) == "57c60f8e9c4b4dcc0beacd513034249d9b98e5a85f8d5038535a387d804d1043")
        precondition(hex(commit(phone: phone, desktop: desktop, phoneNonce: first))
            == "4d4fa41bfee572e7cb02e41c0e3341e93f41daf1da908cb68097fd8a6a68a3ed")
        precondition(code(phone: phone, desktop: desktop, phoneNonce: first, desktopNonce: second) == "592454")
        precondition(hex(try! frame(["type": "pull"])) == "0000000f7b2274797065223a2270756c6c227d")
        precondition(validFileName("rapor.pdf") && validFileName(String(repeating: "ü", count: 90)))
        for bad in ["", ".", "..", ".x", " x", "x.", "x ", "/abs", "a/b", "a\\b", "x:y", "a\0", "a\u{202E}b",
                    String(repeating: "ü", count: 91)] {
            precondition(!validFileName(bad), "accepted \(bad.debugDescription)")
        }
        precondition((try? parse(Data(#"{"type":"x","a":[[[[1]]]]}"#.utf8))) == nil)
        precondition(integer(try! parse(Data(#"{"type":"x","n":1.0}"#.utf8))["n"]) == nil)
        precondition(integer(try! parse(Data(#"{"type":"x","n":true}"#.utf8))["n"]) == nil)
        print("link protocol: ok")
    }
}
