// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Reads the display of a prepaid electricity meter (a Hexing HXE116) from a
/// photo. Text recognition reads the print on the meter's face well but loses
/// the display: thin bars, no decimal point, the bottom hidden by the bezel.
/// So the print tells where the display is, however the photo was held, and
/// each bar of each digit is looked at on its own.
public enum PocketMeterReader {
    public struct Point: Hashable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    /// A line of print found in the photo, by the middle of its left and right edge, in pixels from the top left.
    public struct Line: Sendable {
        public var text: String, left: Point, right: Point
        public init(_ text: String, left: Point, right: Point) { self.text = text; self.left = left; self.right = right }
    }

    /// A photo's brightness, row by row from the top.
    public struct Gray: Sendable {
        public var width: Int, height: Int, pixels: [UInt8]
        public init(width: Int, height: Int, pixels: [UInt8]) { self.width = width; self.height = height; self.pixels = pixels }
        func at(_ point: Point) -> Double? {
            guard point.x >= 0, point.y >= 0, point.x < Double(width - 1), point.y < Double(height - 1) else { return nil }
            let i = Int(point.x), j = Int(point.y), a = point.x - Double(i), b = point.y - Double(j), at = j * width + i
            return (Double(pixels[at]) * (1 - a) + Double(pixels[at + 1]) * a) * (1 - b)
                + (Double(pixels[at + width]) * (1 - a) + Double(pixels[at + width + 1]) * a) * b
        }
    }

    /// What the display can be asked for, by the code typed on the meter.
    public enum Screen: String, Codable, CaseIterable, Sendable {
        case left = "kwh", watts = "47", volts = "41", amps = "44"
        public var decimals: Int { self == .left ? 2 : self == .volts ? 1 : 3 }
    }

    public struct Reading: Sendable, Equatable {
        public var screen: Screen
        public var value: Double
        /// How the display writes it: "38.16".
        public var text: String
        /// Each digit's corners in the photo, from the first to the last.
        public var boxes: [[Point]]
        public init(screen: Screen, value: Double, text: String, boxes: [[Point]]) { self.screen = screen; self.value = value; self.text = text; self.boxes = boxes }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// Not enough of the meter's print is in view.
        case noMeter
        /// The meter is there, but its digits aren't clear.
        case unclear
        /// A screen Pocket doesn't use, by its code.
        case otherScreen(String)
    }

    // MARK: Where the display is

    /// The print, in the meter's own measure: the red warning above the
    /// display runs from (0, 0) to (1, 0).
    static let print: [(pattern: String, left: Point?, right: Point?)] = [
        ("SEGEL", Point(0.001, 0.001), Point(1, 0.001)),
        ("^Status Kredit", Point(0.182, 0.494), nil),
        ("imp/k", nil, Point(0.850, 0.497)),
        ("^MILIK", Point(-0.069, 0.517), nil),
        ("Fase Tunggal", Point(-0.075, 0.778), Point(0.672, 0.785)),
        ("Cukup$", nil, Point(0.513, 0.544)),
        ("Sedikit$", nil, Point(0.679, 0.594)),
        ("IP54$", nil, Point(0.513, 0.971)),
        ("2014$", nil, Point(0.228, 1.035)),
    ]

    /// A plane seen from anywhere: eight numbers, the ninth is 1.
    struct View: Sendable {
        var h: [Double]
        func callAsFunction(_ p: Point) -> Point {
            let w = h[6] * p.x + h[7] * p.y + 1
            return Point((h[0] * p.x + h[1] * p.y + h[2]) / w, (h[3] * p.x + h[4] * p.y + h[5]) / w)
        }

        /// The best fit of `from` onto `to`; nil when the points don't settle it.
        init?(_ from: [Point], _ to: [Point]) {
            guard from.count == to.count, from.count >= 4 else { return nil }
            let scale = max(1, to.reduce(0) { max($0, abs($1.x), abs($1.y)) })
            var m = Array(repeating: Array(repeating: 0.0, count: 9), count: 8)
            for (a, big) in zip(from, to) {
                let b = Point(big.x / scale, big.y / scale)
                let rows: [([Double], Double)] = [([a.x, a.y, 1, 0, 0, 0, -b.x * a.x, -b.x * a.y], b.x), ([0, 0, 0, a.x, a.y, 1, -b.y * a.x, -b.y * a.y], b.y)]
                for (row, target) in rows {
                    for i in 0..<8 { for j in 0..<8 { m[i][j] += row[i] * row[j] }; m[i][8] += row[i] * target }
                }
            }
            for i in 0..<8 {
                let pivot = (i..<8).max { abs(m[$0][i]) < abs(m[$1][i]) } ?? i
                m.swapAt(i, pivot)
                guard abs(m[i][i]) > 1e-12 else { return nil }
                for r in 0..<8 where r != i {
                    let f = m[r][i] / m[i][i]
                    for c in i..<9 { m[r][c] -= f * m[i][c] }
                }
            }
            h = (0..<8).map { m[$0][8] / m[$0][$0] * ($0 < 6 ? scale : 1) }
        }
    }

