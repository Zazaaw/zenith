// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Pocket Camera's looks: a few of its own, and Lightroom presets read from
// their XMP (a .xmp from Camera Raw's Settings folder, or the packet inside a
// .dng that Lightroom mobile exports). A look's colour work is baked into one
// 3D table (`cube`) the camera applies live and to every shot; grain,
// vignette and clarity are drawn by the camera itself. Lightroom does all of
// this its own way, so the camera can only come close; `matches` says, part
// by part, how close.

public struct PocketCameraLook: Codable, Hashable, Sendable, Identifiable {
    public enum Origin: String, Codable, Sendable { case builtIn, lightroom }

    /// A tone-curve point, 0…255 both ways, as Lightroom writes them.
    public struct Point: Codable, Hashable, Sendable {
        public var x: Double
        public var y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    /// Lightroom's eight HSL colours, around the hue circle.
    public enum Band: Int, Codable, CaseIterable, Sendable {
        case red, orange, yellow, green, aqua, blue, purple, magenta
        /// The colour's centre, in degrees.
        public var center: Double { [0, 30, 60, 120, 180, 240, 270, 300][rawValue] }
        var xmp: String { ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"][rawValue] }
    }

    /// One HSL colour's move, each −100…100.
    public struct Shift: Codable, Hashable, Sendable {
        public var hue = 0.0
        public var saturation = 0.0
        public var luminance = 0.0
        public init(hue: Double = 0, saturation: Double = 0, luminance: Double = 0) {
            self.hue = hue; self.saturation = saturation; self.luminance = luminance
        }
        var isZero: Bool { hue == 0 && saturation == 0 && luminance == 0 }
    }

    /// One colour-grading wheel: hue 0…360, saturation 0…100, luminance −100…100.
    public struct Wheel: Codable, Hashable, Sendable {
        public var hue = 0.0
        public var saturation = 0.0
        public var luminance = 0.0
        public init(hue: Double = 0, saturation: Double = 0, luminance: Double = 0) {
            self.hue = hue; self.saturation = saturation; self.luminance = luminance
        }
        var isZero: Bool { saturation == 0 && luminance == 0 }
    }

    public var id: String
    public var name: String
    public var origin: Origin

    // Light (Lightroom's Basic panel). Exposure in stops; the rest −100…100.
    public var exposure = 0.0
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    /// White balance as a nudge, −100 (cooler) … 100 (warmer), and −100 (green) … 100 (magenta).
    public var temperature = 0.0
    public var tint = 0.0
    public var vibrance = 0.0
    public var saturation = 0.0
    public var clarity = 0.0
    public var texture = 0.0
    public var dehaze = 0.0

    // Curves: points on the whole image, then per channel; the parametric
    // curve's four regions (shadows, darks, lights, highlights) and splits.
    public var curve: [Point] = []
    public var curveRed: [Point] = []
    public var curveGreen: [Point] = []
    public var curveBlue: [Point] = []
    public var parametric: [Double] = [0, 0, 0, 0]
    public var splits: [Double] = [25, 50, 75]

    /// HSL, one per `Band`.
    public var mix: [Shift] = Array(repeating: Shift(), count: 8)
    public var gradeShadows = Wheel()
    public var gradeMidtones = Wheel()
    public var gradeHighlights = Wheel()
    public var gradeGlobal = Wheel()
    public var gradeBlending = 50.0
    public var gradeBalance = 0.0

    public var monochrome = false
    /// Grain 0…100, its size and roughness 0…100.
    public var grain = 0.0
    public var grainSize = 25.0
    public var grainRoughness = 50.0
    /// Vignette −100 (darker edges) … 100, with Lightroom's midpoint and feather.
    public var vignette = 0.0
    public var vignetteMidpoint = 50.0
    public var vignetteFeather = 50.0

    /// The Lightroom profile the preset asks for (Adobe Landscape, one made from a LUT …).
    public var profile: String?
    /// The profile's colour table, when it came along (a .dng, a profile's
    /// .xmp, a .cube): applied first, the sliders work on top of it.
    public var table: Table?
    /// Masks and other local edits the camera leaves out.
    public var masks = 0

