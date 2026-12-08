// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

// The local link's wire: a handshake both sides can only answer with the
// pairing's key, then a session of sealed frames. Pure, so the tests and
// both apps share it; `PocketLocalLink` puts it on a socket.
//
// Handshake: the phone sends 32 random bytes sealed with the pairing key,
// the Mac answers with its own 32. Anyone else on the network fails to
// open the phone's hello and gets no answer at all. Each direction then
// gets its own key, HKDF of the pairing key salted with both randoms, so a
// recorded session can't be played into a new one. Frames carry a counter
// as their nonce and must arrive in order: a frame repeated, dropped or
// reordered closes the link.
//
// On the wire every frame is: length (UInt32, big-endian, of what follows),
// channel (UInt8), body.

public enum PocketLocalChannel: UInt8, Sendable {
    case hello = 0
    /// JSON `PocketLocalRequest` / `PocketLocalEvent`.
    case control = 1
    /// A `PocketVideoPacket`.
    case video = 2
    /// A `PocketAudioPacket`: the Mac's sound while the screen is shared.
    case audio = 3
}

public enum PocketLocalError: Error, Equatable, Sendable {
    case tooLarge
    case badHello
    case cannotOpen
    case unexpectedChannel
}

public extension PocketPairing {
    /// Bonjour service type for the local link.
    static let localServiceType = "_zenith-pocket._tcp"
    /// The Mac's Bonjour instance name: from the pairing, so only its phone
    /// recognises it and it names nothing about the Mac or its owner.
    var localServiceName: String { "zp-" + String(derive("local/service").prefix(24)) }
}

public enum PocketLocalHandshake {
    public static let nonceSize = 32

    static func aad(_ role: PocketSender) -> Data { Data("zenith-pocket/v1/local/hello/\(role.rawValue)".utf8) }

    /// A fresh random for one side's hello.
    public static func makeNonce() -> Data { randomBytes(nonceSize) }

    /// The hello's body: the random, sealed with the pairing key.
    public static func hello(_ nonce: Data, from role: PocketSender, pairing: PocketPairing) throws -> Data {
        try ChaChaPoly.seal(nonce, using: pairing.symmetricKey, authenticating: aad(role)).combined
    }

    /// The other side's random, or `badHello` when it wasn't sealed with this pairing's key.
    public static func open(_ body: Data, from role: PocketSender, pairing: PocketPairing) throws -> Data {
        guard let box = try? ChaChaPoly.SealedBox(combined: body),
              let nonce = try? ChaChaPoly.open(box, using: pairing.symmetricKey, authenticating: aad(role)),
              nonce.count == nonceSize else { throw PocketLocalError.badHello }
        return nonce
    }

    /// The session both sides now share. `me` is `.phone` or `.mac`.
    public static func session(pairing: PocketPairing, phoneNonce: Data, macNonce: Data, me: PocketSender) -> PocketLocalSession {
        let salt = phoneNonce + macNonce
        func key(_ direction: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: pairing.symmetricKey, salt: salt,
                                   info: Data("zenith-pocket/v1/local/\(direction)".utf8), outputByteCount: 32)
        }
        let toMac = key("phone-to-mac"), toPhone = key("mac-to-phone")
        return me == .mac ? PocketLocalSession(send: toPhone, receive: toMac)
                          : PocketLocalSession(send: toMac, receive: toPhone)
    }
}

/// One live session: seals what goes out and opens what comes in, each way
/// with its own key and counter.
public struct PocketLocalSession: Sendable {
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(send: SymmetricKey, receive: SymmetricKey) {
        sendKey = send
        receiveKey = receive
    }

    private static func nonce(_ counter: UInt64) -> ChaChaPoly.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        withUnsafeBytes(of: counter.bigEndian) { for (i, b) in $0.enumerated() { bytes[4 + i] = b } }
        return try! ChaChaPoly.Nonce(data: bytes)
    }

    /// A whole wire frame for `body` on `channel`.
    public mutating func seal(_ body: Data, on channel: PocketLocalChannel) throws -> Data {
        let box = try ChaChaPoly.seal(body, using: sendKey, nonce: Self.nonce(sent), authenticating: Data([channel.rawValue]))
        sent += 1
        return PocketLocalFrames.frame(channel, box.ciphertext + box.tag)
    }

    /// The body of a frame read off the wire; throws when it doesn't open
    /// as the next frame in order.
    public mutating func open(_ body: Data, on channel: PocketLocalChannel) throws -> Data {
        guard body.count >= 16 else { throw PocketLocalError.cannotOpen }
        let tag = body.suffix(16), cipher = body.prefix(body.count - 16)
        guard let box = try? ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: cipher, tag: tag),
              let plain = try? ChaChaPoly.open(box, using: receiveKey, authenticating: Data([channel.rawValue])) else {
            throw PocketLocalError.cannotOpen
        }
        received += 1
        return plain
    }
}

// MARK: Framing

public enum PocketLocalFrames {
    /// Nothing legitimate is larger: a key frame of a sharp stream is well under it.
    public static let maximumBody = 8 << 20

