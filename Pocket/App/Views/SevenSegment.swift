// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// A number the way the meter shows it. New digits come on bar by bar, as a
/// display does when it changes screens (`lit` from 0 to 1).
struct SevenSegments: View, Animatable {
    let text: String
    let height: CGFloat
    var lit: Double = 1
    nonisolated var animatableData: Double { get { lit } set { lit = newValue } }

    static let ink = Color(red: 0.094, green: 0.125, blue: 0.102)
    nonisolated static let gap: CGFloat = 0.058, dot: CGFloat = 0.067

    /// Drawn on 50 by 90.
    nonisolated fileprivate static let bars: [(Character, [(CGFloat, CGFloat)])] = [
        ("a", [(9, 5), (41, 5), (34, 13), (16, 13)]), ("b", [(43, 7), (43, 43), (39, 46), (35, 41), (35, 15)]), ("c", [(43, 83), (43, 47), (39, 44), (35, 49), (35, 75)]),
        ("d", [(9, 85), (41, 85), (34, 77), (16, 77)]), ("e", [(7, 83), (7, 47), (11, 44), (15, 49), (15, 75)]), ("f", [(7, 7), (7, 43), (11, 46), (15, 41), (15, 15)]),
        ("g", [(13, 45), (18, 41), (32, 41), (37, 45), (32, 49), (18, 49)]),
    ]
    nonisolated fileprivate static let on: [Character: String] = ["0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg", "-": "g"]

    /// Its width against its height.
    nonisolated static func ratio(_ text: String) -> CGFloat {
        let widths = text.map { $0 == "." ? dot : 50.0 / 90 }
        return widths.reduce(0, +) + gap * CGFloat(max(0, text.count - 1))
    }

    /// Where each character starts and how wide it is, in heights.
    nonisolated static func places(_ text: String) -> [(x: CGFloat, width: CGFloat)] {
        var x: CGFloat = 0
        return text.map { c in let width = c == "." ? dot : 50.0 / 90; defer { x += width + gap }; return (x, width) }
    }

    var body: some View {
        ZStack {
            Bars(text: text, lit: lit, on: false).fill(Self.ink.opacity(0.055))
            Bars(text: text, lit: lit, on: true).fill(Self.ink.opacity(0.94))
        }
        .frame(width: Self.ratio(text) * height, height: height)
        .transformEffect(CGAffineTransform(a: 1, b: 0, c: -tan(5 * .pi / 180), d: 1, tx: tan(5 * .pi / 180) * height / 2, ty: 0))
    }
}

/// The bars that are on, or the ones that aren't.
private struct Bars: Shape {
    let text: String, lit: Double, on: Bool

    nonisolated func path(in rect: CGRect) -> Path {
        let h = rect.height, scale = h / 90
        var path = Path()
        for (index, (name, place)) in zip(text, SevenSegments.places(text)).enumerated() {
            if name == "." {
                if (lit > 0.5) == on { path.addRect(CGRect(x: place.x * h, y: h * 0.905, width: place.width * h, height: place.width * h)) }
                continue
            }
            let bars = SevenSegments.on[name] ?? ""
            for (number, (bar, points)) in SevenSegments.bars.enumerated() {
                // Each bar has its own moment, the same every time.
                let turn = Double((index * 7 + number * 5 + 3) % 17) / 17
                guard (bars.contains(bar) && lit > turn) == on else { continue }
                path.addLines(points.map { CGPoint(x: place.x * h + $0.0 * scale, y: $0.1 * scale) })
                path.closeSubpath()
            }
        }
        return path
    }
}

/// The glass the digits sit behind.
struct MeterGlass: View {
    let text: String, unit: String
    var lit: Double = 1
    var digit: CGFloat = 104, height: CGFloat = 178, radius: CGFloat = 28, small: CGFloat = 17

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size.width - 44 - 10 - small * 2.3
            let tall = min(digit, room / SevenSegments.ratio(text))
            HStack(alignment: .bottom, spacing: 10) {
                SevenSegments(text: text, height: tall, lit: lit)
                Text(unit).font(K.sans(small, bold: true)).foregroundStyle(SevenSegments.ink).fixedSize().frame(minWidth: small * 2.2, alignment: .leading)
            }
            .padding(.horizontal, 22).padding(.bottom, height * 0.19)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(height: height)
        .background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.718, green: 0.773, blue: 0.682), Color(red: 0.651, green: 0.714, blue: 0.612)], startPoint: .top, endPoint: .bottom)
                    .shadow(.inner(color: Color(red: 0.08, green: 0.13, blue: 0.08).opacity(0.35), radius: 5, y: 3)))
                .strokeBorder(.black.opacity(0.18), lineWidth: 1)
        }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