    public init(id: String = UUID().uuidString, name: String, origin: Origin = .builtIn) {
        self.id = id
        self.name = name
        self.origin = origin
    }

    /// Whether the look changes anything at all.
    public var hasAdjustments: Bool {
        table != nil || hasLight || temperature != 0 || tint != 0 || vibrance != 0 || saturation != 0 || hasColour || monochrome
            || grain != 0 || vignette != 0 || clarity != 0 || texture != 0 || dehaze != 0
    }

    var hasLight: Bool {
        exposure != 0 || contrast != 0 || highlights != 0 || shadows != 0 || whites != 0 || blacks != 0
            || parametric.contains { $0 != 0 } || [curve, curveRed, curveGreen, curveBlue].contains { !Self.isLinear($0) }
    }

    var hasColour: Bool {
        mix.contains { !$0.isZero } || [gradeShadows, gradeMidtones, gradeHighlights, gradeGlobal].contains { !$0.isZero }
    }

    static func isLinear(_ points: [Point]) -> Bool {
        points.allSatisfy { abs($0.x - $0.y) < 0.5 }
    }
}

// MARK: How close the camera comes

extension PocketCameraLook {
    public struct Match: Hashable, Sendable {
        public enum Level: String, Sendable {
            /// Done the same way, a little differently tuned.
            case close
            /// Only roughly: Lightroom works locally or with data the camera doesn't have.
            case rough
            /// Left out.
            case skipped
        }
        public var title: String
        public var level: Level
    }

    /// Part by part, what the camera does of this look; empty when the look changes nothing.
    public var matches: [Match] {
        var rows: [Match] = []
        if hasLight { rows.append(Match(title: "Exposure, contrast, curve", level: .close)) }
        if temperature != 0 || tint != 0 { rows.append(Match(title: "White balance", level: .close)) }
        if hasColour { rows.append(Match(title: "HSL + color grading", level: .close)) }
        if vibrance != 0 || saturation != 0 { rows.append(Match(title: "Vibrance, saturation", level: .close)) }
        if monochrome { rows.append(Match(title: "Black & white", level: .close)) }
        if grain != 0 || vignette != 0 { rows.append(Match(title: "Grain + vignette", level: .close)) }
        if clarity != 0 || texture != 0 || dehaze != 0 { rows.append(Match(title: "Clarity, texture, dehaze", level: .rough)) }
        if table != nil {
            rows.append(Match(title: profile.map { "Profile “\($0)”" } ?? "Profile table", level: .close))
        } else if let profile {
            rows.append(Match(title: "Profile “\(profile)”", level: .rough))
        }
        if masks > 0 { rows.append(Match(title: masks == 1 ? "1 mask" : "\(masks) masks", level: .skipped)) }
        return rows
    }
}

// MARK: Reading Lightroom

extension PocketCameraLook {
    /// A look from a Lightroom preset: a .xmp, or a .dng with the preset
    /// inside. Nil when there's no Camera Raw preset in it. `fallbackName`
    /// names it when the preset has no name of its own (the file's name).
    public static func lightroom(_ data: Data, fallbackName: String = "Lightroom look") -> PocketCameraLook? {
        guard let packet = xmpPacket(in: data) else { return nil }
        let reader = XMPReader()
        let parser = XMLParser(data: packet)
        parser.delegate = reader
        parser.shouldProcessNamespaces = false
        _ = parser.parse()
        let v = reader.values
        guard v["PresetType"] != nil || v["ProcessVersion"] != nil || v.keys.contains(where: { $0.hasSuffix("2012") }) else { return nil }
        var look = look(from: reader, fallbackName: fallbackName)
        // The profile's table: named in the preset, kept beside it.
        if let digest = reader.lookTable ?? v["RGBTable"] {
            let blob = (reader.tables[digest] ?? v["Table_" + digest]).flatMap(Table.base85) ?? Table.dngTables(data)[digest.uppercased()]
            if let blob, var table = Table.adobe(blob: blob, digest: digest) {
                table.amount = reader.lookAmount ?? 1
                look.table = table
            }
        }
        return look
    }

