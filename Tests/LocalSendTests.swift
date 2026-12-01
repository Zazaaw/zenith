// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation
import Security

/// Zenith fork: LocalSend. The settings (off by default, the PIN never in
/// backups); the protocol's messages as the official app writes them; the
/// devices and their glyphs; safe names for what arrives; the fingerprint,
/// the certificate and the in-memory PKCS#12; HTTP heads and bodies; the PIN
/// gate; the words; the notices and the drop zone. Then the real server and
/// client against each other on 127.0.0.1 with a port the system picks:
/// accept, decline, PIN, busy, cancel, bad tokens and checksums, and TLS
/// with the fingerprint pinned. Never port 53317, never the network.
enum LocalSendTests {
    static func run(_ suite: TestSuite) {
        suite.run("localsend settings") { settings(suite) }
        suite.run("localsend messages") { messages(suite) }
        suite.run("localsend devices") { devices(suite) }
        suite.run("localsend naming") { naming(suite) }
        suite.run("localsend identity") { identity(suite) }
        suite.run("localsend http parsing") { parsing(suite) }
        suite.run("localsend pin gate") { pinGate(suite) }
        suite.run("localsend words") { words(suite) }
        suite.run("localsend notices and drop zone") { island(suite) }
        suite.run("localsend loopback transfer") { loopback(suite) }
        suite.run("localsend loopback refusals") { refusals(suite) }
        suite.run("localsend loopback tls") { tls(suite) }
    }

    // MARK: Settings

    private static func settings(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.localsend"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        suite.expect(!LocalSendDefaults.isEnabled(in: defaults), "off until its page turns it on")
        suite.expect(LocalSendDefaults.alias(in: defaults, computerName: "Faiz’s MacBook Pro") == "Faiz’s MacBook Pro",
                     "the Mac's own name until another is chosen")
        defaults.set("  Studio  ", forKey: LocalSendDefaults.alias)
        suite.expect(LocalSendDefaults.alias(in: defaults, computerName: "Mac") == "Studio", "a chosen name, trimmed")
        suite.expect(LocalSendText.alias("", computerName: "") == "Mac"
                        && LocalSendText.alias(String(repeating: "x", count: 80), computerName: "").count == 40,
                     "never empty, at most 40 characters")
        suite.expect(LocalSendDefaults.pin(in: defaults) == nil, "no PIN by default")
        defaults.set(" 4821 ", forKey: LocalSendDefaults.pin)
        suite.expect(LocalSendDefaults.pin(in: defaults) == "4821", "a PIN, trimmed")
        suite.expect(LocalSendText.isValidPIN("4821") && LocalSendText.isValidPIN("abcd-1234")
                        && !LocalSendText.isValidPIN("123") && !LocalSendText.isValidPIN("12 34")
                        && !LocalSendText.isValidPIN(String(repeating: "1", count: 13)),
                     "4 to 12 characters without spaces")
        let downloads = URL(fileURLWithPath: "/Users/test/Downloads", isDirectory: true)
        suite.expect(LocalSendDefaults.saveFolder(in: defaults, downloads: downloads, exists: { _ in true }) == downloads,
                     "Downloads by default")
        defaults.set("/Volumes/Gone/Inbox", forKey: LocalSendDefaults.saveFolder)
        suite.expect(LocalSendDefaults.saveFolder(in: defaults, downloads: downloads, exists: { _ in false }) == downloads,
                     "a chosen folder that is gone falls back to Downloads")
        suite.expect(LocalSendDefaults.saveFolder(in: defaults, downloads: downloads, exists: { _ in true }).path
                        == "/Volumes/Gone/Inbox", "a chosen folder that exists")
        suite.expect(LocalSendDefaults.backupKeys.contains(LocalSendDefaults.enabled)
                        && LocalSendDefaults.backupKeys.contains(LocalSendDefaults.alias)
                        && !LocalSendDefaults.backupKeys.contains(LocalSendDefaults.pin),
                     "the switch and the name travel with backups, the PIN never")
        let exported = SettingsBackupSupport.exportKeys()
        suite.expect(exported.contains(LocalSendDefaults.enabled) && !exported.contains(LocalSendDefaults.pin),
                     "the settings backup carries LocalSend's keys, not its PIN")
        suite.expect(LocalSendDefaults.enabled.hasPrefix("zenith"), "Zenith's own key namespace")
    }

    // MARK: Messages

