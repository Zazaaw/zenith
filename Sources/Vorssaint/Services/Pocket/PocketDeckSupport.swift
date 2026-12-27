// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

/// Zenith fork: Pocket Deck's decisions on the Mac. The keys live in Zenith
/// (PocketDeckStore); the phone sends a key's id and PocketDeckPart does
/// what `PocketDeckRules.plan` says for the key Zenith itself has under it.
/// Pure, for the unit harness.
extension PocketDefaults {
    /// Whether the phone gets the deck and may press its keys.
    static let deckEnabled = "zenithPocketDeckEnabled" // Bool, default true
}

/// What the Mac knows right now that a toggle key turns around.
struct PocketDeckNow: Equatable {
    /// nil while Mic Mute is off in Zenith.
    var micMuted: Bool?
    var awake: Bool
    var timerRunning: Bool
    /// The settings the phone may switch, as they stand.
    var settings: [String: Bool]
}

/// One key pressed, as the Mac does it.
enum PocketDeckStep: Equatable {
    /// Through Pocket as the phone's own command of that kind goes (the
    /// mic, keep-awake, the timer, a setting, a workspace, the clipboard).
    case command(PocketCommand)
    /// What Remote's buttons do, whether Remote is on or not: the key is
    /// the person's own, made on this Mac.
    case remote(PocketRemoteAction)
    case open(URL)
    case openFile(String)
    case type(String)
    case shortcut(String)
    /// Soundboard: plays the key's sound, or stops it when it plays.
    case sound(PocketDeckSound)
    case stopSounds
    /// Zenith fork: a multi-action or a dial's turn: these in order.
    case sequence([PocketDeckStep])
    /// Inside a sequence: a wait, in milliseconds.
    case wait(Int)
    case refuse(String)
}

enum PocketDeckRules {
    static let off = "Deck is off on this Mac."
    static let unknownKey = "That key isn't on your Mac's deck any more. Pull down to refresh."
    static let onPhone = "That key works on the phone."
    static let notADial = "That key isn't a dial."
    static let turnIt = "Turn that key: slide your finger left or right on it."
    static let noSteps = "That key has no steps yet. Add some in Zenith."
    static let badSteps = "That key's steps can't all run here."
    static let newer = "That key is from a newer Zenith."
    static let locked = "Your Mac is locked. Unlock it first."
    static let micOff = "Mic Mute is off in Zenith."
    static let badLink = "That key's link doesn't open."
    static let missingFile = "That file isn't on your Mac any more."
    static let emptyText = "That key has no text."
    static let longText = "That key's text is too long."
    static let noShortcut = "That key has no shortcut picked."
    static let unknownSetting = "That setting can't be changed from the phone."

    static let maximumText = 4_000

    static func plan(_ key: PocketDeckKey?, gesture: PocketDeckGesture = .tap, enabled: Bool, locked: Bool,
                     now: PocketDeckNow, fileExists: (String) -> Bool) -> PocketDeckStep {
        guard enabled else { return .refuse(off) }
        guard let key else { return .refuse(unknownKey) }
        return plan(key.action(for: gesture), title: key.title, locked: locked, now: now, fileExists: fileExists)
    }

    /// Zenith fork: a dial turned `steps` (negative: left), at most
    /// `PocketDeckDial.maxSteps` at once.
    static func plan(dial key: PocketDeckKey?, steps: Int, enabled: Bool, locked: Bool) -> PocketDeckStep {
        guard enabled else { return .refuse(off) }
        guard let key else { return .refuse(unknownKey) }
        guard case .dial(let dial) = key.action else { return .refuse(notADial) }
        let count = min(abs(steps), PocketDeckDial.maxSteps)
        guard count > 0 else { return .sequence([]) }
        let right = steps > 0
        let press = { (key: PocketRemoteKey, modifiers: PocketModifiers) in
            PocketRemoteAction.shortcut(PocketRemoteKeyPress(key, modifiers))
        }
        let action: PocketRemoteAction
        switch dial {
        case .volume: action = right ? .volumeUp : .volumeDown
        case .brightness: action = right ? .brightnessUp : .brightnessDown
        case .zoom: action = press(.character(right ? "=" : "-"), [.command])
        case .arrows: action = press(right ? .right : .left, [])
        case .tabs: action = press(.tab, right ? [.control] : [.control, .shift])
        case .history: action = press(.character("z"), right ? [.command, .shift] : [.command])
        }
        // A locked Mac turns only what makes no keystroke.
        if locked, dial != .volume, dial != .brightness { return .refuse(Self.locked) }
        return .sequence(Array(repeating: .remote(action), count: count))
    }

