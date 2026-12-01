// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CommonCrypto
import CryptoKit
import Foundation
import Security

// Zenith fork: LocalSend's device identity. The protocol runs over HTTPS with
// a self-signed certificate, and the certificate's SHA-256 (uppercase hex) is
// the device's fingerprint. Zenith makes one the first time LocalSend turns on
// (an ECDSA P-256 key and a certificate signed by it, written here in DER) and
// keeps both as an owner-only file (ZenithSecretStore), never in the keychain:
// a self-signed build would be asked for keychain access after every rebuild.
//
// Network.framework needs a SecIdentity for its TLS server. Without the
// keychain the only public way to one is a PKCS#12 imported in memory
// (`kSecImportToMemoryOnly`, macOS 15), so the identity is wrapped in a
// PKCS#12 built here, in memory, with a throwaway password. On macOS 14
// LocalSend speaks plain HTTP, which the protocol also allows.
//
// Pure apart from `secIdentity`, and compiled into the tests.

/// A minimal DER writer: just the types a certificate and a PKCS#12 need.
enum LocalSendDER {
    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }

    static func length(_ count: Int) -> [UInt8] {
        guard count >= 0x80 else { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var value = count
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    static func sequence(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func sequence(of parts: [[UInt8]]) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func set(_ parts: [UInt8]...) -> [UInt8] { tlv(0x31, parts.flatMap { $0 }) }
    static func octetString(_ bytes: [UInt8]) -> [UInt8] { tlv(0x04, bytes) }
    static func bitString(_ bytes: [UInt8]) -> [UInt8] { tlv(0x03, [0] + bytes) }
    static func utf8String(_ text: String) -> [UInt8] { tlv(0x0C, Array(text.utf8)) }
    static let null: [UInt8] = [0x05, 0x00]

    /// `[n] EXPLICIT`, constructed context-specific.
    static func explicit(_ number: UInt8, _ content: [UInt8]) -> [UInt8] { tlv(0xA0 | number, content) }

    /// A non-negative INTEGER from big-endian bytes: no redundant leading
    /// zeros, and one zero ahead of a high bit so it stays positive.
    static func integer(_ bytes: [UInt8]) -> [UInt8] {
        var trimmed = Array(bytes.drop { $0 == 0 })
        if trimmed.isEmpty { trimmed = [0] }
        if trimmed[0] & 0x80 != 0 { trimmed.insert(0, at: 0) }
        return tlv(0x02, trimmed)
    }

    static func integer(_ value: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = max(0, value)
        repeat {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        } while rest > 0
        return integer(bytes)
    }

    /// An OBJECT IDENTIFIER from its dotted form.
    static func oid(_ dotted: String) -> [UInt8] {
        let arcs = dotted.split(separator: ".").compactMap { UInt64($0) }
        guard arcs.count >= 2 else { return tlv(0x06, []) }
        var body: [UInt8] = base128(arcs[0] * 40 + arcs[1])
        for arc in arcs.dropFirst(2) { body += base128(arc) }
        return tlv(0x06, body)
    }

    private static func base128(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(value & 0x7F)]
        var rest = value >> 7
        while rest > 0 {
            bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
            rest >>= 7
        }
        return bytes
    }

    /// UTCTime through 2049, GeneralizedTime after, as RFC 5280 asks.
    static func time(_ date: Date) -> [UInt8] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? 2026
        let rest = String(format: "%02d%02d%02d%02d%02dZ", parts.month ?? 1, parts.day ?? 1, parts.hour ?? 0,
                          parts.minute ?? 0, parts.second ?? 0)
        if year < 2050 { return tlv(0x17, Array((String(format: "%02d", year % 100) + rest).utf8)) }
        return tlv(0x18, Array((String(format: "%04d", year) + rest).utf8))
    }
}

/// The certificate and key a LocalSend device presents.
struct LocalSendIdentity: Equatable {
    /// The certificate, DER.
    let certificate: Data
    /// The P-256 private key's raw representation (32 bytes).
    let privateKey: Data