    /// The XMP packet: the whole file for a .xmp, or the one tucked into a .dng.
    static func xmpPacket(in data: Data) -> Data? {
        let open = Data("<x:xmpmeta".utf8), close = Data("</x:xmpmeta>".utf8)
        guard let start = data.range(of: open),
              let end = data.range(of: close, in: start.upperBound..<data.endIndex) else { return nil }
        return data.subdata(in: start.lowerBound..<end.upperBound)
    }

    private static func look(from reader: XMPReader, fallbackName: String) -> PocketCameraLook {
        let v = reader.values
        func number(_ keys: String...) -> Double? {
            for key in keys { if let text = v[key], let value = Double(text.trimmingCharacters(in: .whitespaces)) { return value } }
            return nil
        }
        func points(_ key: String) -> [Point] {
            (reader.lists[key] ?? []).compactMap { line in
                let parts = line.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                return parts.count == 2 ? Point(parts[0], parts[1]) : nil
            }
        }
        let title = (reader.lists["Name"] ?? []).first { !$0.isEmpty }
        var look = PocketCameraLook(id: v["UUID"] ?? UUID().uuidString, name: title ?? fallbackName, origin: .lightroom)
        look.exposure = number("Exposure2012", "Exposure") ?? 0
        look.contrast = number("Contrast2012", "Contrast") ?? 0
        look.highlights = number("Highlights2012") ?? 0
        look.shadows = number("Shadows2012", "Shadows") ?? 0
        look.whites = number("Whites2012") ?? 0
        look.blacks = number("Blacks2012") ?? 0
        if let incremental = number("IncrementalTemperature") {
            look.temperature = incremental
        } else if v["WhiteBalance"] == "Custom", let kelvin = number("Temperature") {
            // A raw file's Kelvin, as a nudge from daylight.
            look.temperature = min(100, max(-100, (kelvin - 5500) / 45))
        }
        look.tint = number("IncrementalTint", "Tint") ?? 0
        look.vibrance = number("Vibrance") ?? 0
        look.saturation = number("Saturation") ?? 0
        look.clarity = number("Clarity2012", "Clarity") ?? 0
        look.texture = number("Texture") ?? 0
        look.dehaze = number("Dehaze") ?? 0
        look.curve = points("ToneCurvePV2012")
        look.curveRed = points("ToneCurvePV2012Red")
        look.curveGreen = points("ToneCurvePV2012Green")
        look.curveBlue = points("ToneCurvePV2012Blue")
        look.parametric = [number("ParametricShadows") ?? 0, number("ParametricDarks") ?? 0,
                           number("ParametricLights") ?? 0, number("ParametricHighlights") ?? 0]
        look.splits = [number("ParametricShadowSplit") ?? 25, number("ParametricMidtoneSplit") ?? 50,
                       number("ParametricHighlightSplit") ?? 75]
        look.mix = Band.allCases.map { band in
            Shift(hue: number("HueAdjustment" + band.xmp) ?? 0,
                  saturation: number("SaturationAdjustment" + band.xmp) ?? 0,
                  luminance: number("LuminanceAdjustment" + band.xmp) ?? 0)
        }
        func wheel(_ part: String) -> Wheel {
            Wheel(hue: number("ColorGrade\(part)Hue") ?? 0, saturation: number("ColorGrade\(part)Sat") ?? 0,
                  luminance: number("ColorGrade\(part)Lum") ?? 0)
        }
        look.gradeShadows = wheel("Shadow")
        look.gradeMidtones = wheel("Midtone")
        look.gradeHighlights = wheel("Highlight")
        look.gradeGlobal = wheel("Global")
        // Older presets split-tone instead.
        if look.gradeShadows.isZero, let saturation = number("SplitToningShadowSaturation"), saturation != 0 {
            look.gradeShadows = Wheel(hue: number("SplitToningShadowHue") ?? 0, saturation: saturation)
        }
        if look.gradeHighlights.isZero, let saturation = number("SplitToningHighlightSaturation"), saturation != 0 {
            look.gradeHighlights = Wheel(hue: number("SplitToningHighlightHue") ?? 0, saturation: saturation)
        }
        look.gradeBlending = number("ColorGradeBlending") ?? 50
        look.gradeBalance = number("ColorGradeBalance", "SplitToningBalance") ?? 0
        look.monochrome = v["ConvertToGrayscale"]?.lowercased() == "true"
        look.grain = number("GrainAmount") ?? 0
        look.grainSize = number("GrainSize") ?? 25
        look.grainRoughness = number("GrainFrequency") ?? 50
        look.vignette = number("PostCropVignetteAmount") ?? 0
        look.vignetteMidpoint = number("PostCropVignetteMidpoint") ?? 50
        look.vignetteFeather = number("PostCropVignetteFeather") ?? 50
        let plain: Set<String> = ["", "Adobe Color", "Adobe Standard", "Embedded", "Adobe Monochrome"]
        if let profile = reader.profile ?? v["CameraProfile"], !plain.contains(profile) { look.profile = profile }
        look.masks = reader.masks
        return look
    }
}

/// Reads a Camera Raw XMP: the preset's own `crs:` values (as attributes of
/// its description, or as elements), its lists (curves, name), the profile
/// it asks for, and how many local edits it has. Values inside other
/// structures (filters, masks, the profile's own settings) stay out.
private final class XMPReader: NSObject, XMLParserDelegate {
    var values: [String: String] = [:]
    var lists: [String: [String]] = [:]
    var profile: String?
    /// The profile's table digest and Amount, from its crs:Look.
    var lookTable: String?
    var lookAmount: Double?
    /// Tables kept as text anywhere in the packet, by digest.
    var tables: [String: String] = [:]
    var masks = 0
    private var stack: [String] = []
    private var text = ""
    private var hadChild: [Bool] = []