    private static func messages(_ suite: TestSuite) {
        // As the protocol's README writes them, comments taken out.
        let announce = Data("""
        {"alias":"Nice Orange","version":"2.0","deviceModel":"Samsung","deviceType":"mobile",
         "fingerprint":"random string","port":53317,"protocol":"https","download":true,"announce":true}
        """.utf8)
        let info = LocalSendMessages.decode(LocalSendDeviceInfo.self, from: announce)
        suite.expect(info?.alias == "Nice Orange" && info?.scheme == .https && info?.port == 53317
                        && info?.announce == true && info?.type == .mobile && info?.isValid == true,
                     "an announcement as the official app sends it")
        let odd = Data(#"{"alias":"Box","version":"2.1","deviceType":"toaster","port":"53318","protocol":"ftp"}"#.utf8)
        let oddInfo = LocalSendMessages.decode(LocalSendDeviceInfo.self, from: odd)
        suite.expect(oddInfo?.type == .desktop && oddInfo?.port == 53318 && oddInfo?.scheme == nil
                        && oddInfo?.fingerprint == nil,
                     "unknown types read as desktop, a port as text still counts, an unknown protocol is nil")
        suite.expect(LocalSendMessages.decode(LocalSendDeviceInfo.self, from: Data(#"{"alias":"Old","version":"1.9"}"#.utf8))?
                        .isValid == false
                     && LocalSendMessages.decode(LocalSendDeviceInfo.self, from: Data(#"{"version":"2.0"}"#.utf8))?
                        .isValid == false,
                     "another major version or no name is not a device to list")
        let ours = LocalSendDeviceInfo(alias: "Mac", deviceModel: "Mac", deviceType: "desktop", fingerprint: "AB",
                                       port: 53317, scheme: .https, download: false, announce: true)
        let encoded = String(decoding: LocalSendMessages.encode(ours), as: UTF8.self)
        suite.expect(encoded.contains(#""protocol":"https""#) && encoded.contains(#""announce":true"#)
                        && !encoded.contains("scheme") && encoded.contains(#""version":"2.1""#),
                     "this Mac's message spells \"protocol\" and its version: \(encoded)")
        suite.expect(LocalSendMessages.decode(LocalSendDeviceInfo.self, from: LocalSendMessages.encode(ours)) == ours,
                     "what Zenith writes it reads back")

        let prepare = Data("""
        {"info":{"alias":"Nice Orange","version":"2.0","deviceModel":"Samsung","deviceType":"mobile",
          "fingerprint":"random string","port":53317,"protocol":"https","download":true},
         "files":{"some file id":{"id":"some file id","fileName":"my image.png","size":324242,"fileType":"image/jpeg",
            "sha256":"*sha256 hash*","preview":"*preview data*",
            "metadata":{"modified":"2021-01-01T12:34:56Z","accessed":"2021-01-01T12:34:56Z"}},
          "another file id":{"id":"another file id","fileName":"another image.jpg","size":1234,"fileType":"image/jpeg",
            "sha256":"*sha256 hash*","preview":"*preview data*"}}}
        """.utf8)
        let request = LocalSendMessages.decode(LocalSendPrepareUpload.self, from: prepare)
        suite.expect(request?.files.count == 2 && request?.files["some file id"]?.size == 324242
                        && request?.files["some file id"]?.metadata?.modified == "2021-01-01T12:34:56Z"
                        && request.flatMap(LocalSendMessages.validated) != nil,
                     "prepare-upload from the README decodes and is sound")
        var mismatched = request
        mismatched?.files["some file id"]?.id = "else"
        suite.expect(mismatched.flatMap(LocalSendMessages.validated) == nil, "a file whose id differs from its key is refused")
        var empty = request
        empty?.files = [:]
        suite.expect(empty.flatMap(LocalSendMessages.validated) == nil, "a request with no files is refused")
        var negative = request
        negative?.files["another file id"]?.size = -1
        suite.expect(negative.flatMap(LocalSendMessages.validated) == nil, "a negative size is refused")
        var nameless = request
        nameless?.files["another file id"]?.fileName = "../.."
        suite.expect(nameless.flatMap(LocalSendMessages.validated) == nil, "a name that is only dots is refused")
        let reply = LocalSendPrepareUploadReply(sessionId: "s", files: ["a": "t"])
        suite.expect(String(decoding: LocalSendMessages.encode(reply), as: UTF8.self) == #"{"files":{"a":"t"},"sessionId":"s"}"#,
                     "the reply as the spec shows it")
        suite.expect(LocalSendMessages.decode(LocalSendPrepareUpload.self, from: Data("not json".utf8)) == nil
                        && LocalSendMessages.decode(LocalSendDeviceInfo.self,
                                                    from: Data(count: LocalSendMessages.maximumJSONBytes + 1)) == nil,
                     "garbage and oversized bodies decode to nothing")
        suite.expect(LocalSendProtocol.Route(path: "/api/localsend/v2/prepare-upload") == .prepareUpload
                        && LocalSendProtocol.Route(path: "/api/localsend/v1/info") == nil
                        && LocalSendProtocol.Route.upload.path == "/api/localsend/v2/upload",
                     "the v2 routes")
        suite.expect(LocalSendProtocol.port == 53317 && LocalSendProtocol.multicastHost == "224.0.0.167",
                     "the protocol's defaults")
    }

    // MARK: Devices

    private static func devices(_ suite: TestSuite) {
        suite.expect(LocalSendDeviceType(raw: "mobile").symbol(model: "Samsung") == "iphone"
                        && LocalSendDeviceType(raw: "mobile").symbol(model: "iPad") == "ipad"
                        && LocalSendDeviceType(raw: "desktop").symbol(model: "Windows") == "pc"
                        && LocalSendDeviceType(raw: "desktop").symbol(model: "macOS") == "laptopcomputer"
                        && LocalSendDeviceType(raw: nil).symbol(model: nil) == "desktopcomputer"
                        && LocalSendDeviceType(raw: "WEB").symbol(model: nil) == "globe"
                        && LocalSendDeviceType(raw: "headless").symbol(model: nil) == "terminal"
                        && LocalSendDeviceType(raw: "server").symbol(model: nil) == "server.rack",
                     "each type has its glyph, refined by the model")
        let peer = LocalSendDeviceInfo(alias: " Pixel 8 ", deviceModel: "Google", deviceType: "mobile",
                                       fingerprint: "ABCDEF", port: 53317, scheme: .https)
        let device = LocalSendDevice.from(peer, host: "192.168.1.24", own: "123456")
        suite.expect(device?.alias == "Pixel 8" && device?.host == "192.168.1.24" && device?.scheme == .https
                        && device?.symbol == "iphone", "a device from its message and address")
        suite.expect(LocalSendDevice.from(peer, host: "10.0.0.2", own: "abcdef") == nil,
                     "this Mac's own announcement, whatever the case, is not a device")
        var noPrint = peer
        noPrint.fingerprint = nil
        suite.expect(LocalSendDevice.from(noPrint, host: "10.0.0.2", own: "x") == nil, "no fingerprint, nothing to know it by")
        var badPort = peer
        badPort.port = 99999
        badPort.scheme = nil
        let fallback = LocalSendDevice.from(badPort, host: "10.0.0.2", own: "x")
        suite.expect(fallback?.port == 53317 && fallback?.scheme == .https, "a bad port and a missing protocol take the defaults")

        var list = LocalSendDeviceList()
        let now = Date()
        let a = LocalSendDevice.from(peer, host: "192.168.1.24", own: "x", now: now)!
        var bInfo = peer
        bInfo.alias = "Anna's PC"
        bInfo.fingerprint = "FFFF"
        let b = LocalSendDevice.from(bInfo, host: "192.168.1.30", own: "x", now: now)!
        suite.expect(list.update(a) && list.update(b) && !list.update(a), "new devices change the list, the same one again does not")
        var moved = a
        moved.host = "192.168.1.99"
        suite.expect(list.update(moved) && list.devices.count == 2 && list.devices.first?.host == "192.168.1.99",
                     "a device at a new address replaces itself")
        suite.expect(list.sorted.map(\.alias) == ["Anna's PC", "Pixel 8"], "listed by name")
        list.prune(now: now.addingTimeInterval(LocalSendDeviceList.lifetime + 1))
        suite.expect(list.devices.isEmpty, "a device silent for ten minutes drops out")
    }

    // MARK: Naming

    private static func naming(_ suite: TestSuite) {
        suite.expect(LocalSendNaming.components(of: "photo.jpg") == ["photo.jpg"]
                        && LocalSendNaming.components(of: "Trip/day 1/IMG_1.jpg") == ["Trip", "day 1", "IMG_1.jpg"],
                     "a name, and a folder the sender kept")
        suite.expect(LocalSendNaming.components(of: "../../etc/passwd") == ["etc", "passwd"]
                        && LocalSendNaming.components(of: "/abs/file") == ["abs", "file"]
                        && LocalSendNaming.components(of: "a\\..\\b.txt") == ["a", "b.txt"]
                        && LocalSendNaming.components(of: "./././x") == ["x"],
                     "nothing climbs out of the save folder")
        suite.expect(LocalSendNaming.components(of: "a:b.txt") == ["a-b.txt"]
                        && LocalSendNaming.components(of: "bad\u{0}name\u{7}.txt") == ["badname.txt"]
                        && LocalSendNaming.components(of: "..") == [] && LocalSendNaming.components(of: "") == [],
                     "colons, control characters and dots-only names")
        let long = String(repeating: "é", count: 300) + ".jpeg"
        let shortened = LocalSendNaming.components(of: long).first ?? ""
        suite.expect(shortened.utf8.count <= 255 && shortened.hasSuffix(".jpeg"), "a long name fits, extension kept")
        var taken: Set<String> = ["photo.jpg", "photo 2.jpg", "README", ".bashrc", "backup.tar.gz"]
        suite.expect(LocalSendNaming.unique("photo.jpg") { taken.contains($0) } == "photo 3.jpg"
                        && LocalSendNaming.unique("new.png") { taken.contains($0) } == "new.png"
                        && LocalSendNaming.unique("README") { taken.contains($0) } == "README 2"
                        && LocalSendNaming.unique(".bashrc") { taken.contains($0) } == ".bashrc 2"
                        && LocalSendNaming.unique("backup.tar.gz") { taken.contains($0) } == "backup 2.tar.gz",
                     "never overwrite: \"name 2.ext\", the next free number")
        taken.insert("my file. v2")
        suite.expect(LocalSendNaming.unique("my file. v2") { taken.contains($0) } == "my file. v2 2",
                     "a dot before a space is no extension")
        suite.expect(LocalSendFormat.displayName("Trip/day 1/IMG_1.jpg") == "IMG_1.jpg", "the name a person recognises")
    }

    // MARK: Identity

    private static func identity(_ suite: TestSuite) {
        suite.expect(LocalSendDER.integer(0x80) == [0x02, 0x02, 0x00, 0x80] && LocalSendDER.integer(3) == [0x02, 0x01, 0x03]
                        && LocalSendDER.integer([0, 0, 1]) == [0x02, 0x01, 0x01],
                     "integers stay positive and minimal")
        suite.expect(LocalSendDER.length(127) == [0x7F] && LocalSendDER.length(128) == [0x81, 0x80]
                        && LocalSendDER.length(300) == [0x82, 0x01, 0x2C], "short and long lengths")
        suite.expect(LocalSendDER.oid("1.2.840.113549") == [0x06, 0x06, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D]
                        && LocalSendDER.oid("2.5.4.3") == [0x06, 0x03, 0x55, 0x04, 0x03], "object identifiers")
        let date2030 = Date(timeIntervalSince1970: 1_893_456_000) // 2030-01-01
        let date2060 = Date(timeIntervalSince1970: 2_840_140_800) // 2060-01-01
        suite.expect(LocalSendDER.time(date2030) == LocalSendDER.tlv(0x17, Array("300101000000Z".utf8))
                        && LocalSendDER.time(date2060) == LocalSendDER.tlv(0x18, Array("20600101000000Z".utf8)),
                     "UTCTime through 2049, GeneralizedTime after")

        guard let identity = LocalSendIdentity.generate() else { return suite.expect(false, "an identity is made") }
        let certificate = SecCertificateCreateWithData(nil, identity.certificate as CFData)
        suite.expect(certificate != nil && (certificate.map { SecCertificateCopySubjectSummary($0) as String? } ?? nil)
                        == LocalSendIdentity.commonName, "Security reads the certificate")
        let expected = SHA256.hash(data: identity.certificate).map { String(format: "%02X", $0) }.joined()
        suite.expect(identity.fingerprint == expected && identity.fingerprint.count == 64
                        && identity.fingerprint == identity.fingerprint.uppercased(),
                     "the fingerprint is the DER's SHA-256 in uppercase hex, as the official app writes it")
        if let key = certificate.flatMap(SecCertificateCopyKey),
           let tbsEnd = Self.signedPart(of: identity.certificate) {
            let signature = Self.signature(of: identity.certificate)
            suite.expect(SecKeyVerifySignature(key, .ecdsaSignatureMessageX962SHA256, tbsEnd as CFData,
                                               signature as CFData, nil),
                         "the certificate is signed by its own key")
        } else {
            suite.expect(false, "the certificate's key and signature are readable")
        }
        suite.expect(LocalSendIdentity(stored: identity.stored) == identity, "the stored form reads back")
        suite.expect(LocalSendIdentity(stored: "{}") == nil && LocalSendIdentity(stored: "nonsense") == nil,
                     "a damaged file is no identity")
        if let other = LocalSendIdentity.generate() {
            let swapped = LocalSendIdentity(certificate: identity.certificate, privateKey: other.privateKey)
            suite.expect(LocalSendIdentity(stored: swapped.stored) == nil, "a key that does not match its certificate is refused")
        }
        suite.expect(LocalSendFingerprint.short("3f2a91c0aabbccddeeff") == "3F2A 91C0 AABB CCDD"
                        && LocalSendFingerprint.matches("abCD", "ABcd") && !LocalSendFingerprint.matches(nil, "x")
                        && !LocalSendFingerprint.matches("", ""), "fingerprints shown short and compared whatever the case")
        suite.expect(LocalSendFingerprint.random().count == 64, "a random fingerprint for plain HTTP")
        if #available(macOS 15.0, *) {
            suite.expect(identity.secIdentity() != nil, "the PKCS#12 built in memory imports as an identity")
        } else {
            suite.expect(identity.secIdentity() == nil, "before macOS 15 there is no identity outside the keychain")
        }
        suite.expect(LocalSendPKCS12.deriveKey(password: "a", salt: [1, 2], id: 3, iterations: 1, length: 20).count == 20
                        && LocalSendPKCS12.deriveKey(password: "a", salt: [1, 2], id: 1, iterations: 2, length: 24)
                        != LocalSendPKCS12.deriveKey(password: "a", salt: [1, 2], id: 2, iterations: 2, length: 24),
                     "the key derivation differs by purpose")
    }

    /// The TBSCertificate's bytes: the first element of the outer SEQUENCE.
    private static func signedPart(of der: Data) -> Data? {
        let bytes = Array(der)
        guard bytes.count > 4, bytes[0] == 0x30 else { return nil }
        let outerHeader = bytes[1] & 0x80 == 0 ? 2 : 2 + Int(bytes[1] & 0x7F)
        let start = outerHeader
        guard bytes[start] == 0x30 else { return nil }
        let lengthByte = bytes[start + 1]
        var length = 0, header = 2
        if lengthByte & 0x80 == 0 { length = Int(lengthByte) } else {
            let count = Int(lengthByte & 0x7F)
            for index in 0..<count { length = length << 8 | Int(bytes[start + 2 + index]) }
            header += count
        }
        return Data(bytes[start..<(start + header + length)])
    }

    /// The signature: the BIT STRING's content after its unused-bits byte.
    private static func signature(of der: Data) -> Data {
        let bytes = Array(der)
        guard let bitString = bytes.lastIndex(where: { $0 == 0x03 }) else { return Data() }
        // The BIT STRING is the certificate's last element; find it from its length.
        var index = bitString
        while index > 0 {
            if bytes[index] == 0x03, index + 2 < bytes.count, Int(bytes[index + 1]) + index + 2 == bytes.count {
                return Data(bytes[(index + 3)...])
            }
            index -= 1
        }
        return Data()
    }

    // MARK: HTTP

    private static func parsing(_ suite: TestSuite) {
        let raw = Data("POST /api/localsend/v2/upload?sessionId=a%20b&fileId=1&token=x+y HTTP/1.1\r\nHost: 1.2.3.4\r\nContent-Length: 5\r\nX-A: 1\r\nx-a: 2\r\n\r\nhello".utf8)
        let end = LocalSendHTTPParser.headEnd(in: raw)
        let head = end.flatMap { LocalSendHTTPParser.request(raw.prefix($0)) }
        suite.expect(head?.method == "POST" && head?.path == "/api/localsend/v2/upload"
                        && head?.query == ["sessionId": "a b", "fileId": "1", "token": "x y"]
                        && head?.contentLength == 5 && head?.headers["x-a"] == "1, 2" && head?.framing == .length(5),
                     "a request head: path, decoded query, headers by lowercase name")
        suite.expect(LocalSendHTTPParser.request(Data("GARBAGE\r\n\r\n".utf8)) == nil
                        && LocalSendHTTPParser.request(Data("GET / HTTP/2\r\n\r\n".utf8)) == nil
                        && LocalSendHTTPParser.headEnd(in: Data("GET / HTTP/1.1\r\n".utf8)) == nil,
                     "malformed or unfinished heads are not requests")
        let response = LocalSendHTTPParser.response(Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8))
        suite.expect(response?.status == 204 && response?.framing == LocalSendBodyReader.Framing.none,
                     "204 carries no body")
        suite.expect(LocalSendHTTPParser.response(Data("HTTP/1.1 200 OK\r\n\r\n".utf8))?.framing == .untilClose,
                     "a response without a length runs until the connection closes")
        suite.expect(LocalSendHTTPParser.queryString([("sessionId", "a b"), ("pin", "1&2")]) == "sessionId=a%20b&pin=1%262",
                     "query values are encoded")

        var length = LocalSendBodyReader(.length(5))
        let first = length.feed(Data("hel".utf8)), second = length.feed(Data("loGET".utf8))
        suite.expect(first.body == Data("hel".utf8) && !first.finished && second.body == Data("lo".utf8) && second.finished
                        && second.leftover == Data("GET".utf8), "a body by length, the next request left over")

        let chunked = Data("5;ext=1\r\nhello\r\n6\r\n world\r\n0\r\nTrailer: x\r\n\r\nNEXT".utf8)
        var whole = LocalSendBodyReader(.chunked)
        let all = whole.feed(chunked)
        suite.expect(all.body == Data("hello world".utf8) && all.finished && all.leftover == Data("NEXT".utf8),
                     "chunks with an extension and a trailer")
        var bytewise = LocalSendBodyReader(.chunked)
        var body = Data(), done = false
        for byte in chunked.prefix(chunked.count - 4) {
            let step = bytewise.feed(Data([byte]))
            body.append(step.body)
            done = done || step.finished
        }
        suite.expect(body == Data("hello world".utf8) && done, "chunks arriving a byte at a time")
        var bad = LocalSendBodyReader(.chunked)
        suite.expect(bad.feed(Data("zz\r\n".utf8)).failed, "a chunk size that is not hex fails")
        var missingEnd = LocalSendBodyReader(.chunked)
        suite.expect(missingEnd.feed(Data("2\r\nabXY".utf8)).failed, "data running past its chunk fails")
        var close = LocalSendBodyReader(.untilClose)
        suite.expect(close.feed(Data("abc".utf8)).body == Data("abc".utf8) && close.closed(), "a body until close")
        var cut = LocalSendBodyReader(.length(10))
        _ = cut.feed(Data("abc".utf8))
        suite.expect(!cut.closed(), "a body cut short by the connection is not finished")

        let serialized = String(decoding: LocalSendHTTPResponse.json(Data("{}".utf8)).serialized(keepAlive: true), as: UTF8.self)
        suite.expect(serialized == "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: keep-alive\r\n\r\n{}",
                     "a JSON response")
        let request = String(decoding: LocalSendHTTPResponse.requestHead(method: "POST", target: "/x?y=1", host: "fe80::1",
                                                                         port: 53317, contentLength: 0), as: UTF8.self)
        suite.expect(request.hasPrefix("POST /x?y=1 HTTP/1.1\r\nHost: [fe80::1]:53317\r\n")
                        && request.contains("Content-Length: 0\r\n") && request.hasSuffix("\r\n\r\n"),
                     "a request head, IPv6 hosts in brackets")
        suite.expect(LocalSendPeerAddress.normalized("::ffff:192.168.1.5") == "192.168.1.5"
                        && LocalSendPeerAddress.normalized("fe80::1%en0") == "fe80::1", "addresses written plainly")
    }

    private static func pinGate(_ suite: TestSuite) {
        var gate = LocalSendPinGate()
        suite.expect(gate.check(pin: nil, given: nil, host: "a", now: 0) == .allowed, "no PIN, no question")
        suite.expect(gate.check(pin: "4821", given: nil, host: "a", now: 0) == .required, "a PIN asked for")
        suite.expect(gate.check(pin: "4821", given: "4821", host: "a", now: 0) == .allowed, "the right PIN")
        let wrong = (1...4).map { _ in gate.check(pin: "4821", given: "0000", host: "b", now: 1) }
        suite.expect(wrong.allSatisfy { $0 == .wrong }, "four wrong guesses")
        suite.expect(gate.check(pin: "4821", given: "0000", host: "b", now: 1) == .locked
                        && gate.check(pin: "4821", given: "4821", host: "b", now: 30) == .locked,
                     "the fifth locks the address out, even for the right PIN")
        suite.expect(gate.check(pin: "4821", given: "4821", host: "c", now: 30) == .allowed, "other addresses are not locked")
        suite.expect(gate.check(pin: "4821", given: "4821", host: "b", now: 1 + LocalSendPinGate.lockout) == .allowed,
                     "a minute later it may try again")
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        let text = ZenithStrings.localSend(.enUS)
        suite.expect(LocalSendFormat.size(0) == "0 bytes" && LocalSendFormat.size(1) == "1 byte"
                        && LocalSendFormat.size(830) == "830 bytes" && LocalSendFormat.size(12_400) == "12 KB"
                        && LocalSendFormat.size(3_240_000) == "3.2 MB" && LocalSendFormat.size(12_000_000) == "12 MB"
                        && LocalSendFormat.size(240_000_000) == "240 MB" && LocalSendFormat.size(1_400_000_000) == "1.4 GB"
                        && LocalSendFormat.size(999_999) == "1 MB",
                     "sizes in Finder's units")
        let one = [LocalSendFileInfo(id: "1", fileName: "DCIM/IMG_2041.jpg", size: 3_240_000, fileType: "image/jpeg")]
        let many = one + [LocalSendFileInfo(id: "2", fileName: "notes.pdf", size: 5_060_000, fileType: "application/pdf"),
                          LocalSendFileInfo(id: "3", fileName: "a.txt", size: 100_000, fileType: "text/plain")]
        let single = LocalSendFormat.request(sender: "Pixel 8", files: one, text: text)
        suite.expect(single.title == "Pixel 8 wants to send a file" && single.subtitle == "IMG_2041.jpg · 3.2 MB",
                     "one file: \(single)")
        let several = LocalSendFormat.request(sender: "Pixel 8", files: many, text: text)
        suite.expect(several.title == "Pixel 8 wants to send 3 files" && several.subtitle == "a.txt and 2 more · 8.4 MB",
                     "three files: \(several)")
        let all = LocalSendFormat.received(sender: "Pixel 8", saved: ["a", "b", "c"], expected: 3, folder: "Downloads", text: text)
        suite.expect(all.title == "3 files from Pixel 8" && all.subtitle == "in Downloads", "all in: \(all)")
        let lone = LocalSendFormat.received(sender: "Pixel 8", saved: ["a.jpg"], expected: 1, folder: "Downloads", text: text)
        suite.expect(lone.title == "a.jpg from Pixel 8", "one in: \(lone)")
        let part = LocalSendFormat.received(sender: "Pixel 8", saved: ["a"], expected: 3, folder: "Inbox", text: text)
        suite.expect(part.title == "Transfer from Pixel 8 stopped" && part.subtitle == "1 of 3 saved · in Inbox", "partly: \(part)")
        let none = LocalSendFormat.received(sender: "Pixel 8", saved: [], expected: 2, folder: "Downloads", text: text)
        suite.expect(none.subtitle == text.nothingSaved, "nothing in")
        let sent = LocalSendFormat.sent(device: "Studio PC", files: 2, firstName: "a", bytes: 2_000, text: text)
        suite.expect(sent.title == "Sent 2 files to Studio PC" && sent.subtitle == "2 KB", "sent: \(sent)")
        suite.expect(LocalSendFormat.percent(sent: 50, total: 200) == 25 && LocalSendFormat.percent(sent: 0, total: 0) == 0
                        && LocalSendFormat.percent(sent: 300, total: 200) == 100, "percent, clamped")
        suite.expect(LocalSendFormat.summary(files: 1, bytes: 1_000, text: text) == "1 file · 1 KB"
                        && LocalSendFormat.progress(sent: 3_200_000, total: 12_400_000, text: text) == "3.2 MB of 12.4 MB",
                     "the panel's lines")
        suite.expect(text.failure(.refused(500)) == "It answered 500" && text.nearbyCount(1) == "1 device nearby"
                        && text.nearbyCount(3) == "3 devices nearby", "failures and counts")
        suite.expect(text.all.allSatisfy { !$0.isEmpty } && text.all.count > 60,
                     "every string is written (\(text.all.count))")
        suite.expect(ZenithStrings.localSend(.ja).title == "LocalSend" && LocalSendSearch.aliases.contains("kirim file"),
                     "English everywhere, found by Indonesian words")
    }

    private static func island(_ suite: TestSuite) {
        let request = ZenithNotice(kind: .localSendRequest, key: ZenithNoticeKey.localSendRequest("s1"),
                                   title: "Pixel 8 wants to send a file", subtitle: "a.jpg · 3 MB",
                                   glyph: .symbol("iphone", .hex(0x60A5FA)),
                                   accessory: .choice(primary: "Accept", secondary: "Decline"),
                                   action: .localSendRequest("s1"))
        suite.expect(request.priority == 3 && request.duration == 30 && ZenithNoticeQueue.lifetime(.localSendRequest) == 120,
                     "a request ranks with a meeting, stays 30 s and waits as long as its sender")
        suite.expect(ZenithNotice.Kind.localSend.priority == 1 && ZenithNoticeTiming.duration(.localSend) == 5
                        && ZenithNoticeKey.localSend("receive.x") != ZenithNoticeKey.localSendRequest("x"),
                     "an ending is a quiet notice of its own")
        var queue = ZenithNoticeQueue()
        _ = queue.enqueue(request, now: 0)
        suite.expect(queue.enqueue(request, now: 1) == .coalesced && queue.pending.count == 1,
                     "the same request asks once")

        suite.expect(NotchDropTarget.localSend.zenithTitle(.enUS) == "LocalSend"
                        && NotchDropTarget.localSend.zenithSymbol == "paperplane"
                        && !NotchDropTarget.localSend.isPhotoAction
                        && NotchPhotoAction(target: .localSend) == nil, "the drop zone's name and glyph")
        suite.expect(ZenithDropZones.defaultOrder.last == .localSend,
                     "LocalSend joins the zones at the end, as in a list saved before it")
        let old = ZenithDropZones(encoded: "files,airDrop,media,transform,removeBackground,overlay")
        suite.expect(old.isOn(.localSend) && old.order.last == .localSend,
                     "a list saved before LocalSend gets it at the end, on")
        suite.expect(ZenithDropZones.standard.targets(for: .otherFiles, localSend: true) == [.files, .airDrop, .localSend]
                        && ZenithDropZones.standard.targets(for: .otherFiles) == [.files, .airDrop],
                     "file drags get the zone only while LocalSend offers it")
        suite.expect(!ZenithDropZones.standard.setting(.localSend, on: false).isOn(.localSend)
                        && ZenithDropZones.standard.canTurnOff(.localSend), "the zone has its own switch")
        let domain = "com.vorssaint.tests.localsend-zone"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        suite.expect(!LocalSendDropZone.isEnabled(in: defaults), "no zone while LocalSend is off")
        defaults.set(true, forKey: LocalSendDefaults.enabled)
        suite.expect(LocalSendDropZone.isEnabled(in: defaults), "the zone once LocalSend is on")
        defaults.set(ZenithDropZones.standard.setting(.localSend, on: false).encoded, forKey: ZenithDropZones.defaultsKey)
        suite.expect(!LocalSendDropZone.isEnabled(in: defaults), "and gone with its switch off")
    }

    // MARK: Loopback

    /// A receiver on 127.0.0.1 at a port the system picks, saving to a
    /// temporary folder, answering as each test says.
    private final class Loop {
        let queue = DispatchQueue(label: "com.vorssaint.tests.localsend")
        let folder: URL
        let receiver: LocalSendReceiver
        let server: LocalSendServer
        private(set) var port: UInt16 = 0
        private let lock = NSLock()
        private var _asked: [LocalSendIncoming] = []
        private var _results: [LocalSendReceiveResult] = []
        private var _withdrawn: [String] = []
        private var _peers: [String] = []
        /// What to answer; nil leaves the question open.
        var answer: (LocalSendIncoming) -> Bool? = { _ in true }
        let finished = DispatchSemaphore(value: 0)
        let withdrawnSignal = DispatchSemaphore(value: 0)
        let askedSignal = DispatchSemaphore(value: 0)

        var asked: [LocalSendIncoming] { lock.withLock { _asked } }
        var results: [LocalSendReceiveResult] { lock.withLock { _results } }
        var withdrawn: [String] { lock.withLock { _withdrawn } }
        var peers: [String] { lock.withLock { _peers } }

        init?(pin: String? = nil, identity: SecIdentity? = nil, fingerprint: String = "RECEIVER") {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("zenith-localsend-tests-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let info = LocalSendDeviceInfo(alias: "Test Mac", deviceModel: "Mac", deviceType: "desktop",
                                           fingerprint: fingerprint, port: 0, scheme: identity == nil ? .http : .https,
                                           download: false)
            receiver = LocalSendReceiver(queue: queue, configuration: .init(info: info, pin: pin, folder: folder))
            server = LocalSendServer(queue: queue) { [receiver] head, peer in receiver.route(head, peer) }
            receiver.ask = { [weak self] incoming, decide in
                guard let self else { return }
                self.lock.withLock { self._asked.append(incoming) }
                self.askedSignal.signal()
                if let choice = self.answer(incoming) { decide(choice) }
            }
            receiver.onFinished = { [weak self] result in
                guard let self else { return }
                self.lock.withLock { self._results.append(result) }
                self.finished.signal()
            }
            receiver.withdrawn = { [weak self] id in
                guard let self else { return }
                self.lock.withLock { self._withdrawn.append(id) }
                self.withdrawnSignal.signal()
            }
            receiver.onPeer = { [weak self] info, _ in
                guard let self else { return }
                self.lock.withLock { self._peers.append(info.alias) }
            }
            let ready = DispatchSemaphore(value: 0)
            var bound: UInt16 = 0
            server.start(port: 0, host: "127.0.0.1", identity: identity) { result in
                if case .success(let port) = result { bound = port }
                ready.signal()
            }
            guard ready.wait(timeout: .now() + 10) == .success, bound != 0, bound != LocalSendProtocol.port else {
                return nil
            }
            port = bound
        }

        func target(scheme: LocalSendScheme = .http, fingerprint: String? = nil) -> LocalSendTarget {
            LocalSendTarget(host: "127.0.0.1", port: Int(port), scheme: scheme, fingerprint: fingerprint)
        }

        func stop() {
            server.stop()
            queue.sync {}
            try? FileManager.default.removeItem(at: folder)
        }

        /// Runs `job` until `until` holds for a state, or 15 s pass.
        func run(_ job: LocalSendSendJob, pin: String? = nil,
                 until: @escaping (LocalSendSendJob.State) -> Bool = { $0.isFinal }) -> LocalSendSendJob.State? {
            let done = DispatchSemaphore(value: 0)
            var reached: LocalSendSendJob.State?
            job.onChange = { state in
                guard reached == nil, until(state) else { return }
                reached = state
                done.signal()
            }
            job.start(pin: pin)
            guard done.wait(timeout: .now() + 15) == .success else { return nil }
            return queue.sync { reached }
        }

        /// One request, waited for.
        func call(_ method: String, _ path: String, query: [(String, String)] = [], body: Data? = nil,
                  target: LocalSendTarget? = nil) -> (status: Int, body: Data)? {
            let done = DispatchSemaphore(value: 0)
            var outcome: (status: Int, body: Data)?
            let call = LocalSendClientCall(target: target ?? self.target(), method: method, path: path, query: query,
                                           body: body.map { .data($0, contentType: "application/json") } ?? .none,
                                           queue: queue, timeout: 10)
            call.start(identity: nil) { result in
                if case .success(let response) = result { outcome = response }
                done.signal()
            }
            _ = done.wait(timeout: .now() + 12)
            return queue.sync { outcome }
        }
    }

    private static let sender = LocalSendDeviceInfo(alias: "Tester", deviceModel: "Linux", deviceType: "desktop",
                                                    fingerprint: "SENDER", port: 53317, scheme: .http)

    /// Files to send: a picture, a folder with a note inside, an empty file.
    private static func sampleFiles() -> (root: URL, urls: [URL], picture: Data, note: Data)? {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenith-localsend-source-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Trip/day 1", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        var picture = Data(count: 700_000)
        picture.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        let note = Data("see you at the station".utf8)
        let pictureURL = root.appendingPathComponent("photo.jpg")
        let emptyURL = root.appendingPathComponent("empty.txt")
        guard (try? picture.write(to: pictureURL)) != nil,
              (try? note.write(to: folder.appendingPathComponent("note.txt"))) != nil,
              (try? Data().write(to: emptyURL)) != nil else { return nil }
        return (root, [pictureURL, root.appendingPathComponent("Trip", isDirectory: true), emptyURL], picture, note)
    }

    private static func loopback(_ suite: TestSuite) {
        guard let loop = Loop(), let files = sampleFiles() else { return suite.expect(false, "a loopback receiver and files") }
        defer {
            loop.stop()
            try? FileManager.default.removeItem(at: files.root)
        }
        suite.expect(loop.port != LocalSendProtocol.port, "the tests never take port 53317")
        let register = loop.call("POST", LocalSendProtocol.Route.register.path, body: LocalSendMessages.encode(sender))
        let registered = register.flatMap { LocalSendMessages.decode(LocalSendDeviceInfo.self, from: $0.body) }
        suite.expect(register?.status == 200 && registered?.alias == "Test Mac" && registered?.fingerprint == "RECEIVER"
                        && loop.peers.contains("Tester"),
                     "register: the receiver learns the sender and answers with itself")
        let info = loop.call("GET", LocalSendProtocol.Route.info.path)
        suite.expect(info?.status == 200 && String(decoding: info?.body ?? Data(), as: UTF8.self).contains("Test Mac"),
                     "info answers with this device")
        suite.expect(loop.call("GET", "/nothing")?.status == 404, "an unknown path is 404")

        // Something already in the folder keeps its name and content.
        let existing = Data("older".utf8)
        try? existing.write(to: loop.folder.appendingPathComponent("photo.jpg"))
        try? FileManager.default.createDirectory(at: loop.folder.appendingPathComponent("Trip"), withIntermediateDirectories: true)
        let outgoing = LocalSendOutgoingFile.collect(files.urls)
        suite.expect(outgoing.map(\.info.fileName).sorted() == ["Trip/day 1/note.txt", "empty.txt", "photo.jpg"]
                        && outgoing.allSatisfy { !$0.info.id.isEmpty }
                        && outgoing.first { $0.info.fileName == "photo.jpg" }?.info.fileType == "image/jpeg",
                     "folders are sent as their files, named as the LocalSend app names them")
        let job = LocalSendSendJob(files: outgoing, target: loop.target(), ours: sender, identity: nil, queue: loop.queue)
        var progress: [Int64] = []
        let state = loop.run(job) { state in
            if case .sending(let sent, _) = state { progress.append(sent) }
            return state.isFinal
        }
        suite.expect(state == .done, "the send ends done (\(String(describing: state)))")
        suite.expect(loop.finished.wait(timeout: .now() + 5) == .success, "the receiver reports the transfer")
        let asked = loop.asked.first
        suite.expect(asked?.sender.alias == "Tester" && asked?.files.count == 3 && asked?.host == "127.0.0.1",
                     "the person was asked who and what")
        let result = loop.results.first
        suite.expect(result?.saved.count == 3 && result?.expected == 3 && result?.stopped == false
                        && result?.sender == "Tester", "every file saved")
        let folder = loop.folder
        suite.expect((try? Data(contentsOf: folder.appendingPathComponent("photo 2.jpg"))) == files.picture
                        && (try? Data(contentsOf: folder.appendingPathComponent("photo.jpg"))) == existing,
                     "a name already there becomes \"photo 2.jpg\"; the old file is untouched")
        suite.expect((try? Data(contentsOf: folder.appendingPathComponent("Trip 2/day 1/note.txt"))) == files.note,
                     "a folder arrives as a folder, beside one of the same name")
        suite.expect((try? Data(contentsOf: folder.appendingPathComponent("empty.txt")))?.isEmpty == true,
                     "an empty file arrives empty")
        suite.expect(progress.count >= 2 && progress == progress.sorted() && progress.last == job.totalBytes,
                     "progress only grows, up to every byte (\(progress.count) steps)")
        suite.expect(job.files.count == 3 && LocalSendFormat.percent(sent: progress.last ?? 0, total: job.totalBytes) == 100,
                     "the job knows its files and its total")
    }

    private static func refusals(_ suite: TestSuite) {
        guard let files = sampleFiles() else { return suite.expect(false, "files") }
        defer { try? FileManager.default.removeItem(at: files.root) }
        let outgoing = LocalSendOutgoingFile.collect(files.urls)

        // Declined.
        if let loop = Loop() {
            loop.answer = { _ in false }
            let state = loop.run(LocalSendSendJob(files: outgoing, target: loop.target(), ours: sender, identity: nil,
                                                  queue: loop.queue))
            let left = (try? FileManager.default.contentsOfDirectory(atPath: loop.folder.path)) ?? ["?"]
            suite.expect(state == .declined && left.isEmpty, "Decline: the sender hears 403 and nothing is saved")
            loop.stop()
        }

        // A PIN: none, a wrong one, the right one.
        if let loop = Loop(pin: "4821") {
            let job = LocalSendSendJob(files: outgoing, target: loop.target(), ours: sender, identity: nil, queue: loop.queue)
            let pinState: (LocalSendSendJob.State) -> Bool = { state in
                if case .needsPIN = state { return true }
                return state.isFinal
            }
            suite.expect(loop.run(job, until: pinState) == .needsPIN(wrong: false) && loop.asked.isEmpty,
                         "without the PIN the sender is asked for one and the person is not")
            suite.expect(loop.run(job, pin: "0000", until: pinState) == .needsPIN(wrong: true), "a wrong PIN")
            suite.expect(loop.run(job, pin: "4821") == .done && loop.asked.count == 1, "the right PIN goes through")
            loop.stop()
        }

        // Busy, then the first sender gives up while waiting.
        if let loop = Loop() {
            loop.answer = { _ in nil }
            let first = LocalSendSendJob(files: outgoing, target: loop.target(), ours: sender, identity: nil,
                                         queue: loop.queue)
            first.onChange = { _ in }
            first.start()
            suite.expect(loop.askedSignal.wait(timeout: .now() + 10) == .success, "the first request is asked about")
            let second = LocalSendSendJob(files: outgoing, target: loop.target(), ours: sender, identity: nil,
                                          queue: loop.queue)
            suite.expect(loop.run(second) == .busy, "a second sender meanwhile hears 409")
            first.cancel()
            suite.expect(loop.withdrawnSignal.wait(timeout: .now() + 10) == .success && loop.withdrawn.count == 1,
                         "a sender that gives up withdraws the question")
            loop.stop()
        }

        // Bad tokens, a checksum that does not match, a cancel.
        if let loop = Loop() {
            let size: Int64 = 4
            let file = LocalSendFileInfo(id: "f1", fileName: "x.bin", size: size, fileType: "application/octet-stream",
                                         sha256: String(repeating: "0", count: 64))
            let other = LocalSendFileInfo(id: "f2", fileName: "y.bin", size: 3, fileType: "application/octet-stream",
                                          sha256: SHA256.hash(data: Data("abc".utf8)).map { String(format: "%02x", $0) }.joined())
            let body = LocalSendMessages.encode(LocalSendPrepareUpload(info: sender, files: ["f1": file, "f2": other]))
            let prepared = loop.call("POST", LocalSendProtocol.Route.prepareUpload.path, body: body)
            let reply = prepared.flatMap { LocalSendMessages.decode(LocalSendPrepareUploadReply.self, from: $0.body) }
            suite.expect(prepared?.status == 200 && reply?.files.count == 2, "accepted with a token per file")
            if let reply, let token = reply.files["f1"], let token2 = reply.files["f2"] {
                let path = LocalSendProtocol.Route.upload.path
                let wrong = loop.call("POST", path, query: [("sessionId", reply.sessionId), ("fileId", "f1"), ("token", "nope")],
                                      body: Data("abcd".utf8))
                suite.expect(wrong?.status == 403, "a wrong token is 403")
                let session = loop.call("POST", path, query: [("sessionId", "other"), ("fileId", "f1"), ("token", token)],
                                        body: Data("abcd".utf8))
                suite.expect(session?.status == 403, "another session is 403")
                let missing = loop.call("POST", path, query: [("sessionId", reply.sessionId)])
                suite.expect(missing?.status == 400, "missing parameters are 400")
                let tooLong = loop.call("POST", path, query: [("sessionId", reply.sessionId), ("fileId", "f2"), ("token", token2)],
                                        body: Data("abcdef".utf8))
                suite.expect(tooLong?.status == 400, "more bytes than announced are refused")
                let mismatch = loop.call("POST", path, query: [("sessionId", reply.sessionId), ("fileId", "f1"), ("token", token)],
                                         body: Data("abcd".utf8))
                suite.expect(mismatch?.status == 422, "a checksum that does not match is 422")
                let left = (try? FileManager.default.contentsOfDirectory(atPath: loop.folder.path)) ?? ["?"]
                suite.expect(left.isEmpty, "refused and failed files leave nothing behind (\(left))")
                let good = loop.call("POST", path, query: [("sessionId", reply.sessionId), ("fileId", "f2"), ("token", token2)],
                                     body: Data("abc".utf8))
                let again = loop.call("POST", path, query: [("sessionId", reply.sessionId), ("fileId", "f2"), ("token", token2)],
                                      body: Data("abc".utf8))
                suite.expect(good?.status == 200 && again?.status == 403,
                             "a matching checksum is saved; once the transfer is over its tokens are spent")
                suite.expect(loop.finished.wait(timeout: .now() + 5) == .success
                                && loop.results.first?.stopped == true && loop.results.first?.saved.map(\.lastPathComponent) == ["y.bin"],
                             "with every file answered the transfer ends, one short")
            }
            // A cancel ends a transfer that is going.
            let again = loop.call("POST", LocalSendProtocol.Route.prepareUpload.path,
                                  body: LocalSendMessages.encode(LocalSendPrepareUpload(info: sender, files: ["f2": other])))
            let session = again.flatMap { LocalSendMessages.decode(LocalSendPrepareUploadReply.self, from: $0.body) }
            suite.expect(again?.status == 200, "a new transfer after the last ended")
            let cancel = loop.call("POST", LocalSendProtocol.Route.cancel.path, query: [("sessionId", session?.sessionId ?? "")])
            suite.expect(cancel?.status == 200 && loop.finished.wait(timeout: .now() + 5) == .success
                            && loop.results.last?.stopped == true, "cancel ends it")
            loop.stop()
        }
    }

    private static func tls(_ suite: TestSuite) {
        guard #available(macOS 15.0, *) else {
            return suite.expect(LocalSendIdentity.generate()?.secIdentity() == nil, "no TLS identity before macOS 15")
        }
        guard let receiverIdentity = LocalSendIdentity.generate(), let receiverSec = receiverIdentity.secIdentity(),
              let senderIdentity = LocalSendIdentity.generate(), let senderSec = senderIdentity.secIdentity(),
              let files = sampleFiles() else { return suite.expect(false, "identities and files") }
        defer { try? FileManager.default.removeItem(at: files.root) }
        guard let loop = Loop(identity: receiverSec, fingerprint: receiverIdentity.fingerprint) else {
            return suite.expect(false, "a TLS receiver on the loopback")
        }
        defer { loop.stop() }
        var ours = sender
        ours.scheme = .https
        ours.fingerprint = senderIdentity.fingerprint
        let outgoing = LocalSendOutgoingFile.collect([files.urls[0]])
        let pinned = LocalSendSendJob(files: outgoing, target: loop.target(scheme: .https,
                                                                          fingerprint: receiverIdentity.fingerprint.lowercased()),
                                      ours: ours, identity: senderSec, queue: loop.queue)
        suite.expect(loop.run(pinned) == .done, "over HTTPS, the certificate matching the fingerprint the device announced")
        suite.expect(loop.finished.wait(timeout: .now() + 5) == .success
                        && (try? Data(contentsOf: loop.results.first?.saved.first ?? loop.folder)) == files.picture,
                     "the file arrives whole over TLS")
        let impostor = LocalSendSendJob(files: outgoing, target: loop.target(scheme: .https, fingerprint: senderIdentity.fingerprint),
                                        ours: ours, identity: senderSec, queue: loop.queue)
        suite.expect(loop.run(impostor) == .failed(.unreachable) && loop.asked.count == 1,
                     "a certificate that is not the announced one is refused before anything is offered")
        let plain = LocalSendSendJob(files: outgoing, target: loop.target(scheme: .http), ours: ours, identity: nil,
                                     queue: loop.queue)
        let plainState = loop.run(plain)
        suite.expect(plainState == .failed(.unreachable) || plainState == .failed(.refused(400)),
                     "plain HTTP to a TLS receiver gets nowhere (\(String(describing: plainState)))")
    }
}