    /// The common name in the certificate. LocalSend peers know each other by
    /// fingerprint, so the name carries nothing; theirs say "LocalSend User".
    static let commonName = "LocalSend User"
    /// How long the certificate is valid. Peers check the dates, so the start
    /// sits a day back for a clock that runs a little behind.
    static let validYears = 20

    var fingerprint: String { LocalSendFingerprint.of(certificate: certificate) }

    /// A new key and its self-signed certificate.
    static func generate(now: Date = Date()) -> LocalSendIdentity? {
        let key = P256.Signing.PrivateKey()
        guard let certificate = selfSignedCertificate(key: key, now: now) else { return nil }
        return LocalSendIdentity(certificate: certificate, privateKey: key.rawRepresentation)
    }

    /// An X.509 v3 certificate for `key`, signed by it with ECDSA-SHA256.
    static func selfSignedCertificate(key: P256.Signing.PrivateKey, now: Date = Date()) -> Data? {
        var serial = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, serial.count, &serial) == errSecSuccess else { return nil }
        serial[0] &= 0x7F
        let algorithm = LocalSendDER.sequence(LocalSendDER.oid("1.2.840.10045.4.3.2")) // ecdsa-with-SHA256
        let name = LocalSendDER.sequence(LocalSendDER.set(LocalSendDER.sequence(
            LocalSendDER.oid("2.5.4.3"), LocalSendDER.utf8String(commonName))))
        let notBefore = now.addingTimeInterval(-24 * 60 * 60)
        let notAfter = Calendar(identifier: .gregorian).date(byAdding: .year, value: validYears, to: now)
            ?? now.addingTimeInterval(Double(validYears) * 365 * 24 * 60 * 60)
        let tbs = LocalSendDER.sequence(
            LocalSendDER.explicit(0, LocalSendDER.integer(2)), // v3
            LocalSendDER.integer(serial),
            algorithm,
            name,
            LocalSendDER.sequence(LocalSendDER.time(notBefore), LocalSendDER.time(notAfter)),
            name,
            Array(key.publicKey.derRepresentation)) // SubjectPublicKeyInfo
        guard let signature = try? key.signature(for: Data(tbs)) else { return nil }
        return Data(LocalSendDER.sequence(tbs, algorithm, LocalSendDER.bitString(Array(signature.derRepresentation))))
    }

    // MARK: Storage

    /// The JSON kept in ZenithSecretStore: base64 of each part.
    var stored: String {
        let object = ["certificate": certificate.base64EncodedString(), "key": privateKey.base64EncodedString()]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    init(certificate: Data, privateKey: Data) {
        self.certificate = certificate
        self.privateKey = privateKey
    }

    /// Reads `stored` back; nil for anything damaged or not matching its key.
    init?(stored: String) {
        guard let data = stored.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let certificate = object["certificate"].flatMap({ Data(base64Encoded: $0) }),
              let key = object["key"].flatMap({ Data(base64Encoded: $0) }),
              let signing = try? P256.Signing.PrivateKey(rawRepresentation: key),
              SecCertificateCreateWithData(nil, certificate as CFData) != nil,
              Self.certificate(certificate, holds: signing.publicKey)
        else { return nil }
        self.init(certificate: certificate, privateKey: key)
    }

    /// Whether the certificate carries this public key.
    static func certificate(_ der: Data, holds publicKey: P256.Signing.PublicKey) -> Bool {
        let spki = Array(publicKey.derRepresentation)
        let bytes = Array(der)
        guard spki.count <= bytes.count else { return false }
        for start in 0...(bytes.count - spki.count) where bytes[start] == spki[0] {
            if Array(bytes[start..<(start + spki.count)]) == spki { return true }
        }
        return false
    }

    // MARK: PKCS#12

    /// The identity as a PKCS#12: a shrouded key bag (the PKCS#8 key under
    /// pbeWithSHAAnd3-KeyTripleDES-CBC, the one key encryption every reader
    /// takes; Security ignores a plain key bag) and a certificate bag sharing
    /// a local key id, under a SHA-1 HMAC keyed from `password` (RFC 7292).
    func pkcs12(password: String, salt: [UInt8], iterations: Int = 2048) -> Data? {
        guard let key = try? P256.Signing.PrivateKey(rawRepresentation: privateKey) else { return nil }
        let keyID = Array(Insecure.SHA1.hash(data: certificate))
        let attributes = LocalSendDER.set(LocalSendDER.sequence(
            LocalSendDER.oid("1.2.840.113549.1.9.21"), LocalSendDER.set(LocalSendDER.octetString(keyID))))
        let encryptionKey = LocalSendPKCS12.deriveKey(password: password, salt: salt, id: 1, iterations: iterations, length: 24)
        let iv = LocalSendPKCS12.deriveKey(password: password, salt: salt, id: 2, iterations: iterations, length: 8)
        guard let shrouded = LocalSendPKCS12.tripleDES(Array(key.derRepresentation), key: encryptionKey, iv: iv) else {
            return nil
        }
        let keyBag = LocalSendDER.sequence(
            LocalSendDER.oid("1.2.840.113549.1.12.10.1.2"), // pkcs8ShroudedKeyBag
            LocalSendDER.explicit(0, LocalSendDER.sequence(
                LocalSendDER.sequence(LocalSendDER.oid("1.2.840.113549.1.12.1.3"),
                                      LocalSendDER.sequence(LocalSendDER.octetString(salt),
                                                            LocalSendDER.integer(iterations))),
                LocalSendDER.octetString(shrouded))),
            attributes)
        let certBag = LocalSendDER.sequence(
            LocalSendDER.oid("1.2.840.113549.1.12.10.1.3"),
            LocalSendDER.explicit(0, LocalSendDER.sequence(
                LocalSendDER.oid("1.2.840.113549.1.9.22.1"),
                LocalSendDER.explicit(0, LocalSendDER.octetString(Array(certificate))))),
            attributes)
        let data = "1.2.840.113549.1.7.1"
        func contentInfo(_ safeContents: [UInt8]) -> [UInt8] {
            LocalSendDER.sequence(LocalSendDER.oid(data), LocalSendDER.explicit(0, LocalSendDER.octetString(safeContents)))
        }
        let authenticatedSafe = LocalSendDER.sequence(contentInfo(LocalSendDER.sequence(certBag)),
                                                      contentInfo(LocalSendDER.sequence(keyBag)))
        let macKey = LocalSendPKCS12.deriveKey(password: password, salt: salt, id: 3, iterations: iterations, length: 20)
        let mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: authenticatedSafe, using: SymmetricKey(data: macKey)))
        let macData = LocalSendDER.sequence(
            LocalSendDER.sequence(LocalSendDER.sequence(LocalSendDER.oid("1.3.14.3.2.26"), LocalSendDER.null),
                                  LocalSendDER.octetString(mac)),
            LocalSendDER.octetString(salt),
            LocalSendDER.integer(iterations))
        return Data(LocalSendDER.sequence(
            LocalSendDER.integer(3),
            LocalSendDER.sequence(LocalSendDER.oid(data), LocalSendDER.explicit(0, LocalSendDER.octetString(authenticatedSafe))),
            macData))
    }

    /// The identity for a TLS server or client, imported in memory only.
    /// Nil before macOS 15, where only the keychain could hold it.
    func secIdentity() -> SecIdentity? {
        guard #available(macOS 15.0, *) else { return nil }
        var salt = [UInt8](repeating: 0, count: 16)
        var secret = [UInt8](repeating: 0, count: 18)
        guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess,
              SecRandomCopyBytes(kSecRandomDefault, secret.count, &secret) == errSecSuccess else { return nil }
        let password = Data(secret).base64EncodedString()
        guard let blob = pkcs12(password: password, salt: salt) else { return nil }
        let options: [String: Any] = [kSecImportExportPassphrase as String: password,
                                      kSecImportToMemoryOnly as String: true]
        var items: CFArray?
        guard SecPKCS12Import(blob as CFData, options as CFDictionary, &items) == errSecSuccess,
              let list = items as? [[String: Any]],
              let first = list.first?[kSecImportItemIdentity as String] else { return nil }
        return (first as! SecIdentity)
    }
}