    private static let localEdits: Set<String> = ["crs:MaskGroupBasedCorrections", "crs:GradientBasedCorrections",
                                                  "crs:CircularGradientBasedCorrections", "crs:PaintBasedCorrections"]

    /// Inside one of the preset's own structures (not just its description).
    private var nested: Bool { stack.contains { $0.hasPrefix("crs:") } }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        if !hadChild.isEmpty { hadChild[hadChild.count - 1] = true }
        for (key, value) in attributes where key.hasPrefix("crs:Table_") { tables[String(key.dropFirst(10))] = value }
        let inLook = stack.contains("crs:Look") && !stack.contains("crs:Preset")
        if inLook, elementName == "crs:Parameters" || stack.last == "crs:Parameters", let digest = attributes["crs:RGBTable"] {
            lookTable = digest
        }
        if elementName == "rdf:Description" {
            if !nested {
                for (key, value) in attributes where key.hasPrefix("crs:") {
                    let name = String(key.dropFirst(4))
                    if values[name] == nil { values[name] = value }
                }
            } else if stack.last == "crs:Look", !stack.contains("crs:Preset") {
                profile = attributes["crs:Name"]
                lookAmount = attributes["crs:Amount"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            }
        }
        if elementName == "crs:Look", let name = attributes["crs:Name"] { profile = name }
        if elementName == "rdf:li", stack.count >= 2, Self.localEdits.contains(stack[stack.count - 2]) { masks += 1 }
        stack.append(elementName)
        hadChild.append(false)
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard let name = stack.popLast() else { return }
        let leaf = !(hadChild.popLast() ?? true)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard leaf else { return }
        if name == "rdf:li", stack.count >= 2 {
            // A list item: its owner is the crs: element around the Seq/Alt.
            let owner = stack[stack.count - 2]
            if owner.hasPrefix("crs:"), stack.filter({ $0.hasPrefix("crs:") }).count == 1 {
                lists[String(owner.dropFirst(4)), default: []].append(value)
            }
        } else if name.hasPrefix("crs:"), !nested, !value.isEmpty {
            let key = String(name.dropFirst(4))
            if values[key] == nil { values[key] = value }
        }
    }
}

// MARK: The colour table

extension PocketCameraLook {
    /// The look's colour work as a cube of `size`³ entries, RGBA floats,
    /// red varying fastest (as Core Image's colour cube wants it), in sRGB.
    /// `strength` scales the whole look: 0 is none, 1 as made, 2 twice as far.
    public func cube(size: Int = 33, strength: Double = 1) -> [Float] {
        let tone = toneTable(count: 1024)
        let channels = [curveRed, curveGreen, curveBlue].map { Self.isLinear($0) ? nil : Self.spline($0) }
        let base = table.map(Table.Sampler.init)
        var data = [Float](repeating: 0, count: size * size * size * 4)
        var index = 0
        let step = 1 / Double(size - 1)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let input = (Double(r) * step, Double(g) * step, Double(b) * step)
                    var out = color(input.0, input.1, input.2, tone: tone, channels: channels, base: base)
                    if strength != 1 {
                        out = (Self.clamp(input.0 + (out.0 - input.0) * strength), Self.clamp(input.1 + (out.1 - input.1) * strength),
                               Self.clamp(input.2 + (out.2 - input.2) * strength))
                    }
                    data[index] = Float(out.0); data[index + 1] = Float(out.1); data[index + 2] = Float(out.2); data[index + 3] = 1
                    index += 4
                }
            }
        }
        return data
    }

    /// One colour through the look (sRGB in, sRGB out).
    public func apply(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let channels = [curveRed, curveGreen, curveBlue].map { Self.isLinear($0) ? nil : Self.spline($0) }
        return color(r, g, b, tone: toneTable(count: 1024), channels: channels, base: table.map(Table.Sampler.init))
    }

    private func color(_ r0: Double, _ g0: Double, _ b0: Double, tone: [Double],
                       channels: [((Double) -> Double)?], base: Table.Sampler?) -> (Double, Double, Double) {
        // The profile first, as Lightroom starts from it.
        let start = base?.apply(r0, g0, b0) ?? (r0, g0, b0)
        // White balance and exposure, in linear light.
        var r = Self.linear(start.0), g = Self.linear(start.1), b = Self.linear(start.2)
        let warm = temperature / 100, magenta = tint / 100
        r *= 1 + 0.3 * warm
        b *= 1 - 0.3 * warm
        g *= 1 - 0.2 * magenta
        let gain = pow(2, exposure)
        r = Self.gamma(r * gain); g = Self.gamma(g * gain); b = Self.gamma(b * gain)

        // Tone: the whole image, then each channel.
        func lookup(_ x: Double) -> Double {
            let position = Self.clamp(x) * Double(tone.count - 1)
            let low = Int(position), high = min(tone.count - 1, low + 1), t = position - Double(low)
            return tone[low] + (tone[high] - tone[low]) * t
        }
        r = lookup(r); g = lookup(g); b = lookup(b)
        if let red = channels[0] { r = red(r) }
        if let green = channels[1] { g = green(g) }
        if let blue = channels[2] { b = blue(b) }

        // HSL, colour by colour.
        if mix.contains(where: { !$0.isZero }) {
            var (h, s, l) = Self.hsl(r, g, b)
            var hueShift = 0.0, satScale = 0.0, lumShift = 0.0
            for band in Band.allCases {
                let weight = Self.weight(of: band, at: h)
                guard weight > 0 else { continue }
                let shift = mix[band.rawValue]
                hueShift += weight * shift.hue / 100 * 30
                satScale += weight * shift.saturation / 100
                lumShift += weight * shift.luminance / 100
            }
            h = (h + hueShift).truncatingRemainder(dividingBy: 360)
            if h < 0 { h += 360 }
            l = Self.clamp(l + lumShift * 0.25 * s)
            s = Self.clamp(s * (1 + satScale))
            (r, g, b) = Self.rgb(h, s, l)
        }

        // Colour grading: a tint for the shadows, midtones and highlights, and one for all.
        let wheels = [gradeShadows, gradeMidtones, gradeHighlights, gradeGlobal]
        if wheels.contains(where: { !$0.isZero }) {
            let luma = Self.luma(r, g, b)
            let weights = gradeWeights(luma)
            for (wheel, weight) in zip(wheels, weights) where !wheel.isZero && weight > 0 {
                let tintColour = Self.rgb(wheel.hue, 1, 0.5)
                let tintLuma = Self.luma(tintColour.0, tintColour.1, tintColour.2)
                let amount = wheel.saturation / 100 * 0.45 * weight
                r += (tintColour.0 - tintLuma) * amount + wheel.luminance / 100 * 0.2 * weight
                g += (tintColour.1 - tintLuma) * amount + wheel.luminance / 100 * 0.2 * weight
                b += (tintColour.2 - tintLuma) * amount + wheel.luminance / 100 * 0.2 * weight
            }
        }

        // Vibrance (the duller colours more), then saturation.
        if vibrance != 0 || saturation != 0 || monochrome {
            let luma = Self.luma(r, g, b)
            let chroma = max(r, g, b) - min(r, g, b)
            let scale = monochrome ? 0 : (1 + vibrance / 100 * (1 - Self.clamp(chroma))) * (1 + saturation / 100)
            r = luma + (r - luma) * scale
            g = luma + (g - luma) * scale
            b = luma + (b - luma) * scale
        }
        return (Self.clamp(r), Self.clamp(g), Self.clamp(b))
    }

    /// How much each grading wheel (shadows, midtones, highlights, global) acts at this brightness.
    func gradeWeights(_ luma: Double) -> [Double] {
        let middle = Self.clamp(0.5 + gradeBalance / 200 * 0.5)
        let spread = 0.25 + 0.5 * Self.clamp(gradeBlending / 100)
        let shadow = pow(Self.clamp(1 - luma / max(0.01, middle + spread * (1 - middle))), 2)
        let highlight = pow(Self.clamp((luma - middle * (1 - spread)) / max(0.01, 1 - middle * (1 - spread))), 2)
        let mid = Self.clamp(1 - shadow - highlight)
        return [shadow, mid, highlight, 0.5]
    }

    /// The whole image's tone, `count` steps from black to white: blacks
    /// and whites, shadows and highlights, contrast, the parametric curve,
    /// then the point curve.
    public func toneTable(count: Int) -> [Double] {
        let curve = Self.isLinear(self.curve) ? nil : Self.spline(self.curve)
        let edges = [0] + splits.map { $0 / 100 } + [1]
        return (0..<count).map { index in
            var y = Double(index) / Double(count - 1)
            y += blacks / 100 * 0.12 * pow(1 - Self.clamp(y), 3)
            y += whites / 100 * 0.12 * pow(Self.clamp(y), 3)
            var x = Self.clamp(y)
            y += shadows / 100 * 0.22 * 6.75 * x * (1 - x) * (1 - x)
            x = Self.clamp(y)
            y += highlights / 100 * 0.22 * 6.75 * x * x * (1 - x)
            x = Self.clamp(y)
            y += contrast / 100 * 0.9 * (x * x * (3 - 2 * x) - x)
            for region in 0..<4 where parametric[region] != 0 {
                x = Self.clamp(y)
                let low = edges[region], high = edges[region + 1]
                let centre = (low + high) / 2, width = max(0.05, (high - low) * 0.6)
                y += parametric[region] / 100 * 0.15 * exp(-pow((x - centre) / width, 2))
            }
            if let curve { y = curve(Self.clamp(y)) }
            return Self.clamp(y)
        }
    }

    // MARK: Helpers

    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

    static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    static func gamma(_ c: Double) -> Double {
        let c = clamp(c)
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    /// A smooth curve through Lightroom's points (0…255), never overshooting
    /// between them (monotone cubic), flat beyond the ends.
    public static func spline(_ raw: [Point]) -> (Double) -> Double {
        var points: [(Double, Double)] = []
        for point in raw.sorted(by: { $0.x < $1.x }) where points.last.map({ point.x / 255 > $0.0 + 1e-9 }) ?? true {
            points.append((clamp(point.x / 255), clamp(point.y / 255)))
        }
        guard points.count >= 2 else { return { $0 } }
        let n = points.count
        var slopes = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { slopes[i] = (points[i + 1].1 - points[i].1) / (points[i + 1].0 - points[i].0) }
        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            tangents[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
        }
        for i in 0..<(n - 1) where slopes[i] == 0 {
            tangents[i] = 0
            tangents[i + 1] = 0
        }
        for i in 0..<(n - 1) where slopes[i] != 0 {
            let a = tangents[i] / slopes[i], b = tangents[i + 1] / slopes[i]
            let length = a * a + b * b
            if length > 9 {
                let t = 3 / length.squareRoot()
                tangents[i] = t * a * slopes[i]
                tangents[i + 1] = t * b * slopes[i]
            }
        }
        return { x in
            if x <= points[0].0 { return points[0].1 }
            if x >= points[n - 1].0 { return points[n - 1].1 }
            var i = 0
            while i < n - 2, x > points[i + 1].0 { i += 1 }
            let h = points[i + 1].0 - points[i].0, t = (x - points[i].0) / h
            let t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * points[i].1 + (t3 - 2 * t2 + t) * h * tangents[i]
                + (-2 * t3 + 3 * t2) * points[i + 1].1 + (t3 - t2) * h * tangents[i + 1]
        }
    }

    /// How much an HSL colour owns a hue: 1 at its centre, fading to 0 at its neighbours'.
    static func weight(of band: Band, at hue: Double) -> Double {
        let centres = Band.allCases.map(\.center)
        let i = band.rawValue
        let previous = i == 0 ? centres[7] - 360 : centres[i - 1]
        let next = i == 7 ? centres[0] + 360 : centres[i + 1]
        for h in [hue, hue - 360, hue + 360] {
            if h >= previous, h <= band.center { return (h - previous) / (band.center - previous) }
            if h > band.center, h <= next { return (next - h) / (next - band.center) }
        }
        return 0
    }

    static func hsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let high = max(r, g, b), low = min(r, g, b)
        let l = (high + low) / 2
        guard high - low > 1e-9 else { return (0, 0, l) }
        let d = high - low
        let s = l > 0.5 ? d / (2 - high - low) : d / (high + low)
        var h: Double
        if high == r { h = (g - b) / d + (g < b ? 6 : 0) } else if high == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        return (h, s, l)
    }

    static func rgb(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
        guard s > 1e-9 else { return (l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func channel(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        let hue = h / 360
        return (channel(hue + 1 / 3), channel(hue), channel(hue - 1 / 3))
    }
}

// MARK: The camera's own

extension PocketCameraLook {
    /// No look: the camera as it sees.
    public static let natural = PocketCameraLook(id: "natural", name: "Natural")

    public static let warm400: PocketCameraLook = {
        var look = PocketCameraLook(id: "warm400", name: "Warm 400")
        look.temperature = 18
        look.tint = 4
        look.contrast = 12
        look.shadows = 14
        look.highlights = -12
        look.saturation = -6
        look.gradeHighlights = Wheel(hue: 40, saturation: 18)
        look.gradeShadows = Wheel(hue: 25, saturation: 10)
        look.grain = 22
        look.vignette = -12
        return look
    }()

    public static let mono: PocketCameraLook = {
        var look = PocketCameraLook(id: "mono", name: "Mono")
        look.monochrome = true
        look.contrast = 28
        look.blacks = -10
        look.grain = 32
        look.grainSize = 30
        look.vignette = -16
        return look
    }()

    public static let tealNight: PocketCameraLook = {
        var look = PocketCameraLook(id: "tealNight", name: "Teal Night")
        look.temperature = -14
        look.contrast = 16
        look.blacks = -8
        look.saturation = -10
        look.gradeShadows = Wheel(hue: 195, saturation: 28)
        look.gradeHighlights = Wheel(hue: 35, saturation: 16)
        look.mix[Band.orange.rawValue] = Shift(saturation: 10)
        look.mix[Band.blue.rawValue] = Shift(hue: -12, saturation: -10)
        look.grain = 14
        return look
    }()

    public static let builtIn: [PocketCameraLook] = [natural] + fujifilm + [warm400, mono, tealNight]
}

// MARK: Presets on the Mac

/// A Lightroom preset file found on the Mac, as it is.
public struct PocketLookFile: Codable, Hashable, Sendable {
    public var name: String
    public var data: Data
    public init(name: String, data: Data) { self.name = name; self.data = data }
}

/// What the Mac has for the camera: the Lightroom presets it found, and the
/// folder the camera's shots go to.
public struct PocketLookShelf: Codable, Hashable, Sendable {
    public var presets: [PocketLookFile]
    public var shots: String
    public init(presets: [PocketLookFile], shots: String) { self.presets = presets; self.shots = shots }

    /// At most this many presets travel, each at most this big.
    public static let maxPresets = 60
    public static let maxPresetBytes = 256 << 10
}