    private static func plan(_ action: PocketDeckAction, title: String, locked: Bool, now: PocketDeckNow,
                             fileExists: (String) -> Bool) -> PocketDeckStep {
        if locked, !allowedWhileLocked(action) { return .refuse(Self.locked) }
        switch action {
        case .remote(let remote):
            return .remote(remote)
        case .openURL(let text):
            guard let url = url(text) else { return .refuse(badLink) }
            return .open(url)
        case .openFile(let path):
            guard !path.isEmpty, fileExists(path) else { return .refuse(missingFile) }
            return .openFile(path)
        case .typeText(let text), .copyText(let text):
            guard !text.isEmpty else { return .refuse(emptyText) }
            guard text.count <= maximumText else { return .refuse(longText) }
            if case .copyText = action { return .command(.sendText(text)) }
            return .type(text)
        case .runShortcut(let name):
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 200 else { return .refuse(noShortcut) }
            return .shortcut(name)
        case .keepAwake:
            return .command(.keepAwake(minutes: now.awake ? nil : 0))
        case .muteMic:
            guard let muted = now.micMuted else { return .refuse(micOff) }
            return .command(.muteMic(!muted))
        case .timer(let minutes):
            return .command(.timer(minutes: now.timerRunning ? nil : minutes, label: title.isEmpty ? nil : title))
        case .setting(let id):
            guard let on = now.settings[id] else { return .refuse(unknownSetting) }
            return .command(.setSetting(id: id, on: !on))
        case .workspace(let id):
            return .command(.openWorkspace(id: id))
        case .soundboard(let sound):
            guard PocketSoundboardRules.isFileName(sound.file) else { return .refuse(PocketSoundboardText.missing) }
            return .sound(sound)
        case .stopSounds:
            return .stopSounds
        case .claude, .folder:
            return .refuse(onPhone)
        case .unsupported:
            return .refuse(newer)
        case .multi(let actions):
            guard !actions.isEmpty else { return .refuse(noSteps) }
            guard actions.count <= PocketDeckAction.maxSteps, actions.allSatisfy(\.isStep) else { return .refuse(badSteps) }
            var steps: [PocketDeckStep] = []
            for action in actions {
                let step = plan(action, title: title, locked: locked, now: now, fileExists: fileExists)
                // One step that can't run stops the whole key before anything happens.
                if case .refuse = step { return step }
                steps.append(step)
            }
            return .sequence(steps)
        case .pause(let milliseconds):
            return .wait(min(max(milliseconds, 0), PocketDeckDial.maxPause))
        case .dial:
            return .refuse(turnIt)
        }
    }

    /// What a locked Mac still does from the deck: sound, the mic, staying
    /// awake, the timer. Remote's own rules answer for its buttons.
    static func allowedWhileLocked(_ action: PocketDeckAction) -> Bool {
        switch action {
        case .remote, .muteMic, .keepAwake, .timer, .soundboard, .stopSounds, .pause: true
        case .multi(let actions): actions.allSatisfy(allowedWhileLocked)
        default: false
        }
    }

    /// A key's link: the web, or an app's own scheme (figma://, vscode://,
    /// x-apple.systempreferences:). Never a file, a script or raw data.
    static func url(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_048, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), !scheme.isEmpty else { return nil }
        guard !["file", "javascript", "data", "vbscript"].contains(scheme) else { return nil }
        if scheme == "http" || scheme == "https" { return url.host?.isEmpty == false ? url : nil }
        return url
    }
}

