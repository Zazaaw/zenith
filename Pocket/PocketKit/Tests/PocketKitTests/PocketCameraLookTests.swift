// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

/// Pocket Camera's looks: reading Lightroom presets (attributes, elements,
/// lists, a .dng's packet), leaving filters and masks out, saying honestly
/// what it can't do, and the colour table they turn into.
struct PocketCameraLookTests {
    /// A preset as Lightroom 2025 writes it (trimmed): values as attributes,
    /// a name list, curves, a filter list whose own values must stay out.
    static func preset(name: String, attributes: String, extra: String = "") -> Data {
        Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           crs:PresetType="Normal" crs:UUID="1E598923DBBE4E85BD4DE356172A0394" crs:Version="19.0.1"
           crs:ProcessVersion="15.4" \(attributes)>
           <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">\(name)</rdf:li></rdf:Alt></crs:Name>
           <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 0</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
           \(extra)
           <crs:FilterList rdf:parseType="Resource"><crs:Filters><rdf:Seq>
            <rdf:li crs:Name="" crs:Title="" crs:FilterID="1" crs:Contrast2012="99"/>
           </rdf:Seq></crs:Filters></crs:FilterList>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
    }

    @Test func readsForestTwo() throws {
        let data = Self.preset(name: "forest 2.0", attributes: """
        crs:WhiteBalance="Custom" crs:IncrementalTint="-18" crs:Exposure2012="0.00" crs:Contrast2012="+35" \
        crs:Highlights2012="-25" crs:Shadows2012="+25" crs:Saturation="-30" crs:ToneCurveName2012="Linear"
        """)
        let look = try #require(PocketCameraLook.lightroom(data, fallbackName: "file"))
        #expect(look.name == "forest 2.0")
        #expect(look.origin == .lightroom && look.id == "1E598923DBBE4E85BD4DE356172A0394")
        #expect(look.contrast == 35 && look.highlights == -25 && look.shadows == 25)
        #expect(look.saturation == -30 && look.tint == -18 && look.exposure == 0)
        #expect(look.hasAdjustments)
        #expect(look.masks == 0 && look.profile == nil)
        #expect(look.matches.map(\.title) == ["Exposure, contrast, curve", "White balance", "Vibrance, saturation"])
        #expect(look.matches.allSatisfy { $0.level == .close })
    }

