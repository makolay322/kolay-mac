import Foundation
import Security

/// This Mac's P-256 key and its self-signed certificate. The key is a file only this user can
/// read, not a keychain item: for an app without an Apple team the keychain asks for the login
/// password again after every update. macOS has no public call that makes a certificate, so the
/// few DER fields are written here.
struct Identity {
    let identity: SecIdentity
    let certificate: Data

    /// `saved` is the certificate from last time; a new identity is made if its key is gone.
    static func load(_ saved: Data?, keyFile: URL) throws -> Identity {
        if let saved, let raw = try? Data(contentsOf: keyFile),
           let certificate = SecCertificateCreateWithData(nil, saved as CFData),
           let key = SecKeyCreateWithData(raw as CFData, attributes as CFDictionary, nil),
           let identity = SecIdentityCreate(nil, certificate, key) {
            return Identity(identity: identity, certificate: saved)
        }
        return try create(keyFile)
    }

    private static let attributes: [String: Any] = [
        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits as String: 256,
        kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
    ]

    private static func create(_ keyFile: URL) throws -> Identity {
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?,
              let raw = SecKeyCopyExternalRepresentation(key, &error) as Data? else {
            throw error!.takeRetainedValue()
        }
        try? FileManager.default.removeItem(at: keyFile)
        guard FileManager.default.createFile(atPath: keyFile.path, contents: raw,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw Proto.Failure("key file")
        }

        let ecdsa = sequence(oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let name = sequence(der(0x31, sequence(oid([0x55, 0x04, 0x03]), der(0x0C, Data("Kolay Link".utf8)))))
        let curve = sequence(oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]),
                             oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]))
        var serial = Data([0x01])
        serial.append(contentsOf: (0..<8).map { _ in UInt8.random(in: 0...255) })
        let body = sequence(
            der(0xA0, der(0x02, Data([2]))), // version 3
            der(0x02, serial),
            ecdsa,
            name,
            sequence(der(0x17, Data("700101000000Z".utf8)), der(0x18, Data("21000101000000Z".utf8))),
            name,
            sequence(curve, der(0x03, Data([0]) + point))
        )
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, body as CFData,
                                                    &error) as Data? else { throw error!.takeRetainedValue() }
        let bytes = sequence(body, ecdsa, der(0x03, Data([0]) + signature))
        guard let certificate = SecCertificateCreateWithData(nil, bytes as CFData),
              let identity = SecIdentityCreate(nil, certificate, key) else { throw Proto.Failure("certificate") }
        return Identity(identity: identity, certificate: bytes)
    }

    private static func der(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        let count = content.count
        if count < 0x80 {
            out.append(UInt8(count))
        } else if count < 0x100 {
            out.append(contentsOf: [0x81, UInt8(count)])
        } else {
            out.append(contentsOf: [0x82, UInt8(count >> 8), UInt8(count & 0xFF)])
        }
        return out + content
    }

    private static func sequence(_ parts: Data...) -> Data { der(0x30, parts.reduce(Data(), +)) }
    private static func oid(_ bytes: [UInt8]) -> Data { der(0x06, Data(bytes)) }
}