    public static func frame(_ channel: PocketLocalChannel, _ body: Data) -> Data {
        var out = Data(capacity: body.count + 5)
        let length = UInt32(body.count + 1).bigEndian
        withUnsafeBytes(of: length) { out.append(contentsOf: $0) }
        out.append(channel.rawValue)
        out.append(body)
        return out
    }
}

/// Collects bytes as they arrive and hands out whole frames.
public struct PocketLocalFrameReader: Sendable {
    private var buffer = Data()

    public init() {}

    /// Adds `bytes` and returns every frame now complete, in order.
    public mutating func push(_ bytes: Data) throws -> [(channel: PocketLocalChannel, body: Data)] {
        buffer.append(bytes)
        var frames: [(PocketLocalChannel, Data)] = []
        while buffer.count >= 4 {
            let start = buffer.startIndex
            let length = buffer[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
            guard length >= 1, length <= PocketLocalFrames.maximumBody + 1 else { throw PocketLocalError.tooLarge }
            guard buffer.count >= 4 + length else { break }
            guard let channel = PocketLocalChannel(rawValue: buffer[start + 4]) else { throw PocketLocalError.unexpectedChannel }
            frames.append((channel, Data(buffer[start + 5..<start + 4 + length])))
            buffer = Data(buffer[(start + 4 + length)...])
        }
        return frames
    }
}

// MARK: Video

/// What the video channel carries: the stream's format once (and again with
/// every key frame), then its frames, HEVC in length-prefixed NAL units as
/// VideoToolbox writes them.
public enum PocketVideoPacket: Equatable, Sendable {
    /// Pixel size and the parameter sets (VPS, SPS, PPS).
    case format(width: Int, height: Int, parameterSets: [Data])
    /// `time` in microseconds since the stream started.
    case frame(keyFrame: Bool, time: UInt64, data: Data)

    public func encoded() -> Data {
        var out = Data()
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(clamping: v).bigEndian) { out.append(contentsOf: $0) } }
        switch self {
        case .format(let width, let height, let sets):
            out.append(0)
            u16(width); u16(height)
            out.append(UInt8(clamping: sets.count))
            for set in sets.prefix(255) { u16(set.count); out.append(set) }
        case .frame(let key, let time, let data):
            out.append(1)
            out.append(key ? 1 : 0)
            withUnsafeBytes(of: time.bigEndian) { out.append(contentsOf: $0) }
            out.append(data)
        }
        return out
    }

    public init(decoding data: Data) throws {
        let bytes = [UInt8](data)
        var i = 0
        func need(_ n: Int) throws { if i + n > bytes.count { throw PocketLocalError.cannotOpen } }
        func u16() throws -> Int { try need(2); defer { i += 2 }; return Int(bytes[i]) << 8 | Int(bytes[i + 1]) }
        try need(1)
        let kind = bytes[0]; i = 1
        switch kind {
        case 0:
            let width = try u16(), height = try u16()
            try need(1)
            let count = Int(bytes[i]); i += 1
            var sets: [Data] = []
            for _ in 0..<count {
                let n = try u16()
                try need(n)
                sets.append(Data(bytes[i..<i + n])); i += n
            }
            self = .format(width: width, height: height, parameterSets: sets)
        case 1:
            try need(9)
            let key = bytes[i] != 0; i += 1
            let time = bytes[i..<i + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }; i += 8
            self = .frame(keyFrame: key, time: time, data: Data(bytes[i...]))
        default:
            throw PocketLocalError.cannotOpen
        }
    }
}

/// The Mac's sound, a few hundredths of a second at a time: 16-bit PCM,
/// interleaved, little-endian (as both ends keep it in memory), with its
/// rate, channels and when it was heard (microseconds since the stream began).
public struct PocketAudioPacket: Equatable, Sendable {
    public var sampleRate: Int
    public var channels: Int
    public var time: UInt64
    public var samples: Data

    public init(sampleRate: Int, channels: Int, time: UInt64, samples: Data) {
        self.sampleRate = sampleRate; self.channels = channels; self.time = time; self.samples = samples
    }

    /// Frames in `samples`.
    public var frames: Int { channels > 0 ? samples.count / (2 * channels) : 0 }

    public func encoded() -> Data {
        var out = Data([1, UInt8(clamping: channels)])
        withUnsafeBytes(of: UInt32(clamping: sampleRate).bigEndian) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: time.bigEndian) { out.append(contentsOf: $0) }
        out.append(samples)
        return out
    }

    public init(decoding data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 14, bytes[0] == 1, (1...8).contains(bytes[1]) else { throw PocketLocalError.cannotOpen }
        let rate = bytes[2..<6].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let time = bytes[6..<14].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let channels = Int(bytes[1])
        let samples = Data(bytes[14...])
        guard (8_000...192_000).contains(rate), samples.count % (2 * channels) == 0 else { throw PocketLocalError.cannotOpen }
        self.init(sampleRate: Int(rate), channels: channels, time: time, samples: samples)
    }
}

// MARK: Control

public enum PocketLocalCoding {
    public static func encode<T: Encodable>(_ value: T) throws -> Data { try JSONEncoder().encode(value) }
    public static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try JSONDecoder().decode(type, from: data) }
}
