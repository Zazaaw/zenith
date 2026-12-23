// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

// A profile's colour table: what a Lightroom profile made from a LUT is
// underneath, and what a .cube LUT is outright. Lightroom keeps it apart
// from the preset's sliders (a preset only names it, by its MD5), so a look
// reads it from wherever it travels with the preset: in a .dng, as one of
// the "big tables" in its first IFD; in a profile's .xmp, as base85 text.
// Either way it is Adobe's RGB table, zlib-compressed behind its length.

extension PocketCameraLook {
    /// A 3D colour table the look starts from, before its sliders (as a
    /// Lightroom profile does).
    public struct Table: Codable, Hashable, Sendable {
        /// Entries per side.
        public var size: Int
        /// size³ RGB samples, UInt16 little-endian, red varying fastest.
        public var samples: Data
        /// Whether the table works on linear light (otherwise sRGB-encoded values).
        public var linear: Bool
        /// The profile's Amount, 1 is the table as made.
        public var amount: Double
        /// How far Amount may go.
        public var maxAmount: Double
        /// What it is (Lightroom's digest, or the LUT's), so equal tables compare cheaply.
        public var key: String

        public init(size: Int, samples: Data, linear: Bool = false, amount: Double = 1, maxAmount: Double = 1, key: String) {
            self.size = size
            self.samples = samples
            self.linear = linear
            self.amount = amount
            self.maxAmount = maxAmount
            self.key = key
        }

        public static func == (a: Table, b: Table) -> Bool {
            a.key == b.key && a.amount == b.amount && a.size == b.size && a.linear == b.linear
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(key)
            hasher.combine(amount)
            hasher.combine(size)
        }
    }
}

// MARK: Using it

extension PocketCameraLook.Table {
    /// The table as floats, ready to look colours up in.
    struct Sampler {
        let size: Int
        let values: [Float]
        let amount: Double
        let linear: Bool

        init(_ table: PocketCameraLook.Table) {
            size = table.size
            linear = table.linear
            amount = min(table.amount, max(1, table.maxAmount))
            values = table.samples.withUnsafeBytes { raw in
                let words = raw.bindMemory(to: UInt16.self)
                return words.map { Float(UInt16(littleEndian: $0)) / 65535 }
            }
        }

        /// One colour through the table, sRGB-encoded in and out.
        func apply(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
            guard values.count == size * size * size * 3, amount != 0 else { return (r, g, b) }
            let input = linear ? (PocketCameraLook.linear(r), PocketCameraLook.linear(g), PocketCameraLook.linear(b)) : (r, g, b)
            let top = Double(size - 1)
            func axis(_ value: Double) -> (Int, Int, Double) {
                let position = PocketCameraLook.clamp(value) * top
                let low = min(size - 2, Int(position))
                return (low, low + 1, position - Double(low))
            }
            let (r0, r1, tr) = axis(input.0), (g0, g1, tg) = axis(input.1), (b0, b1, tb) = axis(input.2)
            func at(_ r: Int, _ g: Int, _ b: Int, _ c: Int) -> Double { Double(values[((b * size + g) * size + r) * 3 + c]) }
            func channel(_ c: Int) -> Double {
                let c00 = at(r0, g0, b0, c) + (at(r1, g0, b0, c) - at(r0, g0, b0, c)) * tr
                let c10 = at(r0, g1, b0, c) + (at(r1, g1, b0, c) - at(r0, g1, b0, c)) * tr
                let c01 = at(r0, g0, b1, c) + (at(r1, g0, b1, c) - at(r0, g0, b1, c)) * tr
                let c11 = at(r0, g1, b1, c) + (at(r1, g1, b1, c) - at(r0, g1, b1, c)) * tr
                let low = c00 + (c10 - c00) * tg, high = c01 + (c11 - c01) * tg
                return low + (high - low) * tb
            }
            var out = (channel(0), channel(1), channel(2))
            if amount != 1 {
                out = (input.0 + (out.0 - input.0) * amount, input.1 + (out.1 - input.1) * amount,
                       input.2 + (out.2 - input.2) * amount)
            }
            if linear { out = (PocketCameraLook.gamma(out.0), PocketCameraLook.gamma(out.1), PocketCameraLook.gamma(out.2)) }
            return (PocketCameraLook.clamp(out.0), PocketCameraLook.clamp(out.1), PocketCameraLook.clamp(out.2))
        }
    }
}

