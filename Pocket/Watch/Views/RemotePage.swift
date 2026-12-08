// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Remote's buttons on the wrist: previous / play-pause / next, a slide back
/// and forward (the arrow keys) with Mission Control between them, mute, the
/// lock, and the Mac's volume on the Digital Crown, one press per detent.
/// It shows while the Mac has Remote's buttons on; otherwise one line says
/// where to turn them on. No scroll view: the crown is the volume here.
struct RemotePage: View {
    @Environment(WatchModel.self) private var model
    /// The crown's detent; only its moves count, one press each.
    @State private var detent = 0
    /// Counts volume presses, for the speaker's bounce.
    @State private var nudges = 0
    @State private var louder = true

    var body: some View {
        Group {
            if model.remoteButtons { remote } else { off }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(K.fg.opacity(0.12).gradient, for: .tabView)
    }

    private var remote: some View {
        let reachable = model.freshness().isReachable
        let locked = model.state?.locked ?? false
        let playing = model.state?.nowPlaying?.playing == true
        return VStack(spacing: 6) {
            Eyebrow(text: "Remote").frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                key("backward.fill", "Previous", .previous)
                key(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play", .playPause, big: true)
                key("forward.fill", "Next", .next)
            }
            // A locked Mac takes no keys, so nothing reaches its password field.
            HStack(spacing: 4) {
                key("chevron.left", "Previous slide", .shortcut(PocketRemoteKeyPress(.left)))
                key("rectangle.3.group", "Mission Control", .missionControl)
                key("chevron.right", "Next slide", .shortcut(PocketRemoteKeyPress(.right)))
            }
            .disabled(locked)
            HStack(spacing: 4) {
                key("speaker.slash.fill", "Mute", .mute)
                volume
                lockKey(locked)
            }
        }
        .disabled(!reachable)
        .opacity(reachable ? 1 : 0.45)
        .focusable(reachable)
        .digitalCrownRotation(detent: $detent, from: -100_000, through: 100_000, by: 1, sensitivity: .low,
                              isContinuous: false, isHapticFeedbackEnabled: false)
        .onChange(of: detent) { old, new in crowned(new - old) }
    }

    private var off: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Remote")
            Image(systemName: "av.remote").font(.system(size: 24, weight: .semibold)).foregroundStyle(K.muted)
            Text("Turn on Remote in Zenith.").font(.system(size: 17, weight: .bold)).foregroundStyle(K.fg)
                .fixedSize(horizontal: false, vertical: true)
            Text("Its buttons show here then.").font(.system(size: 13)).foregroundStyle(K.muted)
        }
    }

    private func key(_ symbol: String, _ label: String, _ action: PocketRemoteAction, big: Bool = false) -> some View {
        Button {
            if model.press(action) { Haptics.tap() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: big ? 20 : 15, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(label)
    }

    /// The lock goes as Pocket's own command, as on the Mac page: the Mac's
    /// lock screen then says the Watch asked, and the note says once it's done.
    private func lockKey(_ locked: Bool) -> some View {
        Button {
            model.lock()
        } label: {
            ZStack {
                if model.isBusy(.lock) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: locked ? "lock.fill" : "lock").font(.system(size: 15, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(.glass)
        .disabled(locked)
        .accessibilityLabel(locked ? "Your Mac is locked" : "Lock your Mac")
    }

    /// Not a button: where the crown's presses show.
    private var volume: some View {
        VStack(spacing: 1) {
            Image(systemName: louder ? "speaker.wave.3.fill" : "speaker.wave.1.fill")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(K.fg)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: nudges)
            Text("Crown").font(.system(size: 9, weight: .semibold)).foregroundStyle(K.faint)
        }
        .frame(maxWidth: .infinity, minHeight: 38)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mac volume")
        .accessibilityHint("Turn the Digital Crown.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: crowned(1)
            case .decrement: crowned(-1)
            @unknown default: break
            }
        }
    }

    /// One volume press per detent, a light tap each; a quick spin sends
    /// what the pacer lets through and no more.
    private func crowned(_ steps: Int) {
        guard steps != 0 else { return }
        louder = steps > 0
        for _ in 0..<min(abs(steps), 3) {
            guard model.press(louder ? .volumeUp : .volumeDown) else { return }
            nudges += 1
            Haptics.soft()
        }
    }
}