// MARK: Editing

/// What the editor does to the deck: the top level or one folder's keys.
/// Folders hold keys, not other folders.
extension PocketDeck {
    /// The keys at the top (`folder` nil), inside a folder key, or in a
    /// profile (Zenith fork: a profile is edited as a folder is).
    func keys(in folder: String?) -> [PocketDeckKey] {
        guard let folder else { return keys }
        if let profile = profiles.first(where: { $0.id == folder }) { return profile.keys }
        return self.folder(folder) ?? []
    }

    mutating func setKeys(_ next: [PocketDeckKey], in folder: String?) {
        guard let folder else { keys = next; return }
        if let index = profiles.firstIndex(where: { $0.id == folder }) { profiles[index].keys = next; return }
        guard let index = keys.firstIndex(where: { $0.id == folder }), case .folder = keys[index].action else { return }
        keys[index].action = .folder(next)
    }

    /// The folder key or profile holding `id`; nil at the top or when it isn't on the deck.
    func folder(holding id: String) -> String? {
        for key in keys {
            if case .folder(let inside) = key.action, inside.contains(where: { $0.id == id }) { return key.id }
        }
        return profiles.first { $0.keys.contains { $0.id == id } }?.id
    }

    /// Zenith fork: whether `id` is a profile's, not a folder key's.
    func isProfile(_ id: String?) -> Bool {
        guard let id else { return false }
        return profiles.contains { $0.id == id }
    }

    /// Zenith fork: a profile for the app, or the one it has. Nil past the limit.
    mutating func addProfile(bundleID: String, name: String) -> String? {
        if let existing = profiles.first(where: { $0.bundleID == bundleID }) { return existing.id }
        guard profiles.count < Self.maxProfiles else { return nil }
        let profile = PocketDeckProfile(bundleID: bundleID, name: name)
        profiles.append(profile)
        return profile.id
    }

    mutating func removeProfile(_ id: String) {
        profiles.removeAll { $0.id == id }
    }

    /// Adds `key` at `index` (the end when nil). A folder doesn't go into a
    /// folder, and nothing goes past the limits; false then.
    @discardableResult
    mutating func insert(_ key: PocketDeckKey, in folder: String?, at index: Int? = nil) -> Bool {
        if folder != nil, case .folder = key.action { return false }
        let added = PocketDeck(keys: [key]).allKeys.count
        guard allKeys.count + added <= Self.maxKeys else { return false }
        var list = keys(in: folder)
        if folder != nil, list.count >= Self.maxFolderKeys { return false }
        list.insert(key, at: min(max(0, index ?? list.count), list.count))
        setKeys(list, in: folder)
        return true
    }

    mutating func update(_ id: String, _ change: (inout PocketDeckKey) -> Void) {
        let folder = folder(holding: id)
        var list = keys(in: folder)
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        var key = list[index]
        change(&key)
        key.id = id
        list[index] = key
        setKeys(list, in: folder)
    }

    mutating func remove(_ id: String) {
        let folder = folder(holding: id)
        setKeys(keys(in: folder).filter { $0.id != id }, in: folder)
    }

    /// Moves `id` to where `target` is, in the same list (to the end when
    /// `target` is nil).
    mutating func move(_ id: String, before target: String?) {
        let folder = folder(holding: id)
        var list = keys(in: folder)
        guard let from = list.firstIndex(where: { $0.id == id }), id != target else { return }
        let key = list.remove(at: from)
        if let target, let to = list.firstIndex(where: { $0.id == target }) {
            list.insert(key, at: from <= to ? to + 1 : to)
        } else {
            list.append(key)
        }
        setKeys(list, in: folder)
    }

    /// A copy with fresh ids (the folder's keys too), right after the key.
    @discardableResult
    mutating func duplicate(_ id: String) -> String? {
        guard var copy = key(id) else { return nil }
        copy = Self.renewed(copy)
        let folder = folder(holding: id)
        let index = keys(in: folder).firstIndex(where: { $0.id == id }).map { $0 + 1 }
        return insert(copy, in: folder, at: index) ? copy.id : nil
    }