    /// From the meter's measure to the photo's pixels.
    static func view(_ lines: [Line]) -> View? {
        var pairs: [(Point, Point)] = []
        for (pattern, left, right) in print {
            guard let line = lines.first(where: { $0.text.trimmingCharacters(in: .whitespaces).range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }) else { continue }
            if let left { pairs.append((left, line.left)) }
            if let right { pairs.append((right, line.right)) }
        }
        // A line cut short or read as part of another is off by more than print ever is: it goes, the worst first.
        while pairs.count >= 6 {
            guard let view = View(pairs.map { $0.0 }, pairs.map { $0.1 }) else { return nil }
            let one = view(Point(0, 0)), end = view(Point(1, 0)), size = hypot(end.x - one.x, end.y - one.y)
            let off = pairs.map { hypot(view($0.0).x - $0.1.x, view($0.0).y - $0.1.y) / size }
            guard let worst = off.indices.max(by: { off[$0] < off[$1] }), size > 60 else { return nil }
            if off[worst] < 0.02 { return view }
            pairs.remove(at: worst)
        }
        return nil
    }

    // MARK: The digits

    /// The bars in the order a, b, c, e, f, g. The one at the bottom is left
    /// out: the bezel hides it from below, and no two digits need it.
    static let digits: [(Character, [Bool])] = [
        ("0", [true, true, true, true, true, false]), ("1", [false, true, true, false, false, false]), ("2", [true, true, false, true, false, true]),
        ("3", [true, true, true, false, false, true]), ("4", [false, true, true, false, true, true]), ("5", [true, false, true, false, true, true]),
        ("6", [true, false, true, true, true, true]), ("7", [true, true, true, false, false, false]), ("8", [true, true, true, true, true, true]),
        ("9", [true, true, true, false, true, true]),
    ]

    /// A row of digits: the middle of its last digit's middle bar, and how far apart and how big they are.
    struct Row {
        var last: Point, pitch: Double, wide: Double, tall: Double
        static let big = Row(last: Point(0.8475, 0.235), pitch: 0.0875, wide: 1, tall: 1)
        static let code = Row(last: Point(0.860, 0.120), pitch: 0.0555, wide: 0.66, tall: 0.54)
        func center(_ fromEnd: Int) -> Point { Point(last.x - Double(fromEnd) * pitch, last.y) }
    }

    /// Each bar's middle and half its length, from the middle of the digit.
    private static let bars: [(x: Double, y: Double, across: Bool)] = [
        (0.003, -0.0555, true), (0.0280, -0.027, false), (0.0220, 0.027, false), (-0.0300, 0.027, false), (-0.0235, -0.027, false), (0, 0, true),
    ]
    private static let holes = [Point(0.003, -0.028), Point(-0.004, 0.026)]

    /// How much darker each bar is than the display around it.
    private static func darkness(_ image: Gray, _ view: View, _ row: Row, _ index: Int, shift: Point) -> [Double]? {
        let c = row.center(index)
        func mean(_ points: [Point]) -> Double? {
            var sum = 0.0
            for p in points {
                guard let v = image.at(view(Point(c.x + shift.x + p.x * row.wide, c.y + shift.y + p.y * row.tall))) else { return nil }
                sum += v
            }
            return sum / Double(points.count)
        }
        guard let paper = mean(holes.flatMap { h in [Point(h.x - 0.006, h.y), h, Point(h.x + 0.006, h.y), Point(h.x, h.y - 0.008), Point(h.x, h.y + 0.008)] }), paper > 1 else { return nil }
        var out: [Double] = []
        for bar in bars {
            // Leans with the digit: its top is further right than its bottom.
            let line = stride(from: -1.0, through: 1.0, by: 0.5).map { t in
                bar.across ? Point(bar.x + t * 0.014, bar.y) : Point(bar.x - t * 0.0022, bar.y + t * 0.014)
            }
            guard let v = mean(line) else { return nil }
            out.append((paper - v) / paper)
        }
        return out
    }

