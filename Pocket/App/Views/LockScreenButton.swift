// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Puts Claude's turn, or the Mac's timer, on the Lock Screen, and takes it off.
struct LockScreenButton: View {
    let kind: PocketCard.Kind
    @Environment(PocketModel.self) private var model
    @State private var following = false
    @State private var busy = false

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            Task {
                await press()
                busy = false
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: following ? "checkmark" : "lock.iphone").font(.system(size: 13, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(following ? "On the lock screen" : "Follow on the lock screen").font(K.sans(14, bold: true))
            }
            .foregroundStyle(K.fg)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background(K.track, in: Capsule())
            .contentShape(Capsule())
        }
        .pressable()
        .accessibilityHint(following ? "Takes it off the lock screen" : "")
        .onAppear { following = PocketFollow.shared.isFollowing(kind) }
        .animation(Motion.quick, value: following)
    }

    private func press() async {
        if following {
            await PocketFollow.shared.unfollow(kind)
        } else if !PocketFollow.isAllowed {
            model.show("Turn on Live Activities for Pocket in iPhone Settings.", ok: false)
        } else {
            let started = kind == .claude ? await PocketFollow.shared.followClaude() : await PocketFollow.shared.followTimer()
            if !started { model.show("There's nothing running to follow.", ok: false) }
        }
        following = PocketFollow.shared.isFollowing(kind)
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