    private static func renewed(_ key: PocketDeckKey) -> PocketDeckKey {
        var key = key
        key.id = UUID().uuidString
        if case .folder(let inside) = key.action { key.action = .folder(inside.map(renewed)) }
        return key
    }

    /// The deck as it goes into a file: without the icons, which the Mac
    /// draws again from the apps.
    var withoutIcons: PocketDeck { PocketDeck(keys: keys, profiles: profiles) }
}

// MARK: The first deck

enum PocketDeckSeed {
    static func key(_ title: String, _ symbol: String, _ tint: String, _ action: PocketDeckAction) -> PocketDeckKey {
        PocketDeckKey(title: title, icon: .symbol(symbol), tint: tint, action: action)
    }

    /// What a new deck starts with: one page that works on any Mac.
    static var deck: PocketDeck {
        PocketDeck(keys: [
            key("", "playpause.fill", "emerald", .remote(.playPause)),
            key("Previous", "backward.fill", "emerald", .remote(.previous)),
            key("Next", "forward.fill", "emerald", .remote(.next)),
            key("Quieter", "speaker.wave.1.fill", "blue", .remote(.volumeDown)),
            key("Louder", "speaker.wave.3.fill", "blue", .remote(.volumeUp)),
            key("", "mic.fill", "red", .muteMic),
            key("Awake", "cup.and.saucer.fill", "amber", .keepAwake),
            key("Focus", "timer", "purple", .timer(minutes: 25)),
            key("", "sparkle", "pink", .claude),
            key("Spaces", "rectangle.3.group.fill", "cyan", .remote(.missionControl)),
            key("Shot", "camera.viewfinder", "slate", .remote(.shortcut(PocketRemoteKeyPress(.character("4"), [.command, .shift])))),
            key("Lock", "lock.fill", "slate", .remote(.lockScreen)),
        ])
    }
}

// MARK: Words

enum PocketDeckText {
    static func shortcut(_ press: PocketRemoteKeyPress) -> String { PocketDeckPresentation.shortcut(press) }

    /// What a key does, in a few words, for the editor.
    static func action(_ action: PocketDeckAction) -> String {
        switch action {
        case .remote(.shortcut(let press)): "Shortcut " + shortcut(press)
        case .remote(.openApp): "Opens an app"
        case .remote(.placeWindow): "Places the window"
        case .remote(let remote): remoteName(remote)
        case .openURL: "Opens a link"
        case .openFile: "Opens a file"
        case .typeText: "Types text"
        case .copyText: "Copies text"
        case .runShortcut(let name): name.isEmpty ? "Runs a Shortcut" : "Runs “\(name)”"
        case .keepAwake: "Keep Awake on or off"
        case .muteMic: "Mic muted or not"
        case .timer(let minutes): "Timer for \(minutes) min"
        case .setting: "A Zenith setting"
        case .workspace: "Opens a workspace"
        case .claude: "Claude Code on the phone"
        case .folder(let inside): inside.count == 1 ? "Folder, 1 key" : "Folder, \(inside.count) keys"
        case .soundboard(let sound): "Soundboard, " + (sound.file as NSString).deletingPathExtension
        case .stopSounds: "Soundboard, stops every sound"
        case .unsupported: "From a newer Zenith"
        case .multi(let steps): steps.count == 1 ? "1 step" : "\(steps.count) steps"
        case .pause(let milliseconds): "Waits \(PocketDeckText.seconds(milliseconds))"
        case .dial(let dial): "Dial, " + PocketDeckText.dial(dial)
        }
    }