/// RFC 7292 appendix B.2: the PKCS#12 key derivation, with SHA-1.
enum LocalSendPKCS12 {
    /// 3DES-CBC with PKCS#7 padding, for the shrouded key bag.
    static func tripleDES(_ plain: [UInt8], key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard key.count == kCCKeySize3DES, iv.count == kCCBlockSize3DES else { return nil }
        var output = [UInt8](repeating: 0, count: plain.count + kCCBlockSize3DES)
        var written = 0
        let capacity = output.count
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithm3DES), CCOptions(kCCOptionPKCS7Padding),
                             key, key.count, iv, plain, plain.count, &output, capacity, &written)
        guard status == kCCSuccess else { return nil }
        return Array(output.prefix(written))
    }

    static func deriveKey(password: String, salt: [UInt8], id: UInt8, iterations: Int, length: Int) -> [UInt8] {
        let u = 20, v = 64
        // The password as a BMPString with its two zero bytes at the end.
        var passwordBytes: [UInt8] = []
        for unit in password.utf16 { passwordBytes += [UInt8(unit >> 8), UInt8(unit & 0xFF)] }
        passwordBytes += [0, 0]
        func stretched(_ bytes: [UInt8]) -> [UInt8] {
            guard !bytes.isEmpty else { return [] }
            let total = v * ((bytes.count + v - 1) / v)
            return (0..<total).map { bytes[$0 % bytes.count] }
        }
        let diversifier = [UInt8](repeating: id, count: v)
        var input = stretched(salt) + stretched(passwordBytes)
        var output: [UInt8] = []
        let rounds = (length + u - 1) / u
        for _ in 0..<rounds {
            var digest = Array(Insecure.SHA1.hash(data: diversifier + input))
            for _ in 1..<max(1, iterations) { digest = Array(Insecure.SHA1.hash(data: digest)) }
            output += digest
            let block = (0..<v).map { digest[$0 % u] }
            for start in stride(from: 0, to: input.count, by: v) {
                // input[start..<start+v] += block + 1, as big-endian numbers.
                var carry = 1
                for index in stride(from: v - 1, through: 0, by: -1) {
                    let sum = Int(input[start + index]) + Int(block[index]) + carry
                    input[start + index] = UInt8(sum & 0xFF)
                    carry = sum >> 8
                }
            }
        }
        return Array(output.prefix(length))
    }
}

/// The fingerprint LocalSend peers compare: SHA-256 of the DER certificate,
/// uppercase hex, as the official app writes it.
enum LocalSendFingerprint {
    static func of(certificate: Data) -> String {
        SHA256.hash(data: certificate).map { String(format: "%02X", $0) }.joined()
    }

    /// Two fingerprints are the same device whatever the case.
    static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs, !lhs.isEmpty else { return false }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    /// The first characters in groups of four, for Settings: "3F2A 91C0 …".
    static func short(_ fingerprint: String, groups: Int = 4) -> String {
        let characters = Array(fingerprint.uppercased().filter { $0.isHexDigit })
        let count = min(characters.count, groups * 4)
        return stride(from: 0, to: count, by: 4)
            .map { String(characters[$0..<min($0 + 4, count)]) }
            .joined(separator: " ")
    }

    /// A random fingerprint for plain HTTP, where there is no certificate.
    static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02X", $0) }.joined()
    }
}
