// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// A part of Pocket that lives on its Shelf and can be pinned to the island
/// bar: Remote, Files, Devices, Throw, and what comes next. Home, Claude
/// and Mac are always in the bar and are not modules. New ones go last, so
/// a saved order only grows at its end.
public enum PocketModuleID: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case remote, files, devices
    /// Throw: hold, and it falls through the notch onto the Mac.
    case throwing = "throw"
    /// Camera: film-like looks (Lightroom presets too), and every shot lands on the Mac.
    case camera
    /// Deck: keys for the Mac, made in Zenith, as a stream deck's.
    case deck
    /// Wallet: every card and ID, behind Face ID. It took E-money's place.
    case wallet
    /// Renew: how long the apps signed for 7 days have left, and doing it now.
    case renew
    /// Drive: all of Google Drive, and links that open just one folder of it.
    case drive
    /// Projects: every site on Vercel, what's only on the Mac, ideas, and a year of code.
    case projects
    /// Power: the prepaid meter, read with the camera, and the day it runs empty.
    case power
    /// Motor: the motorbike's kilometres, oil, fuel, tyres and plate.
    case motor
    /// Places: reminders that speak when you reach or leave somewhere.
    case places
    /// Alarm: comes back until a photo or a walk proves you're up.
    case alarm
    /// Meetings: records one, and finds the tasks in it.
    case meetings
    /// Wi-Fi: where it jams, how fast it is, and who's on it.
    case wifi
    /// Screens: every screenshot by what it says, and pages put aside for later.
    case screens
    public var id: String { rawValue }

    /// A name kept by an earlier build: E-money is in the Wallet now.
    public init?(saved name: String) { self.init(rawValue: name == "emoney" ? "wallet" : name) }
}

/// Which modules are on, their order on the Shelf, and the ones pinned to
/// the island bar. Kept on the phone; the Mac doesn't need to know.
public struct PocketModulePrefs: Codable, Hashable, Sendable {
    /// The island bar has room for Home, Claude, Mac, this many, and Shelf.
    public static let maxPins = 2

    /// Every module, in the Shelf's order.
    public private(set) var order: [PocketModuleID]
    /// The modules turned off: still on the Shelf, greyed, never pinned.
    public private(set) var off: Set<PocketModuleID>
    /// The pinned modules, in the Shelf's order. Always on, at most `maxPins`.
    public private(set) var pinned: [PocketModuleID]

    /// Remote and Devices pinned, so the bar looks as it did before the Shelf.
    public static let standard = PocketModulePrefs(order: PocketModuleID.allCases, off: [], pinned: [.remote, .devices])

    public init(order: [PocketModuleID], off: Set<PocketModuleID>, pinned: [PocketModuleID]) {
        self.order = order; self.off = off; self.pinned = pinned
        normalize()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A module this build no longer has is dropped instead of failing the whole read.
        func ids(_ key: CodingKeys) -> [PocketModuleID] {
            ((try? container.decode([String].self, forKey: key)) ?? []).compactMap(PocketModuleID.init(saved:))
        }
        order = ids(.order)
        off = Set(ids(.off))
        pinned = ids(.pinned)
        normalize()
    }

    private enum CodingKeys: String, CodingKey { case order, off, pinned }

    /// The modules that are on, in the Shelf's order.
    public var on: [PocketModuleID] { order.filter { !off.contains($0) } }

    public func isOn(_ id: PocketModuleID) -> Bool { !off.contains(id) }
    public func isPinned(_ id: PocketModuleID) -> Bool { pinned.contains(id) }
    /// Whether another module could be pinned now.
    public var hasRoom: Bool { pinned.count < Self.maxPins }

    /// Turning a module off also takes it out of the bar.
    public mutating func setOn(_ id: PocketModuleID, _ on: Bool) {
        if on { off.remove(id) } else { off.insert(id); pinned.removeAll { $0 == id } }
    }

    /// Pins or unpins. Returns false when pinning finds the bar full or the
    /// module off; nothing changes then.
    @discardableResult
    public mutating func setPinned(_ id: PocketModuleID, _ pin: Bool) -> Bool {
        guard pin else { pinned.removeAll { $0 == id }; return true }
        guard !pinned.contains(id) else { return true }
        guard isOn(id), hasRoom else { return false }
        pinned.append(id)
        sortPins()
        return true
    }

    /// Moves a module to `index` in the Shelf's order (clamped). The bar
    /// keeps the pins in the same relative order.
    public mutating func move(_ id: PocketModuleID, to index: Int) {
        guard let from = order.firstIndex(of: id) else { return }
        order.remove(at: from)
        order.insert(id, at: min(max(0, index), order.count))
        sortPins()
    }

    /// The bar shows its pins in the Shelf's order.
    private mutating func sortPins() {
        let order = order
        pinned.sort { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
    }

    /// Every known module once, new ones at the end; pins only those on,
    /// in the Shelf's order, and no more than fit.
    private mutating func normalize() {
        var seen = Set<PocketModuleID>()
        order = order.filter { seen.insert($0).inserted }
        order += PocketModuleID.allCases.filter { !seen.contains($0) }
        var pins = Set<PocketModuleID>()
        let wanted = pinned.filter { !off.contains($0) && pins.insert($0).inserted }
        pinned = Array(order.filter { wanted.contains($0) }.prefix(Self.maxPins))
    }
}

// MARK: Zenith's settings, from the phone

/// The few of Zenith's own settings the phone may switch, as the Mac lists
/// them: only harmless, visible ones the Mac picks (never Pocket's own
/// safety switches). The phone shows whatever arrives; the Mac refuses any
/// id it didn't list.
public struct PocketMacSettings: Codable, Hashable, Sendable {
    public struct Toggle: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// A short line under the title, as the Mac words it.
        public var detail: String
        /// An SF Symbol name.
        public var symbol: String
        /// The icon's colour by name: blue, purple, amber, emerald or red.
        /// A string, so a colour a newer Mac adds still reads (as grey).
        public var tint: String
        public var on: Bool
        public init(id: String, title: String, detail: String, symbol: String, tint: String, on: Bool) {
            self.id = id; self.title = title; self.detail = detail; self.symbol = symbol; self.tint = tint; self.on = on
        }
    }

    public var toggles: [Toggle]
    public init(toggles: [Toggle]) { self.toggles = toggles }
}