    /// Zenith fork: what a step, a hold or two taps may do, by section, for
    /// the editor's menus (pickers that open a panel come apart).
    static let choices: [(String, [(String, PocketDeckAction)])] = {
        let press = { (key: PocketRemoteKey, modifiers: PocketModifiers) in
            PocketDeckAction.remote(.shortcut(PocketRemoteKeyPress(key, modifiers)))
        }
        return [
            ("Keyboard", [("Shortcut", press(.character("c"), [.command])), ("Type text", .typeText("")),
                          ("Copy text", .copyText(""))]),
            ("Open", [("Link", .openURL("https://"))]),
            ("Media & sound", [("Play or pause", .remote(.playPause)), ("Next track", .remote(.next)),
                               ("Previous track", .remote(.previous)), ("Volume up", .remote(.volumeUp)),
                               ("Volume down", .remote(.volumeDown)), ("Mute", .remote(.mute)), ("Mic", .muteMic)]),
            ("System", [("Lock screen", .remote(.lockScreen)), ("Keep Awake", .keepAwake),
                        ("Mission Control", .remote(.missionControl)), ("Show desktop", .remote(.showDesktop)),
                        ("Screenshot", press(.character("4"), [.command, .shift])),
                        ("Window left", .remote(.placeWindow(.leftHalf))), ("Window right", .remote(.placeWindow(.rightHalf))),
                        ("Full screen", .remote(.fullScreen))]),
            ("Flow", [("macOS Shortcut", .runShortcut(name: "")), ("Timer", .timer(minutes: 25))]),
        ]
    }()

    /// "0.3 s".
    static func seconds(_ milliseconds: Int) -> String {
        String(format: "%.1f s", locale: Locale(identifier: "en_US_POSIX"), Double(milliseconds) / 1000)
    }

    /// "Volume", for the dial picker.
    static func dialTitle(_ dial: PocketDeckDial) -> String {
        let words = Self.dial(dial)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func dial(_ dial: PocketDeckDial) -> String {
        switch dial {
        case .volume: "volume"
        case .brightness: "brightness"
        case .zoom: "zoom in the front app"
        case .arrows: "← and → in the front app"
        case .tabs: "the front app's tabs"
        case .history: "undo and redo"
        }
    }

    static let remoteActions: [(PocketRemoteAction, String)] = [
        (.playPause, "Play or pause"), (.next, "Next track"), (.previous, "Previous track"),
        (.volumeUp, "Volume up"), (.volumeDown, "Volume down"), (.mute, "Mute"),
        (.brightnessUp, "Brighter"), (.brightnessDown, "Dimmer"),
        (.missionControl, "Mission Control"), (.appExpose, "App windows"), (.showDesktop, "Show desktop"),
        (.launchpad, "Apps"), (.spotlight, "Spotlight"), (.appSwitcher, "App switcher"),
        (.spaceLeft, "Desktop on the left"), (.spaceRight, "Desktop on the right"), (.fullScreen, "Full screen"),
        (.space, "Space bar"), (.closeWindow, "Close window"), (.quitApp, "Quit app"),
        (.lockScreen, "Lock screen"), (.sleepDisplay, "Display to sleep"),
    ]

    static func remoteName(_ action: PocketRemoteAction) -> String {
        remoteActions.first { $0.0 == action }?.1 ?? "A Remote button"
    }

    static func placement(_ placement: PocketWindowPlacement) -> String {
        switch placement {
        case .leftHalf: "Left half"
        case .rightHalf: "Right half"
        case .topHalf: "Top half"
        case .bottomHalf: "Bottom half"
        case .leftThird: "Left third"
        case .centerThird: "Middle third"
        case .rightThird: "Right third"
        case .leftTwoThirds: "Left two thirds"
        case .rightTwoThirds: "Right two thirds"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        case .maximize: "Fill the screen"
        case .center: "Centre"
        case .restore: "As it was"
        case .previousDisplay: "Display before"
        case .nextDisplay: "Next display"
        }
    }
}

// MARK: Soundboard

enum PocketSoundboardRules {
    /// A plain name in Zenith's sound folder: no folders, nothing hidden.
    static func isFileName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 200 && !name.contains("/") && !name.hasPrefix(".") && name != ".."
    }

