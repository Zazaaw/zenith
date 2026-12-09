// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: the away lock, on Settings → iPhone & Watch. English in every
// language, like the rest of the page.

struct ZenithPocketAwayStrings {
    let section = "Away Lock"
    let footer = "Works with Pocket closed: the Mac listens to the Bluetooth your iPhone already sends. Nothing leaves the Mac."
    let lock = "Lock when my iPhone walks away"
    let lockCaption = "Locks this Mac once your iPhone has been out of reach for a while. It waits until the phone has been near again before it locks a second time, so unlocking without it won’t lock you out over and over."
    let phone = "My iPhone"
    let phoneCaption = "Only devices this Mac knows by name are listed. Hold your iPhone next to the Mac: it will be at the top."
    let choose = "Choose…"
    let distance = "Away means"
    let distanceCaption = "How weak the phone’s signal must be to count as away. Walls and pockets weaken it too, so start with Out of the room."
    let near = "A few steps away"
    let room = "Out of the room"
    let far = "Far away"
    let delay = "Lock after"
    let delayCaption = "How long the phone must stay away before the Mac locks."
    let bluetoothBlocked = "Bluetooth is off, or Zenith isn’t allowed to use it (System Settings → Privacy & Security → Bluetooth)."
    let pick = "Pick your iPhone to start."

    /// “30 seconds”, “1 minute”.
    func seconds(_ value: Int) -> String {
        if value % 60 == 0 {
            let minutes = value / 60
            return "\(minutes) \(minutes == 1 ? "minute" : "minutes")"
        }
        return "\(value) seconds"
    }

    /// “paiz is near (−52 dBm)”.
    func near(_ name: String, signal: Int) -> String { "\(name) is near (\(dbm(signal)))" }

    /// “paiz is away (−88 dBm)”.
    func away(_ name: String, signal: Int) -> String { "\(name) is away (\(dbm(signal)))" }

    /// “paiz isn’t in reach”.
    func silent(_ name: String) -> String { "\(name) isn’t in reach" }

    /// “Last locked at 10:42 when paiz walked away”.
    func lastLock(_ time: String, name: String) -> String { "Last locked at \(time) when \(name) walked away" }

    /// “paiz · −52 dBm”, a picker entry.
    func entry(_ name: String, signal: Int) -> String { "\(name) · \(dbm(signal))" }

    private func dbm(_ value: Int) -> String { value < 0 ? "−\(-value) dBm" : "\(value) dBm" }

    /// Every fixed string, for the coverage tests.
    var all: [String] {
        Mirror(reflecting: self).children.compactMap { $0.value as? String }
    }
}

extension ZenithStrings {
    /// English in every language (see the file's note).
    static func pocketAway(_ language: AppLanguage) -> ZenithPocketAwayStrings {
        ZenithPocketAwayStrings()
    }
}
