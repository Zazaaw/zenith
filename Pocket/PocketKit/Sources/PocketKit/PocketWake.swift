// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

// A free Apple ID has no push notifications, so the Mac wakes a closed
// Pocket over Bluetooth instead: the phone offers a service only its Mac
// knows, the Mac writes a counter there, and iOS gives Pocket a few seconds
// in the background for it. With the signal comes the Mac's state, sealed as
// in its box (`PocketParcel`), because a locked phone's network mostly stays
// asleep. A Pocket that can't take it gets the bare counter and reads the box.
//
// The Mac is the one that connects, not the phone: macOS keeps a link of its
// own to the owner's iPhone (Handoff and the like), and refuses a second one
// coming the other way as a duplicate. This way the signal rides on that link.

extension PocketPairing {
    /// The Bluetooth service the phone offers its Mac.
    public var wakeServiceID: UUID { deriveUUID("bluetooth/service") }
    /// The Mac writes here when something worth a look changed.
    public var wakeCharacteristicID: UUID { deriveUUID("bluetooth/wake") }
    /// The Mac writes its sealed state here, in parts (`PocketParcel`).
    public var parcelCharacteristicID: UUID { deriveUUID("bluetooth/parcel") }
    /// What the phone asks of its Mac, one byte (`PocketWake.Asks`).
    public var followsCharacteristicID: UUID { deriveUUID("bluetooth/follows") }

    /// A random-looking (version 8) UUID from the pairing's identity.
    private func deriveUUID(_ purpose: String) -> UUID {
        var hasher = SHA256()
        hasher.update(data: Data("zenith-pocket/v1/".utf8))
        hasher.update(data: Data(purpose.utf8))
        hasher.update(data: pairID)
        var b = Array(hasher.finalize().prefix(16))
        b[6] = b[6] & 0x0F | 0x80
        b[8] = b[8] & 0x3F | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// What the Mac wakes the phone for.
public enum PocketWake {
    /// A battery at or under this, and not charging, is worth a look.
    public static let lowBattery = 20
    /// The Live Activity's step moves on at most this often.
    public static let stepsInterval: TimeInterval = 20

    /// Everything in the state worth waking the phone for, one key each: the
    /// Mac wakes it when the set differs from the last one it wrote.
    public static func keys(_ state: PocketMacState) -> Set<String> {
        var keys: Set<String> = ["locked \(state.locked)"]
        for question in state.questions { keys.insert("question \(question.id)") }
        for session in state.claude?.sessions ?? [] {
            let turn = session.turnStartedAt.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
            keys.insert("session \(session.id) \(session.state.rawValue) \(turn)")
        }
        for task in state.claude?.kickoffs ?? [] where task.state == .failed { keys.insert("failed \(task.id)") }
        for site in state.sites?.sites ?? [] where site.status == .down { keys.insert("down \(site.url)") }
        if let timer = state.tools?.timer {
            let end = timer.paused ? "paused" : timer.endsAt.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "-"
            keys.insert("timer \(timer.label) \(end)")
        }
        if let battery = state.battery, battery.percent <= lowBattery, !battery.charging, battery.pluggedIn != true {
            keys.insert("low mac")
        }
        for accessory in state.accessories where !accessory.charging {
            if let percent = accessory.percent, percent <= lowBattery { keys.insert("low \(accessory.id)") }
        }
        // Leaving the Mac while Claude waits makes its wait worth telling.
        if state.idle == true { keys.insert("idle") }
        // Now and then as the day goes, so tonight's recap has late numbers.
        if let coding = state.coding { keys.insert("coded \(coding.seconds / 1800)") }
        return keys
    }

    /// Moves on with each working session's steps.
    public static func steps(_ state: PocketMacState) -> [String] {
        (state.claude?.sessions ?? []).filter { $0.state == .working }.map { session in
            let last = session.steps.last.map { "\($0.id) \($0.phase.rawValue)" } ?? "-"
            return "\(session.id) \(last) \(session.filesChanged)"
        }
    }

    /// What the phone asks of its Mac.
    public struct Asks: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        /// It shows a Live Activity: only then does the Mac also signal each
        /// step Claude Code takes.
        public static let steps = Asks(rawValue: 1)
        /// It woke but couldn't read the box (its network sleeps with it):
        /// signal again.
        public static let again = Asks(rawValue: 2)

        public init(_ data: Data?) { self.init(rawValue: data?.first ?? 0) }
        public var data: Data { Data([rawValue]) }
    }

    /// How long the Mac waits before signalling again for a box the phone
    /// couldn't read, longer each time; nil when it has tried enough.
    public static func wait(afterMisses misses: Int) -> TimeInterval? {
        let waits: [TimeInterval] = [10, 30, 60, 120]
        return misses >= 1 && misses <= waits.count ? waits[misses - 1] : nil
    }

    /// The counter as it travels: four bytes, nothing else.
    public static func payload(_ counter: UInt32) -> Data {
        withUnsafeBytes(of: counter.bigEndian) { Data($0) }
    }
}
