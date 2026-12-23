// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

/// A profile's colour table, the way Lightroom keeps it: Adobe's RGB table
/// behind zlib, in a .dng's big tables or a profile's base85 text; and .cube
/// LUTs. The look starts from it, then its sliders.
struct PocketCameraTableTests {
    /// Adobe's raw table for `map` on a `size`-per-side grid (sRGB, Amount up to 2).
    static func raw(size: Int, _ map: (Double, Double, Double) -> (Double, Double, Double)) -> Data {
        var out = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        u32(1); u32(1); u32(3); u32(UInt32(size))
        func identity(_ k: Int) -> Int { (k * 0xFFFF + (size >> 1)) / (size - 1) }
        let top = Double(size - 1)
        for r in 0..<size {
            for g in 0..<size {
                for b in 0..<size {
                    let to = map(Double(r) / top, Double(g) / top, Double(b) / top)
                    for (k, v) in zip([r, g, b], [to.0, to.1, to.2]) {
                        let delta = Int((min(1, max(0, v)) * 65535).rounded()) - identity(k)
                        withUnsafeBytes(of: Int16(truncatingIfNeeded: delta).littleEndian) { out.append(contentsOf: $0) }
                    }
                }
            }
        }
        u32(0); u32(1); u32(0)
        withUnsafeBytes(of: (0.0).bitPattern.littleEndian) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: (2.0).bitPattern.littleEndian) { out.append(contentsOf: $0) }
        return out
    }

    /// The stored form: length, zlib header, deflate, Adler-32.
    static func blob(_ raw: Data) throws -> Data {
        var out = Data()
        withUnsafeBytes(of: UInt32(raw.count).littleEndian) { out.append(contentsOf: $0) }
        out.append(contentsOf: [0x78, 0x9C])
        out.append(try (raw as NSData).compressed(using: .zlib) as Data)
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in raw { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        withUnsafeBytes(of: (b << 16 | a).bigEndian) { out.append(contentsOf: $0) }
        return out
    }

    static func base85(_ data: Data) -> String {
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?`'|()[]{}@%$#")
        var text = ""
        let bytes = [UInt8](data)
        for start in stride(from: 0, to: bytes.count, by: 4) {
            let chunk = bytes[start..<min(bytes.count, start + 4)]
            var word: UInt32 = 0
            for (i, byte) in chunk.enumerated() { word |= UInt32(byte) << (8 * UInt32(i)) }
            for _ in 0...chunk.count { text.append(alphabet[Int(word % 85)]); word /= 85 }
        }
        return text
    }

    /// A warm, faded look: what a film LUT does.
    static func film(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        (0.08 + r * 0.86, 0.06 + g * 0.84, 0.1 + b * 0.7)
    }

    @Test func base85RoundTrips() throws {
        let data = Data((0..<203).map { UInt8(($0 * 37) & 0xFF) })
        #expect(PocketCameraLook.Table.base85(Self.base85(data)) == data)
    }

    @Test func readsAdobesTable() throws {
        let raw = Self.raw(size: 17, Self.film)
        let digest = PocketCameraLook.Table.md5(raw)
        let table = try #require(PocketCameraLook.Table.adobe(blob: try Self.blob(raw), digest: digest))
        #expect(table.size == 17 && !table.linear && table.maxAmount == 2 && table.key == digest)
        let sampler = PocketCameraLook.Table.Sampler(table)
        for colour in [(0.0, 0.0, 0.0), (1.0, 1.0, 1.0), (0.3, 0.6, 0.45), (0.9, 0.2, 0.7)] {
            let out = sampler.apply(colour.0, colour.1, colour.2)
            let want = Self.film(colour.0, colour.1, colour.2)
            #expect(abs(out.0 - want.0) < 0.002 && abs(out.1 - want.1) < 0.002 && abs(out.2 - want.2) < 0.002)
        }
        // A wrong digest is someone else's table.
        #expect(PocketCameraLook.Table.adobe(blob: try Self.blob(raw), digest: String(repeating: "0", count: 32)) == nil)
    }

    @Test func amountScalesTheTable() throws {
        let raw = Self.raw(size: 9, Self.film)
        var table = try #require(PocketCameraLook.Table.adobe(blob: try Self.blob(raw), digest: PocketCameraLook.Table.md5(raw)))
        table.amount = 0.5
        let half = PocketCameraLook.Table.Sampler(table).apply(0, 0, 0)
        #expect(abs(half.0 - 0.04) < 0.002 && abs(half.2 - 0.05) < 0.002)
        table.amount = 0
        #expect(PocketCameraLook.Table.Sampler(table).apply(0.2, 0.4, 0.6) == (0.2, 0.4, 0.6))
    }

    /// A profile's .xmp: the table as text beside its digest.
    @Test func readsAProfileXmp() throws {
        let raw = Self.raw(size: 9, Self.film)
        let digest = PocketCameraLook.Table.md5(raw)
        let xmp = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           crs:PresetType="Look" crs:UUID="AB" crs:RGBTable="\(digest)" crs:Table_\(digest)="\(Self.base85(try Self.blob(raw)))">
           <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">forest</rdf:li></rdf:Alt></crs:Name>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        let look = try #require(PocketCameraLook.lightroom(xmp))
        #expect(look.name == "forest" && look.table?.size == 9 && look.hasAdjustments)
        #expect(look.matches.map(\.level) == [.close])
        let out = look.apply(0, 0, 0)
        #expect(abs(out.0 - 0.08) < 0.003 && abs(out.2 - 0.1) < 0.003)
    }

    /// A .dng from Lightroom: the preset names the profile and its table;
    /// the table itself is one of the file's big tables. Sliders go on top.
    @Test func readsTheTableInADng() throws {
        let raw = Self.raw(size: 9, Self.film)
        let digest = PocketCameraLook.Table.md5(raw)
        let blob = try Self.blob(raw)
        let packet = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           crs:ProcessVersion="15.4" crs:Saturation="-100">
           <crs:Look><rdf:Description crs:Name="p441z forest" crs:Amount="1">
            <crs:Parameters crs:Version="15.5" crs:RGBTable="\(digest)"/>
           </rdf:Description></crs:Look>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        // A little-endian TIFF: one IFD with the three big-table tags.
        var dng = Data([0x49, 0x49, 0x2A, 0x00])
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { dng.append(contentsOf: $0) } }
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { dng.append(contentsOf: $0) } }
        u32(8)
        let tableAt = 8 + 2 + 3 * 12 + 4 + 16
        u16(3)
        u16(0xCD3C); u16(7); u32(16); u32(8 + 2 + 3 * 12 + 4)
        u16(0xCD3D); u16(4); u32(1); u32(tableAt)
        u16(0xCD3E); u16(4); u32(1); u32(blob.count)
        u32(0)
        dng.append(contentsOf: stride(from: 0, to: 32, by: 2).map { i in
            UInt8(digest[digest.index(digest.startIndex, offsetBy: i)..<digest.index(digest.startIndex, offsetBy: i + 2)], radix: 16)!
        })
        dng.append(blob)
        dng.append(packet)

        #expect(PocketCameraLook.Table.dngTables(dng)[digest] == blob)
        let look = try #require(PocketCameraLook.lightroom(dng, fallbackName: "forest 1.0"))
        #expect(look.profile == "p441z forest" && look.table?.key == digest)
        #expect(look.matches.contains(PocketCameraLook.Match(title: "Profile “p441z forest”", level: .close)))
        // The table warms and lifts black; saturation −100 then takes the colour out.
        let out = look.apply(0, 0, 0)
        #expect(out.0 > 0.04 && abs(out.0 - out.2) < 0.001)
    }

    @Test func readsACube() throws {
        var text = "# made somewhere\nTITLE \"forest LUT\"\nLUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 {
            let out = Self.film(Double(r), Double(g), Double(b))
            text += "\(out.0) \(out.1) \(out.2)\n"
        } } }
        let look = try #require(PocketCameraLook.lut(Data(text.utf8), fallbackName: "file"))
        #expect(look.name == "forest LUT" && look.table?.size == 2 && look.id.hasPrefix("cube-"))
        let out = look.apply(1, 1, 1)
        #expect(abs(out.0 - 0.94) < 0.002 && abs(out.1 - 0.9) < 0.002 && abs(out.2 - 0.8) < 0.002)
        #expect(PocketCameraLook.lut(Data("LUT_1D_SIZE 2\n0 0 0\n1 1 1\n".utf8)) == nil)
        #expect(PocketCameraLook.lut(Data("LUT_3D_SIZE 2\n0 0 0\n".utf8)) == nil)
    }

    @Test func aLookWithATableRoundTrips() throws {
        let look = try #require(PocketCameraLook.lut(Data("LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n".utf8)))
        let back = try JSONDecoder().decode(PocketCameraLook.self, from: JSONEncoder().encode(look))
        #expect(back == look && back.table?.samples == look.table?.samples)
    }
}