    /// The digit these bars make, and how sure that is: the gap between its faintest bar and the darkest place without one.
    private static func digit(_ bars: [Double]) -> (Character, Double) {
        var best: (Character, Double) = ("?", -1)
        for (name, on) in digits {
            var least = Double.infinity, most = -Double.infinity
            for (value, lit) in zip(bars, on) { if lit { least = min(least, value) } else { most = max(most, value) } }
            // An 8 has nothing dark missing; paper itself is what it is held against.
            let gap = least - max(most, 0)
            if gap > best.1 { best = (name, gap) }
        }
        return best
    }

    /// Every digit has two bars at least.
    private static func blank(_ bars: [Double], against level: Double) -> Bool { bars.sorted()[4] < level * 0.35 }

    /// Moves digits about until they stand out the most: the display lies a little behind the print.
    private static func settle(_ image: Gray, _ view: View, _ row: Row, _ which: Range<Int>, around start: Point = Point(0, 0), reach: Double, step: Double) -> (shift: Point, sure: Double)? {
        var tried: [(shift: Point, sure: Double, ink: Double)] = []
        let steps = Int((reach / step).rounded())
        for i in -steps...steps {
            for j in -steps...steps {
                let shift = Point(start.x + Double(i) * step, start.y + Double(j) * step)
                var sum = 0.0, ink = 0.0
                for index in which {
                    guard let bars = darkness(image, view, row, index, shift: shift) else { sum -= 1; continue }
                    sum += digit(bars).1; ink += bars.reduce(0) { $0 + max($1, 0) }
                }
                tried.append((shift, sum / Double(which.count), ink))
            }
        }
        // A little off, a 3 stands out as clearly as a 1 made of its right side:
        // among the places about as sure, the one that leaves the least ink out.
        guard let most = tried.map(\.sure).max() else { return nil }
        return tried.filter { $0.sure >= most - abs(most) * 0.15 }.max { $0.ink < $1.ink }.map { ($0.shift, $0.sure) }
    }

    /// The least a digit's bars must stand out for it to count.
    static let clear = 0.045

    public static func read(_ image: Gray, lines: [Line]) -> Result<Reading, Failure> {
        guard let view = view(lines) else { return .failure(.noMeter) }
        // The last two are always there: "0.05", "0.004".
        guard let place = settle(image, view, .big, 0..<2, reach: 0.024, step: 0.004), place.sure > clear * 0.6 else { return .failure(.unclear) }
        var text = "", corners: [(Int, Point)] = [], level = 0.0, shift = place.shift
        for index in 0..<7 {
            // Each digit is found from the one after it, so a slight turn never adds up.
            guard let near = settle(image, view, .big, index..<index + 1, around: shift, reach: 0.008, step: 0.002),
                  let bars = darkness(image, view, .big, index, shift: near.shift) else { break }
            if index == 0 { level = bars.max() ?? 0 }
            if blank(bars, against: level) { break }
            let (name, sure) = digit(bars)
            // Half a digit is never left out in silence: a missing first digit is another number.
            guard sure > max(clear, level * 0.25) else { return .failure(.unclear) }
            text.insert(name, at: text.startIndex); corners.append((index, near.shift)); shift = near.shift
        }
        var screen = Screen.left
        if let code = settle(image, view, .code, 0..<2, around: place.shift, reach: 0.012, step: 0.002), code.sure > max(clear, level * 0.3) {
            let name = [1, 0].compactMap { darkness(image, view, .code, $0, shift: code.shift).map { String(digit($0).0) } }.joined()
            guard let known = Screen(rawValue: name) else { return .failure(.otherScreen(name)) }
            screen = known
        }
        guard text.count > screen.decimals else { return .failure(.unclear) }
        text.insert(".", at: text.index(text.endIndex, offsetBy: -screen.decimals))
        guard let value = Double(text), screen != .volts || (150...280).contains(value) else { return .failure(.unclear) }
        let boxes = corners.reversed().map { index, shift -> [Point] in
            let c = Row.big.center(index), x = c.x + shift.x, y = c.y + shift.y
            return [Point(x - 0.036, y - 0.068), Point(x + 0.044, y - 0.068), Point(x + 0.034, y + 0.06), Point(x - 0.046, y + 0.06)].map { view($0) }
        }
        return .success(Reading(screen: screen, value: value, text: text, boxes: boxes))
    }
}
