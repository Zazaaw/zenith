// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: where the away lock keeps its choices. Off until the person
/// turns it on and picks their iPhone.
enum PocketAwayDefaults {
    static let enabled = "zenithPocketAwayLock"            // Bool, default false
    static let phoneID = "zenithPocketAwayPhoneID"         // String: the peripheral's identifier
    static let phoneName = "zenithPocketAwayPhoneName"     // String: its Bluetooth name, e.g. "paiz"
    static let distance = "zenithPocketAwayDistance"       // Int, dBm (PocketAwayDistance)
    static let delay = "zenithPocketAwayDelay"             // Int, seconds
    static let lastLock = "zenithPocketAwayLastLock"       // Double, seconds since 1970
}

/// How far the phone may go before it counts as away, as the signal
/// strength the Mac hears from it.
enum PocketAwayDistance: Int, CaseIterable {
    case near = -62
    case room = -74
    case far = -86
}

/// The away lock's settings, read once per check.
struct PocketAwaySettings: Equatable {
    var enabled: Bool
    var phoneID: String
    var phoneName: String
    var threshold: Int
    var delay: TimeInterval

    static let delayChoices = [15, 30, 60, 120]
    static let defaultDelay = 30

    var isReady: Bool { enabled && !(phoneID.isEmpty && phoneName.isEmpty) }

    static func current(_ defaults: UserDefaults = .standard) -> PocketAwaySettings {
        let distance = defaults.object(forKey: PocketAwayDefaults.distance) as? Int ?? PocketAwayDistance.room.rawValue
        let delay = defaults.object(forKey: PocketAwayDefaults.delay) as? Int ?? defaultDelay
        return PocketAwaySettings(
            enabled: defaults.bool(forKey: PocketAwayDefaults.enabled),
            phoneID: defaults.string(forKey: PocketAwayDefaults.phoneID) ?? "",
            phoneName: defaults.string(forKey: PocketAwayDefaults.phoneName) ?? "",
            threshold: PocketAwayDistance(rawValue: distance)?.rawValue ?? PocketAwayDistance.room.rawValue,
            delay: TimeInterval(delayChoices.contains(delay) ? delay : defaultDelay))
    }
}

/// A device the Mac hears that can be told apart from strangers' (macOS
/// knows its name), for the picker.
struct PocketAwayDevice: Identifiable, Equatable {
    let id: String
    var name: String
    var rssi: Int
    var seen: Date
}

/// Whether a sighting is the chosen phone: its identifier, or its name when
/// the identifier changed (the phone's Bluetooth address is private and
/// rotates; macOS keeps the name for a phone it knows).
enum PocketAwayMatch {
    static func isPhone(id: String, name: String?, settings: PocketAwaySettings) -> Bool {
        if !settings.phoneID.isEmpty, id == settings.phoneID { return true }
        guard let name, !name.isEmpty, !settings.phoneName.isEmpty else { return false }
        return name == settings.phoneName
    }
}

/// The away lock's whole decision, on plain values: the phone's smoothed
/// signal, when it was last heard, and whether it has been near since the
/// Mac was last unlocked. It locks only once the phone was near and then
/// stayed weak or silent for the whole delay; after a lock it waits for the
/// phone to come near again, so a Mac unlocked without the phone is never
/// locked over and over.
struct PocketAwayTracker: Equatable {
    private(set) var armed = false
    private(set) var smoothed: Double?
    private(set) var lastSeen: Date?
    private(set) var weakSince: Date?

    /// A reading of `rssi` dBm at `date`. CoreBluetooth reports 127 when it
    /// has no reading; those only count as "heard".
    mutating func heard(rssi: Int, at date: Date, threshold: Int) {
        lastSeen = date
        guard rssi < 0, rssi > -127 else { return }
        let value = Double(rssi)
        smoothed = smoothed.map { $0 * 0.7 + value * 0.3 } ?? value
        if let smoothed, smoothed >= Double(threshold) {
            armed = true
            weakSince = nil
        }
    }

    /// Whether to lock now. `locked` is the screen's state: while it is
    /// locked nothing counts, and the next unlock needs the phone near again.
    mutating func shouldLock(now: Date, threshold: Int, delay: TimeInterval, locked: Bool) -> Bool {
        if locked {
            reset()
            return false
        }
        guard armed, let lastSeen else { return false }
        if now.timeIntervalSince(lastSeen) >= delay { return true }
        if let smoothed, smoothed < Double(threshold) {
            let since = weakSince ?? now
            weakSince = since
            return now.timeIntervalSince(since) >= delay
        }
        weakSince = nil
        return false
    }

    /// The Mac locked (by this or anything else): start over, unarmed.
    mutating func reset() {
        armed = false
        smoothed = nil
        weakSince = nil
    }

    /// The Mac woke from sleep: the time asleep is not time away.
    mutating func woke(at date: Date) {
        if lastSeen != nil { lastSeen = date }
        weakSince = nil
    }
}