// MARK: Reading Adobe's tables

extension PocketCameraLook.Table {
    /// A table from Lightroom's stored form (length, then zlib), checked
    /// against its digest. Nil for tables the camera can't use: 1D ones,
    /// or ones made for another colour space than sRGB.
    static func adobe(blob: Data, digest: String) -> PocketCameraLook.Table? {
        guard let raw = inflate(blob), md5(raw) == digest.uppercased() else { return nil }
        return adobe(raw: raw, key: digest.uppercased())
    }

    /// The uncompressed table: a header (type, version, dimensions,
    /// divisions), each entry's distance from where it would sit untouched
    /// (red slowest, blue fastest), then its colour space and Amount range.
    static func adobe(raw: Data, key: String) -> PocketCameraLook.Table? {
        let bytes = [UInt8](raw)
        func u32(_ at: Int) -> UInt32 {
            UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        }
        func f64(_ at: Int) -> Double {
            var bits: UInt64 = 0
            for i in 0..<8 { bits |= UInt64(bytes[at + i]) << (8 * i) }
            return Double(bitPattern: bits)
        }
        guard bytes.count >= 16, u32(8) == 3 else { return nil }
        let size = Int(u32(12))
        guard (2...64).contains(size) else { return nil }
        let count = size * size * size, tail = 16 + count * 6
        guard bytes.count >= tail + 28 else { return nil }
        // Colour space: primaries 0 is sRGB; gamma 0 linear, 1 sRGB.
        let primaries = u32(tail), gamma = u32(tail + 4)
        guard primaries == 0, gamma <= 1 else { return nil }
        let maxAmount = f64(tail + 20)
        func identity(_ k: Int) -> Int { (k * 0xFFFF + (size >> 1)) / (size - 1) }
        var words = [UInt16](repeating: 0, count: count * 3)
        var at = 16
        for r in 0..<size {
            for g in 0..<size {
                for b in 0..<size {
                    let index = ((b * size + g) * size + r) * 3
                    for (c, k) in [r, g, b].enumerated() {
                        let delta = Int(Int16(bitPattern: UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8))
                        words[index + c] = UInt16(truncatingIfNeeded: identity(k) + delta).littleEndian
                        at += 2
                    }
                }
            }
        }
        let samples = words.withUnsafeBufferPointer { Data(buffer: $0) }
        return PocketCameraLook.Table(size: size, samples: samples, linear: gamma == 0,
                                      maxAmount: maxAmount.isFinite && maxAmount > 0 ? maxAmount : 1, key: key)
    }

    /// Lightroom's stored form, unpacked: a little-endian length, then a zlib stream.
    static func inflate(_ blob: Data) -> Data? {
        let bytes = [UInt8](blob)
        guard bytes.count > 6 else { return nil }
        let expected = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        var stream = Array(bytes[4...])
        // Foundation inflates raw deflate; drop zlib's two-byte header.
        if stream.count > 2, stream[0] & 0x0F == 8, (UInt16(stream[0]) << 8 | UInt16(stream[1])) % 31 == 0 {
            stream.removeFirst(2)
        }
        guard let out = try? (Data(stream) as NSData).decompressed(using: .zlib) as Data, out.count == expected else { return nil }
        return out
    }

    static func md5(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02X", $0) }.joined()
    }

