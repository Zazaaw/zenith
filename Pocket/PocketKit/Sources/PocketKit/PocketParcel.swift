// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// A locked iPhone wakes for the Mac's Bluetooth signal, but its network
// mostly stays asleep, so the box can't be read then. The Mac's state
// travels on that same link instead: squeezed, sealed as in the box, and cut
// into parts that each fit one Bluetooth write.

extension PocketSealer {
    /// The envelope for the Bluetooth link: smaller than `seal` makes it.
    public func pack<Body>(_ envelope: PocketEnvelope<Body>, purpose: String) throws -> Data {
        let plain = try JSONEncoder.pocket.encode(envelope)
        return try seal(try (plain as NSData).compressed(using: .zlib) as Data, purpose: purpose)
    }

    public func unpack<Body>(_ sealed: Data, as: Body.Type, purpose: String) throws -> PocketEnvelope<Body> {
        let squeezed = try open(sealed, purpose: purpose)
        guard let plain = try? (squeezed as NSData).decompressed(using: .zlib) as Data,
              let envelope = try? JSONDecoder.pocket.decode(PocketEnvelope<Body>.self, from: plain) else { throw PocketSealError.badPayload }
        return envelope
    }
}

/// Cuts a sealed state into parts and puts them together again. Each part
/// starts with the signal's counter (4 bytes), its place and how many there
/// are (2 bytes each).
public enum PocketParcel {
    static let header = 8

    /// `size` is the most one write may carry. Empty when it can't be cut.
    public static func parts(_ data: Data, counter: UInt32, size: Int) -> [Data] {
        let room = size - header
        guard room > 0, !data.isEmpty else { return [] }
        let count = (data.count + room - 1) / room
        guard count <= Int(UInt16.max) else { return [] }
        return (0..<count).map { index in
            var part = PocketWake.payload(counter)
            for number in [index, count] { withUnsafeBytes(of: UInt16(number).bigEndian) { part.append(contentsOf: $0) } }
            let start = data.startIndex + index * room
            part.append(data[start..<min(start + room, data.endIndex)])
            return part
        }
    }

    /// Takes parts in order; a gap or another parcel's part drops what it has.
    public struct Assembler: Sendable {
        private var counter: Data?
        private var next = 0
        private var data = Data()

        public init() {}

        /// The whole, once its last part is in.
        public mutating func add(_ part: Data) -> Data? {
            let bytes = Data(part)
            guard bytes.count > header else { self = Assembler(); return nil }
            let index = Int(bytes[4]) << 8 | Int(bytes[5]), count = Int(bytes[6]) << 8 | Int(bytes[7])
            if index == 0 { self = Assembler(); counter = bytes.prefix(4) }
            guard index == next, index < count, counter == bytes.prefix(4) else { self = Assembler(); return nil }
            data.append(bytes.dropFirst(header))
            next += 1
            guard next == count else { return nil }
            defer { self = Assembler() }
            return data
        }
    }
}
