// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import PocketKit

/// The Remote tab's modes, in the picker's order.
enum RemoteMode: String, CaseIterable, Identifiable {
    case buttons, trackpad, keyboard, screen

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .buttons: return "square.grid.3x3.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.fill"
        case .keyboard: return "keyboard"
        case .screen: return "display"
        }
    }

    /// Only Buttons can go through the relay.
    var needsLocal: Bool { self != .buttons }

    /// Whether the Mac lets the phone use it. The keyboard comes with the
    /// trackpad: both are input the Mac takes over the local link.
    func offered(by offer: PocketRemoteOffer) -> Bool {
        switch self {
        case .buttons: return offer.buttons
        case .trackpad, .keyboard: return offer.trackpad
        case .screen: return offer.screen
        }
    }

    static func offered(by offer: PocketRemoteOffer?) -> [RemoteMode] {
        guard let offer else { return [] }
        return allCases.filter { $0.offered(by: offer) }
    }
}

/// How touches over the shared screen act.
enum RemoteScreenStyle: String, CaseIterable, Identifiable {
    /// The finger is the pointer: a tap clicks where it lands.
    case touch
    /// The picture is a trackpad: one finger moves the pointer.
    case trackpad

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Where Remote's preferences live (`@AppStorage`).
enum RemotePrefs {
    static let speed = "pocket.remote.speed"
    static let naturalScrolling = "pocket.remote.naturalScrolling"
    static let tapToClick = "pocket.remote.tapToClick"
    static let quality = "pocket.remote.quality"
    static let fps = "pocket.remote.fps"
    /// A `RemoteMode` raw value, or `lastUsed`.
    static let startMode = "pocket.remote.startMode"
    static let lastMode = "pocket.remote.lastMode"
    static let buttons = "pocket.remote.buttons"
    static let screenStyle = "pocket.remote.screenStyle"

    static let lastUsed = "last"
    static let defaultSpeed = 1.5
    static let speedRange = 0.5...3.0
    static let frameRates = [30, 60]
}

/// The Buttons grid: what it holds by default, what can be added, and how
/// each button reads.
enum RemoteButtons {
    static let defaults: [PocketRemoteAction] = [
        .playPause, .previous, .next,
        .volumeDown, .volumeUp, .mute,
        .brightnessDown, .brightnessUp, .missionControl,
        .appSwitcher, .showDesktop, .space,
        .fullScreen, .lockScreen,
    ]

    /// Every button without a parameter, in the editor's order.
    static let catalog: [PocketRemoteAction] = [
        .playPause, .previous, .next,
        .volumeDown, .volumeUp, .mute,
        .brightnessDown, .brightnessUp,
        .missionControl, .appSwitcher, .showDesktop, .launchpad, .spotlight,
        .spaceLeft, .spaceRight, .appExpose,
        .fullScreen, .space, .closeWindow, .quitApp,
        .lockScreen, .sleepDisplay,
    ]

    /// Apps offered for Open app. The Mac checks the bundle id and says
    /// when it has no such app.
    static let apps: [(name: String, bundleID: String)] = [
        ("Safari", "com.apple.Safari"),
        ("Finder", "com.apple.finder"),
        ("Music", "com.apple.Music"),
        ("Spotify", "com.spotify.client"),
        ("Zenith", "id.satuvisual.zenith"),
        ("Notes", "com.apple.Notes"),
        ("Mail", "com.apple.mail"),
        ("Calendar", "com.apple.iCal"),
        ("Messages", "com.apple.MobileSMS"),
        ("Terminal", "com.apple.Terminal"),
        ("System Settings", "com.apple.systempreferences"),
    ]

    /// The grid as stored: JSON of the actions; empty or unreadable is the default set.
    static func decode(_ json: String) -> [PocketRemoteAction] {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let actions = try? JSONDecoder().decode([PocketRemoteAction].self, from: data) else { return defaults }
        return unique(actions)
    }

