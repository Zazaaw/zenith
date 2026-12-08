// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import PocketKit

/// The Remote tab's modes, in the picker's order.
enum RemoteMode: String, CaseIterable, Identifiable {
    case buttons, trackpad, keyboard, screen, gamepad

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The picker's label, short enough for five side by side.
    var short: String {
        switch self {
        case .keyboard: return "Keys"
        case .gamepad: return "Game"
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .buttons: return "square.grid.3x3.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.fill"
        case .keyboard: return "keyboard"
        case .screen: return "display"
        case .gamepad: return "gamecontroller.fill"
        }
    }

    /// Only Buttons can go through the relay.
    var needsLocal: Bool { self != .buttons }

    /// Whether the Mac lets the phone use it. The keyboard comes with the
    /// trackpad: both are input the Mac takes over the local link.
    func offered(by offer: PocketRemoteOffer) -> Bool {
        switch self {
        case .buttons: return offer.buttons
        case .trackpad, .keyboard, .gamepad: return offer.trackpad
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
    /// The Mac's sound plays on the phone while its screen is shared.
    static let screenSound = "pocket.remote.screenSound"
    /// The keyboard rises when a text field on the Mac takes the focus.
    static let autoKeyboard = "pocket.remote.autoKeyboard"
    /// The side controls' pages, as JSON (`RemoteRails`), and the page each shows.
    static let railsLeft = "pocket.remote.rails.left"
    static let railsRight = "pocket.remote.rails.right"
    static let railsLeftPage = "pocket.remote.rails.leftPage"
    static let railsRightPage = "pocket.remote.rails.rightPage"
    /// The side controls beside the full-screen trackpad held upright.
    static let railsPortrait = "pocket.remote.rails.portrait"
    /// The side controls beside (or over) the full-screen screen.
    static let railsScreen = "pocket.remote.rails.screen"
    /// The full-screen screen fills the phone, its edges cut off, instead of fitting.
    static let screenFill = "pocket.remote.screenFill"
    /// The gamepad's keys (`RemoteGamepadLayout`).
    static let gamepadLayout = "pocket.remote.gamepad.layout"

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
    ] + RemoteButtons.placements.map { .placeWindow($0) }

    /// Window placements offered, in the editor's order.
    static let placements: [PocketWindowPlacement] = [
        .leftHalf, .rightHalf, .maximize, .center, .restore,
        .topHalf, .bottomHalf, .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds,
        .topLeft, .topRight, .bottomLeft, .bottomRight, .previousDisplay, .nextDisplay,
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
        case .placeWindow(let placement): return placementTitle(placement)
        }
    }

    static func placementTitle(_ placement: PocketWindowPlacement) -> String {
        switch placement {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .leftTwoThirds: return "Left Two Thirds"
        case .rightTwoThirds: return "Right Two Thirds"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .restore: return "Restore"
        case .previousDisplay: return "Previous Display"
        case .nextDisplay: return "Next Display"
        }
    }

    /// What the editor's rows say under the title.
    static func detail(_ action: PocketRemoteAction) -> String {
        switch action {
        case .openApp(let bundleID): return "opens " + bundleID
        case .shortcut: return "presses a shortcut"
        case .fullScreen: return "⌃⌘F on the front window"
        case .space: return "pauses most players in a browser"
        case .placeWindow: return "the front window, by Zenith"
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
        case .placeWindow(let placement): return placementSymbol(placement)
        }
    }