    /// `original` made a plain file name, numbered when `exists` says it's taken.
    static func fileName(for original: String, exists: (String) -> Bool) -> String {
        let cleaned = original.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let base = ((cleaned.isEmpty ? "Sound" : cleaned) as NSString).deletingPathExtension
        let ext = (cleaned as NSString).pathExtension.lowercased()
        let suffix = ext.isEmpty ? "" : "." + ext
        var name = String(base.prefix(120)) + suffix
        var number = 2
        while exists(name) {
            name = "\(base.prefix(120)) \(number)\(suffix)"
            number += 1
        }
        return name
    }

    /// The keys an imported folder starts with: Stop all, then one per sound.
    static func folderKeys(_ sounds: [(title: String, sound: PocketDeckSound)]) -> [PocketDeckKey] {
        let tints = ["pink", "amber", "emerald", "blue", "purple", "cyan", "red"]
        let stop = PocketDeckKey(title: "Stop all", icon: .symbol("stop.fill"), tint: "red", action: .stopSounds)
        return [stop] + sounds.enumerated().map { index, entry in
            PocketDeckKey(title: entry.title, icon: .symbol("waveform"), tint: tints[index % tints.count],
                          action: .soundboard(entry.sound))
        }
    }
}

enum PocketSoundboardText {
    static let missing = "That sound isn't in Zenith any more."
    static let unreadable = "Your Mac couldn't play that sound."
    static let noBlackHole = "Sounds play on the Mac only: install BlackHole 2ch to put them on the microphone."
    static let blackHoleNotLoaded = "Sounds play on the Mac only: BlackHole is installed, restart the Mac to switch it on."
    static let asking = "Allow the microphone on your Mac to put sounds into calls."
    static let noMicAccess = "Sounds play on the Mac only: Zenith may not use the microphone (Privacy & Security)."
    static let noMic = "Sounds play on the Mac only: there's no microphone to mix them with."
    static let routeFailed = "Sounds play on the Mac only: Zenith couldn't open BlackHole."
}

/// Settings → iPhone & Watch, Deck. English, like the rest of Pocket's page.
struct ZenithPocketDeckStrings {
    let section = "Deck"
    let footer = "The keys stay on this Mac. The phone gets a sealed copy and sends back only which key was pressed, so it can't ask for anything that isn't on your deck."
    let enable = "Deck on iPhone"
    let enableCaption = "Keys for this Mac on the phone, like a stream deck: shortcuts, apps, links, media and Zenith's toggles."
    let edit = "Edit Deck"
    let editCaption = "Lay out the keys, their icons and what each one does."
    let open = "Open Editor…"
    let reset = "Start Over"
    let resetCaption = "Puts the first page of keys back and drops the rest."
    let soundboard = "Soundboard on the microphone"
    let soundboardReady = "Opening a Soundboard folder on the phone makes BlackHole 2ch your Mac's input, your voice and the sounds mixed; leaving it puts your microphone back. In calls, keep the microphone on the system default."
    let soundboardMissing = "Install BlackHole 2ch (brew install blackhole-2ch) and the sounds go into calls too. Without it they play on the Mac only."
    let soundboardNotLoaded = "BlackHole 2ch is installed but macOS hasn't switched it on yet: restart the Mac (or run sudo killall coreaudiod). Until then sounds play on the Mac only."
}

extension ZenithStrings {
    static func pocketDeck(_ language: AppLanguage) -> ZenithPocketDeckStrings { ZenithPocketDeckStrings() }
}

enum PocketDeckSearch {
    static let aliases = ["soundboard", "sound board", "blackhole", "meme", "deck", "stream deck", "streamdeck", "macro", "tombol", "shortcut hp", "pad", "launcher",
                          "hotkey", "keys", "soundboard"]
}

/// A key picture's name: what it's kept under on the Mac and sent by.
enum PocketDeckPictureRules {
    /// Letters, digits and dashes, so a name is never a path.
    static func isName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64
            && name.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) }
    }

    /// The same picture is the same name: "p-" and its hash's first 16 digits.
    static func name(for data: Data) -> String {
        "p-" + SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
