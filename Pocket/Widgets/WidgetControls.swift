// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppIntents
import PocketKit
import SwiftUI
import WidgetKit

/// Control Center (and the Lock Screen's and Action button's controls):
/// lock the Mac, keep it awake for an hour, its microphone, play or pause
/// what it plays, and open Pocket's Remote. The toggles and play/pause read
/// the Mac's state from the widgets' file (or its box when that is old).

struct LockControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "id.satuvisual.zenith.pocket.lock") {
            ControlWidgetButton(action: LockMacIntent()) {
                Label("Lock Mac", systemImage: "lock.laptopcomputer")
            }
        }
        .displayName("Lock Mac")
        .description("Locks your Mac through Zenith.")
    }
}

struct AwakeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "id.satuvisual.zenith.pocket.awake", provider: MacValue(read: AwakeRead())) { isOn in
            ControlWidgetToggle("Keep Mac Awake", isOn: isOn, action: KeepAwakeIntent()) { on in
                Label(on ? "On" : "Off", systemImage: on ? "cup.and.saucer.fill" : "cup.and.saucer")
            }
        }
        .displayName("Keep Mac Awake")
        .description("Keeps your Mac awake for an hour, or lets it sleep.")
    }
}

struct MicControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "id.satuvisual.zenith.pocket.mic", provider: MacValue(read: MicRead())) { isOn in
            ControlWidgetToggle("Mac Mic", isOn: isOn, action: MacMicIntent()) { on in
                Label(on ? "On" : "Muted", systemImage: on ? "mic.fill" : "mic.slash.fill")
            }
        }
        .displayName("Mac Mic")
        .description("Mutes or unmutes your Mac's microphone.")
    }
}

/// A button, not a toggle: the Mac's player may have changed since the
/// state was read, and one press always flips it. Its symbol says what a
/// tap does as far as Pocket knows.
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "id.satuvisual.zenith.pocket.playpause", provider: MacValue(read: PlayingRead())) { playing in
            ControlWidgetButton(action: MacPlayPauseIntent()) {
                Label(playing ? "Pause Mac" : "Play Mac", systemImage: playing ? "pause.fill" : "play.fill")
            }
        }
        .displayName("Play/Pause Mac")
        .description("Plays or pauses what plays on your Mac.")
    }
}

struct RemoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "id.satuvisual.zenith.pocket.remote") {
            ControlWidgetButton(action: OpenRemoteIntent()) {
                Label("Mac Remote", systemImage: "av.remote.fill")
            }
        }
        .displayName("Mac Remote")
        .description("Opens Pocket's Remote for your Mac.")
    }
}

// MARK: Values

/// One reading of the Mac's state for a toggle.
protocol MacRead: Sendable {
    var preview: Bool { get }
    func value(_ snapshot: PocketWidgetSnapshot?, now: Date) -> Bool
}

struct AwakeRead: MacRead {
    var preview: Bool { false }
    func value(_ snapshot: PocketWidgetSnapshot?, now: Date) -> Bool { PocketWidgetPresentation.awakeIsOn(snapshot, now: now) }
}

struct MicRead: MacRead {
    var preview: Bool { true }
    func value(_ snapshot: PocketWidgetSnapshot?, now: Date) -> Bool { PocketWidgetPresentation.micIsOn(snapshot) }
}

struct PlayingRead: MacRead {
    var preview: Bool { false }
    func value(_ snapshot: PocketWidgetSnapshot?, now: Date) -> Bool { snapshot?.mac?.state.nowPlaying?.playing == true }
}

struct MacValue<Read: MacRead>: ControlValueProvider {
    let read: Read

    var previewValue: Bool { read.preview }

    func currentValue() async throws -> Bool {
        guard let pairing = PairingStore.load() else { return read.preview }
        let now = Date()
        return read.value(await WidgetVault.current(pairing, now: now), now: now)
    }
}
