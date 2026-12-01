// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

// Zenith fork: Lid Fold's hero animation, under the rules of
// docs/SETTINGS-KIT.md: a few shapes from `t`, a 4 second loop, no blur
// modifier (the softness is drawn as fading bars), and a still frame
// (t = 1.1) with the screen part way folded. The tilt is drawn (a narrowing
// top and a shorter screen), not a 3D transform.

/// Lid Fold: a laptop in the icon's squircle whose screen tilts back as the
/// lid closes, its top rows fading into a dark edge, holds, and lifts back
/// up sharp; a dot rides the lid's arc around the icon.
struct ZenithLidFoldHeroArt: ZenithHeroAnimation {
    func art(_ context: ZenithHeroArtContext) -> some View {
        let p = ZenithKitEase.phase(context.t, period: 4)
        // Open, closing, held part way, opening again.
        let fold = p < 0.1 ? 0 : p < 0.45 ? 0.75 * ZenithKitEase.smooth((p - 0.1) / 0.35)
            : p < 0.7 ? 0.75 : 0.75 * (1 - ZenithKitEase.smooth((p - 0.7) / 0.2))
        let light = context.tint.light.color
        let deep = context.tint.deep.color
        let screen = ZenithLidFoldScreenShape(inset: 0.16 * fold)
        // The lid's travel around the icon: from straight up (open) toward the right (closed).
        let angle = Angle.degrees(-90 + 80 * fold)
        ZStack {
            Circle()
                .trim(from: 0.75, to: 0.75 + 80.0 / 360)
                .stroke(light.opacity(0.35), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
                .frame(width: 150, height: 150)
            Circle()
                .fill(light)
                .frame(width: 9, height: 9)
                .shadow(color: light.opacity(0.6), radius: 4)
                .offset(x: 75 * cos(angle.radians), y: 75 * sin(angle.radians))
            ZStack {
                context.base
                ZStack(alignment: .top) {
                    screen.fill(LinearGradient(colors: [deep, light], startPoint: .top, endPoint: .bottom))
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(0..<4, id: \.self) { row in
                            Capsule()
                                .fill(Color.white.opacity(0.85 * (1 - fold * Double(4 - row) / 4.4)))
                                .frame(width: [30, 22, 34, 18][row], height: 3.5)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.leading, 7)
                    .frame(width: 50, height: 34, alignment: .topLeading)
                    .clipShape(screen)
                    screen.fill(LinearGradient(colors: [.black.opacity(0.7 * fold), .clear],
                                               startPoint: .top, endPoint: .center))
                }
                .frame(width: 50, height: 34)
                .scaleEffect(x: 1, y: 1 - 0.45 * fold, anchor: .bottom)
                .offset(y: -6)
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.62)], startPoint: .top,
                                         endPoint: .bottom))
                    .frame(width: 62, height: 5)
                    .offset(y: 13.5)
            }
            .frame(width: 100, height: 100)
            .offset(y: -2 * (ZenithKitEase.pulse(context.t, period: 4) - 0.5))
        }
    }
}

/// The laptop screen: a rounded rectangle whose top edge narrows by `inset`
/// (a share of the width each side) as it tilts away.
struct ZenithLidFoldScreenShape: Shape {
    var inset: Double

    func path(in rect: CGRect) -> Path {
        let top = rect.width * inset
        let radius: CGFloat = 4
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + top + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - top - radius, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: rect.minY + radius),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top + radius, y: rect.minY),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

extension ZenithHeroAnimation where Self == ZenithLidFoldHeroArt {
    static var lidFold: Self { .init() }
}
