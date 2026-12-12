// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

// Zenith fork: Desktop Widgets' hero animation, under the rules of
// docs/SETTINGS-KIT.md: a few shapes from `t`, a 4 second loop, no blur
// modifier, and a still frame (t = 1.1) with a lyric line lit.

/// Desktop Widgets: a little wallpaper in the icon's squircle with a clock in
/// one corner and lyric bars in the other; the lit line moves down a row
/// each beat, and the clock's colon blinks with it.
struct ZenithDesktopWidgetsHeroArt: ZenithHeroAnimation {
    func art(_ context: ZenithHeroArtContext) -> some View {
        let p = ZenithKitEase.phase(context.t, period: 4)
        let light = context.tint.light.color
        let deep = context.tint.deep.color
        // Three lines, one lit at a time, a beat each, then back to the first.
        let beat = p * 3
        let lit = Int(beat) % 3
        let fade = ZenithKitEase.smooth(min(1, (beat - Double(Int(beat))) * 4))
        let screen = RoundedRectangle(cornerRadius: 7, style: .continuous)
        ZStack {
            ForEach(0..<3, id: \.self) { ring in
                Circle()
                    .stroke(light.opacity(0.16 - Double(ring) * 0.04), lineWidth: 1.5)
                    .frame(width: 128 + CGFloat(ring) * 22, height: 128 + CGFloat(ring) * 22)
            }
            ZStack {
                context.base
                ZStack(alignment: .bottomLeading) {
                    screen.fill(LinearGradient(colors: [deep, light], startPoint: .topLeading, endPoint: .bottomTrailing))
                    VStack(alignment: .leading, spacing: 3.5) {
                        ForEach(0..<3, id: \.self) { row in
                            let on = row == lit
                            let wasOn = row == (lit + 2) % 3
                            let opacity = on ? 0.45 + 0.55 * fade : wasOn ? 1 - 0.55 * fade : 0.45
                            Capsule()
                                .fill(Color.white.opacity(opacity))
                                .frame(width: [26, 20, 30][row], height: 3.5)
                        }
                    }
                    .padding(.leading, 6)
                    .padding(.bottom, 6)
                    Text(verbatim: p.truncatingRemainder(dividingBy: 0.5) >= 0.25 ? "9:41" : "9 41")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 5)
                        .padding(.trailing, 6)
                }
                .frame(width: 60, height: 46)
                .clipShape(screen)
            }
            .frame(width: 100, height: 100)
            .offset(y: -2 * (ZenithKitEase.pulse(context.t, period: 4) - 0.5))
        }
    }
}

extension ZenithHeroAnimation where Self == ZenithDesktopWidgetsHeroArt {
    static var desktopWidgets: Self { .init() }
}