    static func placementSymbol(_ placement: PocketWindowPlacement) -> String {
        switch placement {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .leftThird: return "rectangle.leadingthird.inset.filled"
        case .centerThird: return "rectangle.center.inset.filled"
        case .rightThird: return "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds: return "rectangle.leadinghalf.inset.filled"
        case .rightTwoThirds: return "rectangle.trailinghalf.inset.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .maximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .restore: return "arrow.uturn.backward"
        case .previousDisplay: return "rectangle.portrait.and.arrow.forward"
        case .nextDisplay: return "rectangle.portrait.and.arrow.right"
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

/// ⌘ ⌥ ⌃ ⇧ in the Mac's order, with their glyphs and names.
enum RemoteModifierKeys {
    static let order: [(modifier: PocketModifiers, title: String, name: String)] = [
        (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command"),
    ]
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

// MARK: - Side controls

/// One control in a side column of a full-screen view.
enum RemoteRailItem: Codable, Hashable {
    /// A Buttons action (works through the relay too).
    case action(PocketRemoteAction)
    /// A key, with whatever modifiers are armed.
    case key(PocketRemoteKey)
    /// ⌘ ⌥ ⌃ ⇧, held for the next key (`PocketModifiers` raw value).
    case modifier(UInt8)
    /// A strip dragged up or down a step at a time.
    case volume, brightness
    /// Raises or lowers the iOS keyboard.
    case keyboard
    /// The phone's clipboard text onto the Mac's, and back.
    case clipboardToMac, clipboardFromMac
    /// Speaks into the Mac: what's heard is typed there.
    case dictate
    /// Held, the phone moves the pointer through the air.
    case airMouse

    /// Room it takes in a column: a strip three buttons' worth.
    var slots: Int {
        switch self {
        case .volume, .brightness: return 3
        default: return 1
        }
    }

    /// Needs the local link (Buttons actions also go through the relay).
    var needsLocal: Bool {
        switch self {
        case .key, .modifier, .keyboard, .clipboardToMac, .clipboardFromMac, .dictate, .airMouse: return true
        case .action, .volume, .brightness: return false
        }
    }
}

/// A page of a side column: a name and up to `RemoteRails.slotsPerPage`.
struct RemoteRailPage: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var items: [RemoteRailItem]

    var slots: Int { items.reduce(0) { $0 + $1.slots } }
}

enum RemoteRailSide: String, CaseIterable, Identifiable {
    case left, right

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var key: String { self == .left ? RemotePrefs.railsLeft : RemotePrefs.railsRight }
    var pageKey: String { self == .left ? RemotePrefs.railsLeftPage : RemotePrefs.railsRightPage }
}

/// The side columns of the full-screen screen and trackpad: their pages,
/// as stored, and how each control reads.
enum RemoteRails {
    /// Six buttons stand in a column on a landscape iPhone.
    static let slotsPerPage = 6
    static let maxPages = 8

    static let copy = PocketRemoteKeyPress(.character("c"), .command)
    static let paste = PocketRemoteKeyPress(.character("v"), .command)
    static let undo = PocketRemoteKeyPress(.character("z"), .command)
    static let cut = PocketRemoteKeyPress(.character("x"), .command)
    static let selectAll = PocketRemoteKeyPress(.character("a"), .command)
    static let screenshot = PocketRemoteKeyPress(.character("4"), [.command, .shift])
    /// ⌥⌘P, Keynote's Play Slideshow.
    static let playSlides = PocketRemoteKeyPress(.character("p"), [.command, .option])

    /// The first set, made once so its pages keep their ids.
    static func defaults(_ side: RemoteRailSide) -> [RemoteRailPage] {
        side == .left ? firstLeft : firstRight
    }

    private static let firstLeft = makeDefaults(.left)
    private static let firstRight = makeDefaults(.right)

    private static func makeDefaults(_ side: RemoteRailSide) -> [RemoteRailPage] {
        switch side {
        case .left:
            return [
                RemoteRailPage(name: "Sound", items: [.volume, .action(.mute), .action(.playPause)]),
                RemoteRailPage(name: "Media", items: [.action(.previous), .action(.playPause), .action(.next)]),
                RemoteRailPage(name: "Desktop", items: [.action(.spaceLeft), .action(.spaceRight), .action(.missionControl),
                                                        .action(.appExpose), .action(.showDesktop)]),
                RemoteRailPage(name: "Windows", items: [.action(.placeWindow(.leftHalf)), .action(.placeWindow(.rightHalf)),
                                                        .action(.placeWindow(.maximize)), .action(.placeWindow(.center)),
                                                        .action(.placeWindow(.nextDisplay)), .action(.placeWindow(.restore))]),
                RemoteRailPage(name: "Present", items: [.airMouse, .key(.left), .key(.right), .key(.escape),
                                                        .action(.shortcut(playSlides))]),
            ]
        case .right:
            return [
                RemoteRailPage(name: "Display", items: [.brightness, .keyboard, .action(.sleepDisplay)]),
                RemoteRailPage(name: "Clipboard", items: [.clipboardToMac, .clipboardFromMac, .dictate,
                                                          .action(.shortcut(copy)), .action(.shortcut(paste))]),
                RemoteRailPage(name: "Keys", items: [.key(.escape), .key(.tab), .key(.up), .key(.down), .key(.left), .key(.right)]),
                RemoteRailPage(name: "Hold", items: [.modifier(PocketModifiers.command.rawValue), .modifier(PocketModifiers.option.rawValue),
                                                     .modifier(PocketModifiers.control.rawValue), .modifier(PocketModifiers.shift.rawValue),
                                                     .key(.return), .key(.delete)]),
                RemoteRailPage(name: "Shortcuts", items: [.action(.shortcut(copy)), .action(.shortcut(paste)), .action(.shortcut(undo)),
                                                          .action(.closeWindow), .action(.shortcut(screenshot))]),
                RemoteRailPage(name: "Apps", items: [.action(.spotlight), .action(.launchpad),
                                                     .action(.openApp(bundleID: "com.apple.Safari")),
                                                     .action(.openApp(bundleID: "com.apple.finder"))]),
            ]
        }
    }

    /// What the editor offers, besides an app to open and a shortcut.
    static let catalog: [(section: String, items: [RemoteRailItem])] = [
        ("Controls", [.volume, .brightness, .keyboard, .dictate, .airMouse, .clipboardToMac, .clipboardFromMac]),
        ("Keys", [.key(.escape), .key(.tab), .key(.return), .key(.delete), .key(.space),
                  .key(.up), .key(.down), .key(.left), .key(.right), .key(.pageUp), .key(.pageDown)]),
        ("Hold", RemoteModifierKeys.order.map { .modifier($0.modifier.rawValue) }),
        ("Shortcuts", [copy, paste, cut, undo, selectAll, screenshot, playSlides].map { .action(.shortcut($0)) }),
        ("Buttons", RemoteButtons.catalog.map { .action($0) }),
    ]

    /// A column as stored; empty or unreadable is the first set. Pages
    /// keep what fits.
    static func decode(_ json: String, side: RemoteRailSide) -> [RemoteRailPage] {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let pages = try? JSONDecoder().decode([RemoteRailPage].self, from: data), !pages.isEmpty else { return defaults(side) }
        return Array(pages.prefix(maxPages)).map(fitted)
    }

    static func encode(_ pages: [RemoteRailPage]) -> String {
        guard let data = try? JSONEncoder().encode(pages) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The page with what doesn't fit left off the end.
    static func fitted(_ page: RemoteRailPage) -> RemoteRailPage {
        var page = page
        var used = 0
        page.items = page.items.filter { item in
            guard used + item.slots <= slotsPerPage else { return false }
            used += item.slots
            return true
        }
        return page
    }

    static func fits(_ item: RemoteRailItem, in page: RemoteRailPage) -> Bool {
        page.slots + item.slots <= slotsPerPage
    }

    static func title(_ item: RemoteRailItem) -> String {
        switch item {
        case .action(.shortcut(let press)): return shortcutName(press) ?? press.label
        case .action(let action): return RemoteButtons.title(action)
        case .key(let key): return key.name
        case .modifier(let raw): return RemoteModifierKeys.order.first { $0.modifier.rawValue == raw }?.name ?? "Modifier"
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .keyboard: return "Keyboard"
        case .clipboardToMac: return "Clipboard to Mac"
        case .clipboardFromMac: return "Clipboard from Mac"
        case .dictate: return "Dictate"
        case .airMouse: return "Air Mouse"
        }
    }

    static func detail(_ item: RemoteRailItem) -> String {
        switch item {
        case .action(.shortcut(let press)): return "presses " + press.label
        case .action(let action): return RemoteButtons.detail(action)
        case .key: return "a key, with what's held"
        case .modifier: return "held for the next key"
        case .volume, .brightness: return "drag up or down, tap a half"
        case .keyboard: return "raises the iPhone keyboard"
        case .clipboardToMac: return "this iPhone's copied text, on the Mac"
        case .clipboardFromMac: return "the Mac's copied text, on this iPhone"
        case .dictate: return "speak, and it's typed on the Mac"
        case .airMouse: return "hold, and point the iPhone"
        }
    }

    /// A symbol, or nil where the control shows its key instead.
    static func symbol(_ item: RemoteRailItem) -> String? {
        switch item {
        case .action(.shortcut(let press)): return shortcutSymbol(press)
        case .action(let action): return RemoteButtons.symbol(action)
        case .key(let key):
            switch key {
            case .up: return "arrow.up"
            case .down: return "arrow.down"
            case .left: return "arrow.left"
            case .right: return "arrow.right"
            case .return: return "return"
            case .delete: return "delete.left"
            case .tab: return "arrow.right.to.line"
            case .space: return "space"
            default: return nil
            }
        case .modifier: return nil
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .keyboard: return "keyboard"
        case .clipboardToMac: return "arrow.up.doc.on.clipboard"
        case .clipboardFromMac: return "arrow.down.doc"
        case .dictate: return "mic.fill"
        case .airMouse: return "cursorarrow.motionlines"
        }
    }

    /// The text a control without a symbol shows: esc, ⌘, ⌘C.
    static func glyph(_ item: RemoteRailItem) -> String {
        switch item {
        case .action(.shortcut(let press)): return press.label
        case .key(let key): return key.label
        case .modifier(let raw): return RemoteModifierKeys.order.first { $0.modifier.rawValue == raw }?.title ?? "?"
        default: return title(item)
        }
    }

    private static func shortcutName(_ press: PocketRemoteKeyPress) -> String? {
        switch press {
        case copy: return "Copy"
        case paste: return "Paste"
        case undo: return "Undo"
        case cut: return "Cut"
        case selectAll: return "Select All"
        case screenshot: return "Screenshot"
        case playSlides: return "Play Slideshow"
        default: return nil
        }
    }

    private static func shortcutSymbol(_ press: PocketRemoteKeyPress) -> String? {
        switch press {
        case copy: return "doc.on.doc"
        case paste: return "doc.on.clipboard"
        case undo: return "arrow.uturn.backward"
        case cut: return "scissors"
        case selectAll: return "selection.pin.in.out"
        case screenshot: return "camera.viewfinder"
        case playSlides: return "play.rectangle.fill"
        default: return nil
        }
    }
}