    static func encode(_ actions: [PocketRemoteAction]) -> String {
        guard let data = try? JSONEncoder().encode(unique(actions)) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Each button once, in its first place.
    static func unique(_ actions: [PocketRemoteAction]) -> [PocketRemoteAction] {
        var seen = Set<PocketRemoteAction>()
        return actions.filter { seen.insert($0).inserted }
    }

    static func title(_ action: PocketRemoteAction) -> String {
        switch action {
        case .playPause: return "Play/Pause"
        case .next: return "Next"
        case .previous: return "Previous"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .mute: return "Mute"
        case .brightnessUp: return "Brighter"
        case .brightnessDown: return "Dimmer"
        case .missionControl: return "Mission Control"
        case .spaceLeft: return "Desktop Left"
        case .spaceRight: return "Desktop Right"
        case .appExpose: return "App Windows"
        case .appSwitcher: return "App Switcher"
        case .showDesktop: return "Show Desktop"
        case .launchpad: return "Launchpad"
        case .spotlight: return "Spotlight"
        case .fullScreen: return "Full Screen"
        case .space: return "Space"
        case .closeWindow: return "Close Window"
        case .quitApp: return "Quit App"
        case .lockScreen: return "Lock"
        case .sleepDisplay: return "Display Off"
        case .openApp(let bundleID): return appName(bundleID)
        case .shortcut(let press): return press.label
        }
    }

    /// What the editor's rows say under the title.
    static func detail(_ action: PocketRemoteAction) -> String {
        switch action {
        case .openApp(let bundleID): return "opens " + bundleID
        case .shortcut: return "presses a shortcut"
        case .fullScreen: return "⌃⌘F on the front window"
        case .space: return "pauses most players in a browser"
        default: return "a Mac key"
        }
    }

    static func symbol(_ action: PocketRemoteAction) -> String {
        switch action {
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .previous: return "backward.fill"
        case .volumeUp: return "speaker.wave.3.fill"
        case .volumeDown: return "speaker.wave.1.fill"
        case .mute: return "speaker.slash.fill"
        case .brightnessUp: return "sun.max.fill"
        case .brightnessDown: return "sun.min.fill"
        case .missionControl: return "rectangle.3.group"
        case .spaceLeft: return "rectangle.lefthalf.inset.filled.arrow.left"
        case .spaceRight: return "rectangle.righthalf.inset.filled.arrow.right"
        case .appExpose: return "rectangle.grid.2x2"
        case .appSwitcher: return "square.stack.3d.up"
        case .showDesktop: return "menubar.dock.rectangle"
        case .launchpad: return "square.grid.3x3"
        case .spotlight: return "magnifyingglass"
        case .fullScreen: return "arrow.up.left.and.arrow.down.right"
        case .space: return "space"
        case .closeWindow: return "xmark.square"
        case .quitApp: return "power"
        case .lockScreen: return "lock.fill"
        case .sleepDisplay: return "moon.fill"
        case .openApp: return "arrow.up.forward.app"
        case .shortcut: return "command"
        }
    }

    /// A preset's name, or the bundle id's last word ("com.example.Notes" → "Notes").
    static func appName(_ bundleID: String) -> String {
        if let app = apps.first(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) { return app.name }
        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// A bundle id as typed: trimmed, and plausible (letters, digits, dots, dashes).
    static func cleanBundleID(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        guard trimmed.count >= 3, trimmed.count <= 200, trimmed.contains("."),
              trimmed.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return trimmed
    }
}

/// The keys a shortcut can use besides a character, in the picker's order.
enum RemoteKeys {
    static let special: [PocketRemoteKey] = [
        .return, .tab, .space, .delete, .forwardDelete, .escape,
        .up, .down, .left, .right, .home, .end, .pageUp, .pageDown,
    ] + (1...12).map { PocketRemoteKey.function($0) }
}

extension PocketRemoteKey {
    /// As a Mac menu prints it: ↩, ⇥, ←, F5, A.
    var label: String {
        switch self {
        case .return: return "↩"
        case .tab: return "⇥"
        case .space: return "Space"
        case .delete: return "⌫"
        case .forwardDelete: return "⌦"
        case .escape: return "esc"
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .home: return "↖"
        case .end: return "↘"
        case .pageUp: return "⇞"
        case .pageDown: return "⇟"
        case .function(let n): return "F\(n)"
        case .character(let c): return c.uppercased()
        }
    }

    /// The key's name for VoiceOver and the picker.
    var name: String {
        switch self {
        case .return: return "Return"
        case .tab: return "Tab"
        case .space: return "Space"
        case .delete: return "Delete"
        case .forwardDelete: return "Forward Delete"
        case .escape: return "Escape"
        case .up: return "Up Arrow"
        case .down: return "Down Arrow"
        case .left: return "Left Arrow"
        case .right: return "Right Arrow"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        case .function(let n): return "F\(n)"
        case .character(let c): return c.uppercased()
        }
    }
}

extension PocketModifiers {
    /// In the Mac's order: ⌃⌥⇧⌘.
    var label: String {
        var out = ""
        if contains(.control) { out += "⌃" }
        if contains(.option) { out += "⌥" }
        if contains(.shift) { out += "⇧" }
        if contains(.command) { out += "⌘" }
        return out
    }
}

extension PocketRemoteKeyPress {
    /// "⌘⇧4", "⌃⌥←".
    var label: String { modifiers.label + key.label }
}