    private static let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?`'|()[]{}@%$#".utf8)

    /// Adobe's base85, as a profile's .xmp keeps its tables: five characters
    /// to four bytes, least significant first.
    static func base85(_ text: String) -> Data? {
        var value = [Int](repeating: -1, count: 128)
        for (i, c) in alphabet.enumerated() { value[Int(c)] = i }
        var out = [UInt8]()
        var group: [Int] = []
        func flush(_ chars: [Int]) {
            var word: UInt64 = 0, scale: UInt64 = 1
            for digit in chars { word += UInt64(digit) * scale; scale *= 85 }
            for i in 0..<(chars.count - 1) { out.append(UInt8(truncatingIfNeeded: word >> (8 * UInt64(i)))) }
        }
        for c in text.utf8 {
            guard c < 128 else { return nil }
            let digit = value[Int(c)]
            if digit < 0 { if c == 32 || c == 10 || c == 13 || c == 9 { continue } else { return nil } }
            group.append(digit)
            if group.count == 5 { flush(group); group.removeAll(keepingCapacity: true) }
        }
        if group.count > 1 { flush(group) }
        return Data(out)
    }

    /// The big tables in a .dng, by digest: tags 0xCD3C (digests), 0xCD3D
    /// (where each sits) and 0xCD3E (how long) in its first IFD.
    static func dngTables(_ data: Data) -> [String: Data] {
        let bytes = [UInt8](data)
        guard bytes.count > 8 else { return [:] }
        let little: Bool
        switch (bytes[0], bytes[1]) {
        case (0x49, 0x49): little = true
        case (0x4D, 0x4D): little = false
        default: return [:]
        }
        func u16(_ at: Int) -> Int? {
            guard at >= 0, at + 2 <= bytes.count else { return nil }
            return little ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : Int(bytes[at]) << 8 | Int(bytes[at + 1])
        }
        func u32(_ at: Int) -> Int? {
            guard at >= 0, at + 4 <= bytes.count else { return nil }
            let b = bytes[at..<(at + 4)].map(Int.init)
            return little ? b[0] | b[1] << 8 | b[2] << 16 | b[3] << 24 : b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]
        }
        guard let ifd = u32(4), let entries = u16(ifd) else { return [:] }
        var digests: [String] = [], offsets: [Int] = [], lengths: [Int] = []
        for n in 0..<entries {
            let entry = ifd + 2 + n * 12
            guard let tag = u16(entry), let type = u16(entry + 2), let count = u32(entry + 4) else { break }
            guard (0xCD3C...0xCD3E).contains(tag) else { continue }
            let width = type == 4 ? 4 : type == 3 ? 2 : 1
            let start = count * width <= 4 ? entry + 8 : (u32(entry + 8) ?? -1)
            guard start >= 0, start + count * width <= bytes.count else { continue }
            switch tag {
            case 0xCD3C:
                digests = stride(from: 0, to: count - count % 16, by: 16).map { i in
                    bytes[(start + i)..<(start + i + 16)].map { String(format: "%02X", $0) }.joined()
                }
            default:
                let values = (0..<count).compactMap { i in width == 4 ? u32(start + i * 4) : u16(start + i * 2) }
                if tag == 0xCD3D { offsets = values } else { lengths = values }
            }
        }
        var tables: [String: Data] = [:]
        for (i, digest) in digests.enumerated() where i < offsets.count && i < lengths.count {
            let start = offsets[i], length = lengths[i]
            guard start >= 0, length > 0, start + length <= bytes.count else { continue }
            tables[digest] = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + length))
        }
        return tables
    }
}

// MARK: LUTs

extension PocketCameraLook {
    /// A look from a .cube LUT (3D, sRGB-encoded): the table alone, as
    /// Lightroom turns one into a profile. Nil when it isn't one.
    public static func lut(_ data: Data, fallbackName: String = "LUT") -> PocketCameraLook? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        var size = 0, title: String?
        var values: [Double] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            if trimmed.hasPrefix("TITLE") {
                let name = trimmed.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
                if !name.isEmpty { title = name }
            } else if trimmed.hasPrefix("LUT_3D_SIZE") {
                size = Int(trimmed.dropFirst(11).trimmingCharacters(in: .whitespaces)) ?? 0
            } else if trimmed.hasPrefix("LUT_1D_SIZE") {
                return nil
            } else if let first = trimmed.first, first.isNumber || first == "-" || first == "." {
                let numbers = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Double($0) }
                guard numbers.count == 3 else { return nil }
                values += numbers
            }
        }
        guard (2...65).contains(size), values.count == size * size * size * 3 else { return nil }
        let words = values.map { UInt16((clamp($0) * 65535).rounded()).littleEndian }
        let samples = words.withUnsafeBufferPointer { Data(buffer: $0) }
        let key = "cube-" + Table.md5(data)
        var look = PocketCameraLook(id: key, name: title ?? fallbackName, origin: .lightroom)
        look.table = Table(size: size, samples: samples, key: key)
        return look
    }
}