    @Test func anEmptyPresetSaysSo() throws {
        // forest 1.0 as exported: every value at zero.
        let data = Self.preset(name: "forest 1.0", attributes: #"crs:WhiteBalance="As Shot" crs:Exposure2012="0.00" crs:Contrast2012="0""#)
        let look = try #require(PocketCameraLook.lightroom(data))
        #expect(look.name == "forest 1.0")
        #expect(!look.hasAdjustments && look.matches.isEmpty)
    }

    @Test func readsElementsListsProfileAndMasks() throws {
        let data = Self.preset(name: "", attributes: #"crs:Vibrance="+12""#, extra: """
        <crs:Clarity2012>+20</crs:Clarity2012>
        <crs:ConvertToGrayscale>True</crs:ConvertToGrayscale>
        <crs:ToneCurvePV2012Red><rdf:Seq><rdf:li>0, 20</rdf:li><rdf:li>255, 240</rdf:li></rdf:Seq></crs:ToneCurvePV2012Red>
        <crs:Look><rdf:Description crs:Name="Adobe Landscape" crs:Amount="1">
          <crs:Parameters><rdf:Description crs:Contrast2012="50"/></crs:Parameters>
        </rdf:Description></crs:Look>
        <crs:MaskGroupBasedCorrections><rdf:Seq>
          <rdf:li><rdf:Description crs:LocalExposure2012="1"><crs:CorrectionMasks><rdf:Seq><rdf:li crs:What="Mask/Image"/></rdf:Seq></crs:CorrectionMasks></rdf:Description></rdf:li>
          <rdf:li><rdf:Description crs:LocalExposure2012="-1"/></rdf:li>
        </rdf:Seq></crs:MaskGroupBasedCorrections>
        """)
        let look = try #require(PocketCameraLook.lightroom(data, fallbackName: "Moody.xmp"))
        #expect(look.name == "Moody.xmp")
        #expect(look.vibrance == 12 && look.clarity == 20 && look.monochrome)
        #expect(look.curveRed == [PocketCameraLook.Point(0, 20), PocketCameraLook.Point(255, 240)])
        // The profile's own contrast and the filters' values stay out.
        #expect(look.contrast == 0)
        #expect(look.profile == "Adobe Landscape")
        #expect(look.masks == 2)
        let levels = Dictionary(uniqueKeysWithValues: look.matches.map { ($0.title, $0.level) })
        #expect(levels["Profile “Adobe Landscape”"] == .rough)
        #expect(levels["2 masks"] == .skipped)
        #expect(levels["Clarity, texture, dehaze"] == .rough)
    }

    @Test func readsThePacketInsideADng() throws {
        var dng = Data([0x49, 0x49, 0x2A, 0x00]) + Data(repeating: 7, count: 300)
        dng += Self.preset(name: "From LR mobile", attributes: #"crs:Exposure2012="+0.50""#)
        dng += Data(repeating: 9, count: 100)
        let look = try #require(PocketCameraLook.lightroom(dng))
        #expect(look.name == "From LR mobile" && look.exposure == 0.5)
    }

    @Test func notAPreset() {
        #expect(PocketCameraLook.lightroom(Data("hello".utf8)) == nil)
        #expect(PocketCameraLook.lightroom(Data(#"<x:xmpmeta><rdf:RDF><rdf:Description dc:x="1"/></rdf:RDF></x:xmpmeta>"#.utf8)) == nil)
    }

    // MARK: Colour

    @Test func naturalChangesNothing() {
        let cube = PocketCameraLook.natural.cube(size: 9)
        var worst: Float = 0
        for b in 0..<9 { for g in 0..<9 { for r in 0..<9 {
            let i = ((b * 9 + g) * 9 + r) * 4
            worst = max(worst, abs(cube[i] - Float(r) / 8), abs(cube[i + 1] - Float(g) / 8), abs(cube[i + 2] - Float(b) / 8))
        } } }
        #expect(worst < 0.002)
        #expect(cube.count == 9 * 9 * 9 * 4)
    }

    @Test func contrastSpreadsTones() {
        var look = PocketCameraLook(name: "c")
        look.contrast = 50
        let tone = look.toneTable(count: 101)
        #expect(tone[25] < 0.25 && tone[75] > 0.75)
        #expect(abs(tone[50] - 0.5) < 0.001 && tone[0] == 0 && tone[100] == 1)
        #expect(zip(tone, tone.dropFirst()).allSatisfy { $0 <= $1 })
    }

    @Test func shadowsAndExposureLift() {
        var look = PocketCameraLook(name: "s")
        look.shadows = 60
        #expect(look.apply(0.25, 0.25, 0.25).0 > 0.3)
        look = PocketCameraLook(name: "e")
        look.exposure = 1
        let lifted = look.apply(0.4, 0.4, 0.4).0
        #expect(lifted > 0.5 && lifted < 0.6)
    }

    @Test func saturationAndMonochrome() {
        var look = PocketCameraLook(name: "grey")
        look.saturation = -100
        let grey = look.apply(0.8, 0.3, 0.2)
        #expect(abs(grey.0 - grey.1) < 1e-9 && abs(grey.1 - grey.2) < 1e-9)
        #expect(PocketCameraLook.mono.apply(0.2, 0.7, 0.4).0 == PocketCameraLook.mono.apply(0.2, 0.7, 0.4).2)
    }

    @Test func warmthAndHsl() {
        var look = PocketCameraLook(name: "warm")
        look.temperature = 50
        let warm = look.apply(0.5, 0.5, 0.5)
        #expect(warm.0 > 0.5 && warm.2 < 0.5)
        look = PocketCameraLook(name: "blue out")
        look.mix[PocketCameraLook.Band.blue.rawValue] = .init(saturation: -100)
        let blue = look.apply(0.2, 0.2, 0.9)
        #expect(blue.2 - blue.0 < 0.05)
        // Red is left alone by a blue move.
        let red = look.apply(0.9, 0.2, 0.2)
        #expect(abs(red.0 - 0.9) < 0.01)
    }

    @Test func bandsShareTheCircle() {
        for hue in stride(from: 0.0, to: 360, by: 7.5) {
            let total = PocketCameraLook.Band.allCases.reduce(0) { $0 + PocketCameraLook.weight(of: $1, at: hue) }
            #expect(abs(total - 1) < 1e-9)
        }
    }

    @Test func curvesPassThroughTheirPoints() {
        let curve = PocketCameraLook.spline([.init(0, 30), .init(128, 120), .init(255, 230)])
        #expect(abs(curve(0) - 30.0 / 255) < 1e-9)
        #expect(abs(curve(128.0 / 255) - 120.0 / 255) < 1e-9)
        #expect(abs(curve(1) - 230.0 / 255) < 1e-9)
        let samples = stride(from: 0.0, through: 1, by: 0.01).map(curve)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 + 1e-12 })
    }

    @Test func strengthScalesTheLook() {
        let look = PocketCameraLook.classicChrome
        let full = look.cube(size: 5), none = look.cube(size: 5, strength: 0), half = look.cube(size: 5, strength: 0.5)
        let plain = PocketCameraLook.natural.cube(size: 5)
        #expect(zip(none, plain).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(zip(zip(half, full), plain).allSatisfy { abs($0.0 - ($1 + ($0.1 - $1) * 0.5)) < 1e-5 })
    }

    @Test func builtInsRoundTrip() throws {
        #expect(PocketCameraLook.builtIn.map(\.name) == ["Natural", "Provia", "Velvia", "Astia", "Classic Chrome", "Reala Ace",
                                                        "Pro Neg Hi", "Classic Neg", "Nostalgic Neg", "Eterna", "Acros",
                                                        "Warm 400", "Mono", "Teal Night"])
        #expect(Set(PocketCameraLook.builtIn.map(\.id)).count == PocketCameraLook.builtIn.count)
        #expect(!PocketCameraLook.natural.hasAdjustments && PocketCameraLook.builtIn.dropFirst().allSatisfy(\.hasAdjustments))
        let again = try JSONDecoder().decode([PocketCameraLook].self, from: JSONEncoder().encode(PocketCameraLook.builtIn))
        #expect(again == PocketCameraLook.builtIn)
        let shelf = PocketFilesReply(request: UUID(), body: .looks(PocketLookShelf(
            presets: [PocketLookFile(name: "forest 2.0.xmp", data: Data("x".utf8))], shots: "/Users/x/Pictures/Pocket Camera")))
        #expect(try JSONDecoder().decode(PocketFilesReply.self, from: JSONEncoder().encode(shelf)) == shelf)
    }
}
