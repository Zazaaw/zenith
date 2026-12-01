// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

// Zenith fork: LocalSend's hero animation, under the rules of
// docs/SETTINGS-KIT.md: a few shapes from `t`, 4 and 2 second loops, no blur,
// and a still frame (t = 1.1) with a file on its way.

/// LocalSend: a phone on the left and a PC on the right; files hop from one
/// to the other along an arc over the icon, which sends a soft ring out
/// each time one passes, as a device announcing itself on the Wi‑Fi.
struct ZenithLocalSendHeroArt: ZenithHeroAnimation {
    func art(_ context: ZenithHeroArtContext) -> some View {
        let ring = ZenithKitEase.phase(context.t, period: 2)
        let device = Color.primary.opacity(context.dark ? 0.5 : 0.35)
        ZStack {
            Circle()
                .stroke(context.tint.light.color.opacity(0.55 * (1 - ring)), lineWidth: 1.5)
                .frame(width: 92 + 60 * ring, height: 92 + 60 * ring)
            phone(device)
                .offset(x: -74, y: 18)
            computer(device)
                .offset(x: 74, y: 20)
            ForEach(0..<3, id: \.self) { index in
                file(context, index: index)
            }
            context.icon.offset(y: -2 * (ZenithKitEase.pulse(context.t, period: 4) - 0.5))
        }
    }

    /// A file along the arc, a third of the loop after the one before it,
    /// fading in as it leaves the phone and out as it reaches the PC.
    private func file(_ context: ZenithHeroArtContext, index: Int) -> some View {
        let p = ZenithKitEase.phase(context.t, period: 4, offset: Double(index) / 3)
        let x = -66 + 132 * p
        let y = 6 - 70 * 4 * p * (1 - p)
        let fade = min(1, min(p, 1 - p) * 6)
        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(context.tint.light.color.opacity(0.95))
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.white.opacity(0.7), lineWidth: 0.75))
            .frame(width: 12, height: 15)
            .rotationEffect(.degrees(-20 + 40 * p))
            .offset(x: x, y: y)
            .opacity(fade)
    }

    private func phone(_ color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(color, lineWidth: 2)
            Capsule().fill(color).frame(width: 8, height: 2).offset(y: -18)
        }
        .frame(width: 26, height: 46)
    }

    private func computer(_ color: Color) -> some View {
        VStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(color, lineWidth: 2).frame(width: 46, height: 31)
            Capsule().fill(color).frame(width: 56, height: 3)
        }
    }
}

extension ZenithHeroAnimation where Self == ZenithLocalSendHeroArt {
    static var localSend: Self { .init() }
}
