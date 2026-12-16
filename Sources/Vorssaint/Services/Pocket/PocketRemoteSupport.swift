// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Carbon.HIToolbox
import CoreGraphics
import Foundation

// Zenith fork: Pocket Remote on the Mac, its decisions on plain values so the
// tests reach them without a phone, a socket or a posted event: the switches
// and what the Mac offers, what each button asks for, which key a remote key
// is, where a tap on the shared screen lands, how far the pointer may go,
// which app the phone may open, how a scroll's phases become the system's,
// and the English lines the phone shows when the Mac says no.
// PocketRemoteInput posts, PocketRemoteScreen streams, PocketRemotePart runs.

/// Remote's preferences. Kept here, not in `DefaultsKey`, like the rest of Pocket.
enum PocketRemoteDefaults {
    static let buttons = "zenithPocketRemoteButtons"             // Bool, default true
    static let trackpad = "zenithPocketRemoteTrackpad"           // Bool, default true
    static let screen = "zenithPocketRemoteScreen"               // Bool, default true
    /// Ask on the Mac before the phone sees the screen. Off by default: the
    /// phone is already paired and the island says while it watches, as
    /// iPhone Mirroring does.
    static let screenAsk = "zenithPocketRemoteScreenAsk"         // Bool, default false
    static let screenQuality = "zenithPocketRemoteScreenQuality" // String PocketScreenQuality, default balanced
    static let screenFPS = "zenithPocketRemoteScreenFPS"         // Int 30 or 60, default 60
    static let screenDisplay = "zenithPocketRemoteScreenDisplay" // Int CGDirectDisplayID, 0 = the main display
    static let showInNotch = "zenithPocketRemoteShowInNotch"     // Bool, default true
    static let idleMinutes = "zenithPocketRemoteIdleMinutes"     // Int, default 10, 0 = never
    /// The phone may unlock the lock screen with Face Unlock's password,
    /// over the local link, after Face ID on the phone. Off by default.
    static let unlock = "zenithPocketRemoteUnlock"               // Bool, default false

    /// The trackpad and the screen away from this Mac's network too, through
    /// the person's internet relay (`PocketRemoteFar`). Off by default.
    static let far = "zenithPocketRemoteFar"                     // Bool, default false

    static let all = [buttons, trackpad, screen, screenAsk, screenQuality, screenFPS, screenDisplay,
                      showInNotch, idleMinutes, unlock, far]

    /// ZenithSecretStore name: JSON `PocketFarConfig` (it holds the access code).
    static let farSecret = "pocket-far"
}

/// The switches as they stand.
struct PocketRemoteSettings: Equatable {
    var buttons = true
    var trackpad = true
    var screen = true
    var askFirst = false
    var quality = PocketScreenQuality.balanced
    var fps = 60
    /// 0 is the main display.
    var display: UInt32 = 0
    var showInNotch = true
    var idleMinutes = 10
    var unlock = false
    var far = false

    static func current(in defaults: UserDefaults = .standard) -> PocketRemoteSettings {
        typealias Key = PocketRemoteDefaults
        let quality = (defaults.string(forKey: Key.screenQuality)).flatMap(PocketScreenQuality.init(rawValue:)) ?? .balanced
        let display = defaults.object(forKey: Key.screenDisplay) as? Int ?? 0
        return PocketRemoteSettings(
            buttons: defaults.object(forKey: Key.buttons) as? Bool ?? true,
            trackpad: defaults.object(forKey: Key.trackpad) as? Bool ?? true,
            screen: defaults.object(forKey: Key.screen) as? Bool ?? true,
            askFirst: defaults.object(forKey: Key.screenAsk) as? Bool ?? false,
            quality: quality,
            fps: PocketRemoteRules.fps(defaults.object(forKey: Key.screenFPS) as? Int ?? 60),
            display: UInt32(clamping: max(0, display)),
            showInNotch: defaults.object(forKey: Key.showInNotch) as? Bool ?? true,
            idleMinutes: PocketRemoteRules.idleMinutes(defaults.object(forKey: Key.idleMinutes) as? Int ?? 10),
            unlock: defaults.object(forKey: Key.unlock) as? Bool ?? false,
            far: defaults.object(forKey: Key.far) as? Bool ?? false)
    }

    /// Trackpad or screen: the modes that need the local link.
    var wantsLocal: Bool { trackpad || screen }
}

// MARK: - Rules

enum PocketRemoteRules {
    static let fpsChoices = [30, 60]
    static let idleChoices = [0, 5, 10, 30]
    /// Text typed at once from the phone's keyboard, in characters.
    static let maximumText = 2_000

    /// What the phone may do; nil when every mode is off, which hides the
    /// Remote tab's modes. The service name only while the local link runs.
    /// `canUnlock`: Face Unlock holds a password to type.
    static func offer(_ settings: PocketRemoteSettings, serviceName: String, wake: PocketWakeTarget? = nil,
                      canUnlock: Bool = false, far: PocketFarConfig? = nil) -> PocketRemoteOffer? {
        guard settings.buttons || settings.wantsLocal || settings.unlock else { return nil }
        return PocketRemoteOffer(buttons: settings.buttons, trackpad: settings.trackpad, screen: settings.screen,
                                 service: settings.wantsLocal ? serviceName : nil,
                                 wake: settings.buttons ? wake : nil,
                                 unlock: settings.unlock && canUnlock,
                                 far: settings.far && settings.wantsLocal ? far : nil)
    }

    /// The screen over the internet relay: readable text in a picture that
    /// a phone's data plan carries. The bit rate follows the connection
    /// (`PocketFarPacer`).
    static let farPixels = 1600
    static let farFPS = 15
    /// After the screen goes still, the last picture is sent this often and
    /// this many times again, so text left blurry by a low bit rate clears up.
    static let farRefineEvery: TimeInterval = 0.35
    static let farRefines = 5
    /// How long the Mac waits on the relay for a phone that asked, or left.
    static let farPatience: TimeInterval = 90

    /// Unlock asks at most this often (seconds): typing a password twice
    /// over itself would only fail.
    static let unlockEvery: TimeInterval = 4

    /// The card and addresses to wake this Mac by: the first interface (en0
    /// first) with a private IPv4 address and a hardware address.
    static func wakeTarget(_ interfaces: [(name: String, hardware: String?, ipv4: [String])]) -> PocketWakeTarget? {
        let usable = interfaces.filter { $0.name.hasPrefix("en") && $0.hardware != nil && $0.ipv4.contains(where: isPrivate) }
        guard let best = usable.first(where: { $0.name == "en0" }) ?? usable.sorted(by: { $0.name < $1.name }).first,
              let hardware = best.hardware else { return nil }
        let target = PocketWakeTarget(hardware: hardware, addresses: best.ipv4.filter(isPrivate))
        return target.magicPacket == nil ? nil : target
    }

    /// 10/8, 172.16/12, 192.168/16: an address on a home or office network.
    static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        return parts[0] == 10 || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 192 && parts[1] == 168)
    }

    /// 30 or 60, whatever was asked.
    static func fps(_ value: Int) -> Int { value <= 30 ? 30 : 60 }

    /// One of the choices; anything else is the nearest one above it, or the longest.
    static func idleMinutes(_ value: Int) -> Int {
        guard value > 0 else { return 0 }
        return idleChoices.first { $0 >= value } ?? idleChoices.last ?? 10
    }

    /// How long a stream waits for input or a ping before it stops; nil never.
    static func idleTimeout(minutes: Int) -> TimeInterval? {
        minutes > 0 ? TimeInterval(minutes) * 60 : nil
    }

    private static func rank(_ quality: PocketScreenQuality) -> Int {
        PocketScreenQuality.allCases.firstIndex(of: quality) ?? 0
    }

    /// What a stream asked by the phone becomes on this Mac: the Mac's
    /// quality and frame rate are the ceiling, the phone may ask for less.
    /// The display the phone named if it is still there, else the one chosen
    /// in Settings, else the main one. Nil when there is no display at all.
    static func stream(for request: PocketScreenRequest, settings: PocketRemoteSettings,
                       displays: [PocketDisplay]) -> (display: PocketDisplay, quality: PocketScreenQuality, fps: Int)? {
        let chosen = request.display.flatMap { id in displays.first { $0.id == id } }
            ?? (settings.display != 0 ? displays.first { $0.id == settings.display } : nil)
            ?? displays.first { $0.main }
            ?? displays.first
        guard let display = chosen else { return nil }
        let quality = rank(request.quality) < rank(settings.quality) ? request.quality : settings.quality
        return (display, quality, min(fps(request.fps), settings.fps))
    }

    /// Input arrives while the trackpad is on, or the screen is being shared
    /// (a tap on the shared screen is a point and a click).
    static func acceptsInput(_ settings: PocketRemoteSettings, streaming: Bool) -> Bool {
        settings.trackpad || (settings.screen && streaming)
    }

    /// While the Mac is locked the phone can still play, pause, change the
    /// volume and the brightness, lock and sleep the display; nothing that
    /// types, clicks or opens, so nothing reaches the password field.
    static func allowedWhileLocked(_ action: PocketRemoteAction) -> Bool {
        switch action {
        case .playPause, .next, .previous, .volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown,
             .lockScreen, .sleepDisplay:
            return true
        default:
            return false
        }
    }

    /// Volume, media, desktops and slides: their own, roomier limit
    /// (`PocketRemoteAction.isLight`).
    static func isLight(_ action: PocketRemoteAction) -> Bool { action.isLight }

    /// Light presses a minute, from every device together.
    static let lightPerMinute = pocketLightPressesPerMinute

    /// A key frame at least this often, in seconds.
    static let keyFrameSeconds = 2
    /// Video frames waiting for the socket before the next one is dropped.
    static let videoBacklog = 2
    /// Sends waiting before a piece of sound is dropped: sound lags rather
    /// than stutters, a little.
    static let audioBacklog = 24

    /// Clipboard text as it travels: nil for none, else cut to
    /// `pocketClipboardLimit` UTF-8 bytes on a character boundary.
    static func clipboardText(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        guard text.utf8.count > pocketClipboardLimit else { return text }
        var out = ""
        var bytes = 0
        for character in text {
            let size = String(character).utf8.count
            guard bytes + size <= pocketClipboardLimit else { break }
            out.append(character)
            bytes += size
        }
        return out
    }

    /// The pointer moved far enough (in 0…1 of what's shared) to say so.
    static func pointerMoved(from old: (x: Double, y: Double)?, to new: (x: Double, y: Double)) -> Bool {
        guard let old else { return true }
        return abs(old.x - new.x) > 0.001 || abs(old.y - new.y) > 0.001
    }
}

/// Which windows the phone may pick to stream alone.
enum PocketRemoteWindowRules {
    static let limit = 40
    static let titleLength = 80

    /// A normal window (layer 0) of another app, big enough to read.
    static func keeps(layer: Int, width: Double, height: Double, isZenith: Bool) -> Bool {
        layer == 0 && width >= 160 && height >= 120 && !isZenith
    }

    static func title(_ text: String?) -> String {
        String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(titleLength))
    }
}

/// The Mac's sound for the phone: 16-bit PCM, interleaved.
enum PocketRemoteSound {
    static let sampleRate = 48_000
    static let channels = 2

    /// `frames` frames of `channels` from `sample(frame, channel)` (−1…1),
    /// as little-endian 16-bit, interleaved.
    static func pcm16(frames: Int, channels: Int, sample: (Int, Int) -> Float) -> Data {
        guard frames > 0, channels > 0 else { return Data() }
        var out = [Int16](repeating: 0, count: frames * channels)
        for frame in 0..<frames {
            for channel in 0..<channels {
                let value = sample(frame, channel)
                let clamped = value.isFinite ? max(-1, min(1, value)) : 0
                out[frame * channels + channel] = Int16((clamped * 32767).rounded()).littleEndian
            }
        }
        return out.withUnsafeBytes { Data($0) }
    }
}

/// The English lines the phone shows when the Mac refuses.
enum PocketRemoteText {
    static let buttonsOff = "Buttons are off in Zenith on your Mac."
    static let trackpadOff = "The trackpad is off in Zenith on your Mac."
    static let screenOff = "Screen sharing is off in Zenith on your Mac."
    static let locked = "Your Mac is locked."
    static let needsAccessibility = "Allow Zenith in Accessibility on your Mac first (System Settings, Privacy & Security)."
    static let needsScreenRecording = "Allow Zenith in Screen Recording on your Mac first (System Settings, Privacy & Security)."
    static let farOff = "Away from Wi-Fi is off in Zenith on your Mac."
    static let declined = "Declined on the Mac."
    static let noDisplay = "Your Mac has no display to share."
    static let notSharing = "Nothing is being shared."
    static let screenFailed = "Your Mac couldn't share its screen."
    static let stoppedOnMac = "Stopped on the Mac."
    static let screenTurnedOff = "Screen sharing was turned off on your Mac."
    static let macLocked = "Your Mac locked."
    static let macAsleep = "Your Mac went to sleep."
    static let noApp = "That app isn't on your Mac."
    static let zenithStays = "Zenith stays open."
    static let noKey = "That key isn't on your Mac's keyboard."
    static let longText = "That's too much text to type at once."
    static let cannotSleepDisplay = "Your Mac couldn't turn its display off."
    static let cannotOpen = "Your Mac couldn't open that."
    static let windowGone = "That window isn't open any more."
    static let noWindowToPlace = "No window in front to move."
    static let windowStays = "That window can't be moved."
    static let noClipboardText = "Your Mac's clipboard has no text."
    static let clipboardConcealed = "Your Mac's clipboard holds a password, so it stays there."
    static let unlockOff = "Unlocking from the phone is off in Zenith on your Mac (iPhone & Watch, Remote)."
    static let unlockNoPassword = "Zenith has no Face Unlock password to type. Save one in Zenith's Face Unlock settings."
    static let unlockSessionClosed = "Zenith's Face Unlock is locked until you unlock the Mac by hand once and confirm with Touch ID."
    static let unlockStale = "That unlock came too late or twice, so your Mac ignored it. Try again."
    static let alreadyUnlocked = "Your Mac is already unlocked."
    static let unlocking = "Unlocking your Mac."
    static let unlockFailed = "Your Mac couldn't type the password. Check Accessibility for Zenith on the Mac."

    static func idle(minutes: Int) -> String {
        "Stopped after \(minutes) \(minutes == 1 ? "minute" : "minutes") without input."
    }
}

// MARK: - Buttons

/// The aux keys a keyboard's top row sends (NX_KEYTYPE_*), which macOS shows
/// its own level for.
enum PocketRemoteSystemKey: Int32, Equatable {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
}

/// What a button asks for, once checked.
enum PocketRemotePlan: Equatable {
    /// Play, pause and skip: the island's player first, the media key otherwise.
    case media(RadialMenuMediaKey)
    case systemKey(PocketRemoteSystemKey)
    /// A key with modifiers, posted as the keyboard would.
    case keys(PocketRemoteKeyPress)
    /// One of macOS's own shortcuts (`SymbolicHotKeys` id) as set on this
    /// Mac, or `fallback` when it is off or unknown.
    case systemShortcut(id: Int32, fallback: PocketRemoteKeyPress)
    /// A system app that does the job when opened (Mission Control, Apps),
    /// the first of these paths that exists; `arguments` passed to it.
    case systemApp(paths: [String], arguments: [String])
    /// ⌘Q to the app in front, unless it is Zenith.
    case quitFrontApp
    case lockScreen
    case sleepDisplay
    case openApp(bundleID: String)
    /// The front window, through Zenith's window layout.
    case placeWindow(PocketWindowPlacement)
    case refuse(String)

    /// Whether it posts events or moves windows, which macOS allows only
    /// with Accessibility.
    var needsAccessibility: Bool {
        switch self {
        case .systemKey, .keys, .systemShortcut, .quitFrontApp, .placeWindow: return true
        case .media, .systemApp, .lockScreen, .sleepDisplay, .openApp, .refuse: return false
        }
    }
}

enum PocketRemoteActions {
    static let missionControlApp = "/System/Applications/Mission Control.app"
    /// macOS 26 replaced Launchpad with Apps.
    static let launchpadApps = ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
    /// SymbolicHotKeys ids: Show Desktop (F11) and Spotlight (⌘Space).
    static let showDesktopHotKey: Int32 = 36
    static let spotlightHotKey: Int32 = 64
    /// Move left / right a space, and Application windows (as the Mouse
    /// Buttons feature reads them: `SpaceWindowBridge`).
    static let spaceLeftHotKey: Int32 = 79
    static let spaceRightHotKey: Int32 = 81
    static let appExposeHotKey: Int32 = 33

    static func plan(_ action: PocketRemoteAction) -> PocketRemotePlan {
        switch action {
        case .playPause: return .media(.playPause)
        case .next: return .media(.nextTrack)
        case .previous: return .media(.previousTrack)
        case .volumeUp: return .systemKey(.soundUp)
        case .volumeDown: return .systemKey(.soundDown)
        case .mute: return .systemKey(.mute)
        case .brightnessUp: return .systemKey(.brightnessUp)
        case .brightnessDown: return .systemKey(.brightnessDown)
        case .missionControl: return .systemApp(paths: [missionControlApp], arguments: [])
        case .appSwitcher: return .keys(PocketRemoteKeyPress(.tab, .command))
        case .showDesktop: return .systemShortcut(id: showDesktopHotKey, fallback: PocketRemoteKeyPress(.function(11)))
        case .launchpad: return .systemApp(paths: launchpadApps, arguments: [])
        case .spaceLeft: return .systemShortcut(id: spaceLeftHotKey, fallback: PocketRemoteKeyPress(.left, .control))
        case .spaceRight: return .systemShortcut(id: spaceRightHotKey, fallback: PocketRemoteKeyPress(.right, .control))
        case .appExpose: return .systemShortcut(id: appExposeHotKey, fallback: PocketRemoteKeyPress(.down, .control))
        case .spotlight: return .systemShortcut(id: spotlightHotKey, fallback: PocketRemoteKeyPress(.space, .command))
        case .fullScreen: return .keys(PocketRemoteKeyPress(.character("f"), [.control, .command]))
        case .space: return .keys(PocketRemoteKeyPress(.space))
        case .closeWindow: return .keys(PocketRemoteKeyPress(.character("w"), .command))
        case .quitApp: return .quitFrontApp
        case .lockScreen: return .lockScreen
        case .sleepDisplay: return .sleepDisplay
        case .openApp(let bundleID):
            return PocketRemoteApps.isWellFormed(bundleID) ? .openApp(bundleID: bundleID) : .refuse(PocketRemoteText.noApp)
        case .shortcut(let press):
            return PocketRemoteKeys.isPressable(press.key) ? .keys(press) : .refuse(PocketRemoteText.noKey)
        case .placeWindow(let placement):
            return .placeWindow(placement)
        }
    }
}

/// Which app the phone may open: a bundle id that names an app installed on
/// this Mac, nothing else.
enum PocketRemoteApps {
    /// Reverse-DNS letters, digits, dots and hyphens, with at least one dot
    /// and no empty part.
    static func isWellFormed(_ bundleID: String) -> Bool {
        guard (3...255).contains(bundleID.utf8.count) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard bundleID.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        let parts = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty }
    }

    /// The app's bundle, when `lookup` (NSWorkspace's, in the app) finds an
    /// application for the id; nil for anything else.
    static func resolve(_ bundleID: String, lookup: (String) -> URL?) -> URL? {
        guard isWellFormed(bundleID), let url = lookup(bundleID), url.pathExtension == "app" else { return nil }
        return url
    }
}

// MARK: - Keys

enum PocketRemoteKeys {
    /// The virtual key code of a key that isn't a character; nil for a
    /// character (the layout decides) or a function key past F20.
    static func keyCode(_ key: PocketRemoteKey) -> CGKeyCode? {
        let code: Int
        switch key {
        case .return: code = kVK_Return
        case .tab: code = kVK_Tab
        case .space: code = kVK_Space
        case .delete: code = kVK_Delete
        case .forwardDelete: code = kVK_ForwardDelete
        case .escape: code = kVK_Escape
        case .up: code = kVK_UpArrow
        case .down: code = kVK_DownArrow
        case .left: code = kVK_LeftArrow
        case .right: code = kVK_RightArrow
        case .home: code = kVK_Home
        case .end: code = kVK_End
        case .pageUp: code = kVK_PageUp
        case .pageDown: code = kVK_PageDown
        case .function(let n):
            guard (1...functionKeys.count).contains(n) else { return nil }
            code = functionKeys[n - 1]
        case .character:
            return nil
        }
        return CGKeyCode(code)
    }

    static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                               kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    /// One printable character (one grapheme, no control characters), or nil.
    static func character(_ value: String) -> String? {
        guard value.count == 1, let scalar = value.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar), !CharacterSet.whitespacesAndNewlines.contains(scalar)
        else { return nil }
        return value
    }

    /// Whether the key could be pressed at all (a character still needs a
    /// key on the current layout).
    static func isPressable(_ key: PocketRemoteKey) -> Bool {
        if case .character(let value) = key { return character(value) != nil }
        return keyCode(key) != nil
    }

    /// The flags a real press carries: the modifiers, and as GlobalShortcut
    /// has it the function flag for the F keys, the navigation block and the
    /// arrows, the numeric pad flag for the arrows. Without them a system
    /// shortcut on such a key never fires.
    static func flags(_ modifiers: PocketModifiers, key: PocketRemoteKey) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        switch key {
        case .up, .down, .left, .right:
            flags.insert(.maskSecondaryFn)
            flags.insert(.maskNumericPad)
        case .function, .home, .end, .pageUp, .pageDown, .forwardDelete:
            flags.insert(.maskSecondaryFn)
        default:
            break
        }
        return flags
    }

    /// The modifier keys to hold, in the order they go down (and come up
    /// reversed), so the app switcher sees ⌘ let go.
    static func modifierKeyCodes(_ modifiers: PocketModifiers) -> [CGKeyCode] {
        var codes: [Int] = []
        if modifiers.contains(.control) { codes.append(kVK_Control) }
        if modifiers.contains(.option) { codes.append(kVK_Option) }
        if modifiers.contains(.shift) { codes.append(kVK_Shift) }
        if modifiers.contains(.command) { codes.append(kVK_Command) }
        return codes.map { CGKeyCode($0) }
    }
}

/// Text from the phone's keyboard, in pieces the Mac can post: a run of
/// characters (at most 20 UTF-16 units, the most one event carries), or a
/// Return or Tab key for a line break or a tab.
enum PocketRemoteTyping {
    enum Piece: Equatable {
        case text(String)
        case key(PocketRemoteKey)
    }

    static let unitsPerEvent = 20

    static func pieces(_ text: String) -> [Piece] {
        var pieces: [Piece] = []
        var run = ""
        func flush() {
            if !run.isEmpty { pieces.append(.text(run)); run = "" }
        }
        for character in text {
            if character == "\n" || character == "\r\n" || character == "\r" {
                flush(); pieces.append(.key(.return)); continue
            }
            if character == "\t" { flush(); pieces.append(.key(.tab)); continue }
            if character.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { continue }
            if run.utf16.count + String(character).utf16.count > unitsPerEvent { flush() }
            run.append(character)
        }
        flush()
        return pieces
    }
}

// MARK: - The focused text field

/// What counts as a text field taking the focus, so the phone raises its
/// keyboard (`PocketRemoteFocus` asks Accessibility; this decides).
enum PocketRemoteFocusRules {
    /// Roles that take typing wherever they appear: fields, search fields,
    /// text views and editors, Terminal's text area, combo boxes.
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]

    /// A role above, or anything whose value can be set and that has an
    /// insertion point (an editable web page, a custom editor). A disabled
    /// field takes no typing.
    static func isText(role: String?, valueSettable: Bool, hasSelection: Bool, enabled: Bool) -> Bool {
        guard enabled else { return false }
        if let role, textRoles.contains(role) { return true }
        return valueSettable && hasSelection
    }

    static func isSecure(role: String?, subrole: String?) -> Bool {
        subrole == "AXSecureTextField" || role == "AXSecureTextField"
    }

    /// A Chromium or Electron app (Chrome, Edge, Brave, VS Code, Slack…),
    /// which tells Accessibility nothing until asked with
    /// AXManualAccessibility. Read from the names in Contents/Frameworks.
    static func isChromium(frameworks: [String]) -> Bool {
        frameworks.contains { name in
            guard name.hasSuffix(".framework") else { return false }
            return name.hasPrefix("Electron Framework") || name.hasPrefix("Chromium Embedded Framework")
                || (name.hasSuffix(" Framework.framework")
                    && ["Chrome", "Chromium", "Edge", "Brave", "Vivaldi", "Opera"].contains(where: name.contains))
        }
    }

    /// A caret is a thin, short box; anything else is a guess not worth
    /// moving the picture for.
    static func isCaret(width: Double, height: Double) -> Bool {
        width.isFinite && height.isFinite && width >= 0 && width < 200 && height > 0 && height < 200
    }

    /// Without a caret, a one-line field's own frame will do.
    static func fieldStandsInForCaret(height: Double) -> Bool {
        height > 0 && height <= 80
    }

    /// How long after the phone's last input the Mac keeps looking, once a
    /// second, for a field focused some other way (a click that opened a
    /// sheet, a page that focused its search box).
    static let watchAfterInput: TimeInterval = 30
}

// MARK: - Pointer

enum PocketRemoteGeometry {
    /// A point of the shared display, `x` and `y` 0…1 from its top left, in
    /// the global coordinates events use (top left of the main display,
    /// y down). Nil for a point that isn't a number.
    static func point(x: Double, y: Double, in frame: CGRect) -> CGPoint? {
        guard x.isFinite, y.isFinite, frame.width > 0, frame.height > 0 else { return nil }
        let nx = min(max(x, 0), 1), ny = min(max(y, 0), 1)
        // The last pixel, not one past it.
        let px = min(frame.minX + nx * frame.width, frame.maxX - 1)
        let py = min(frame.minY + ny * frame.height, frame.maxY - 1)
        return CGPoint(x: px, y: py)
    }

    /// Keeps the pointer on a display: a point outside every one goes to the
    /// nearest edge of the nearest one. With no displays, as it is.
    static func clamp(_ point: CGPoint, to displays: [CGRect]) -> CGPoint {
        let usable = displays.filter { $0.width > 0 && $0.height > 0 }
        guard !usable.isEmpty else { return point }
        if usable.contains(where: { $0.contains(point) }) { return point }
        var best = point
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for frame in usable {
            let candidate = CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1),
                                    y: min(max(point.y, frame.minY), frame.maxY - 1))
            let distance = hypot(candidate.x - point.x, candidate.y - point.y)
            if distance < bestDistance { bestDistance = distance; best = candidate }
        }
        return best
    }

    /// The most a single move may carry, in points either way.
    static let maximumStep: Double = 4_000

    /// Where a move by `dx`, `dy` takes the pointer, kept on the displays;
    /// nil for a move that isn't a number.
    static func moved(from point: CGPoint, dx: Double, dy: Double, displays: [CGRect]) -> CGPoint? {
        guard dx.isFinite, dy.isFinite else { return nil }
        let sx = min(max(dx, -maximumStep), maximumStep), sy = min(max(dy, -maximumStep), maximumStep)
        return clamp(CGPoint(x: point.x + sx, y: point.y + sy), to: displays)
    }

    /// A click of 1 to 3 (a triple click selects a paragraph); nil otherwise.
    static func clickCount(_ count: Int) -> Int? {
        (1...3).contains(count) ? count : nil
    }
}

/// A scroll from the phone as the system's scroll events: pixel deltas that
/// keep their fractions for the next event, the finger's phases, and the
/// glide's (momentum) phases, so apps rubber-band and coast as with a trackpad.
struct PocketRemoteScroll {
    struct Event: Equatable {
        var dy: Int32
        var dx: Int32
        /// kCGScrollPhase*: 1 began, 2 changed, 4 ended; 0 none.
        var phase: Int64
        /// kCGMomentumScrollPhase*: 1 begin, 2 continue, 3 end; 0 none.
        var momentum: Int64
    }

    private var restX: Double = 0
    private var restY: Double = 0
    private var gliding = false
    private var touching = false

    static let maximumStep: Double = 10_000

    /// The events for one scroll from the phone. Positive dy moves the
    /// content down, as a finger does; that is the system's sign too.
    mutating func events(dx: Double, dy: Double, phase: PocketScrollPhase) -> [Event] {
        guard dx.isFinite, dy.isFinite else { return [] }
        var out: [Event] = []
        let (ix, iy) = take(dx: dx, dy: dy)
        switch phase {
        case .began:
            // A finger landing during a glide ends the glide first.
            if gliding { out.append(Event(dy: 0, dx: 0, phase: 0, momentum: 3)); gliding = false }
            touching = true
            out.append(Event(dy: iy, dx: ix, phase: 1, momentum: 0))
        case .changed:
            if !touching { touching = true; out.append(Event(dy: 0, dx: 0, phase: 1, momentum: 0)) }
            out.append(Event(dy: iy, dx: ix, phase: 2, momentum: 0))
        case .ended:
            touching = false
            out.append(Event(dy: iy, dx: ix, phase: 4, momentum: 0))
        case .momentum:
            touching = false
            out.append(Event(dy: iy, dx: ix, phase: 0, momentum: gliding ? 2 : 1))
            gliding = true
        case .momentumEnded:
            out.append(Event(dy: iy, dx: ix, phase: 0, momentum: 3))
            gliding = false
            restX = 0; restY = 0
        }
        return out
    }

    private mutating func take(dx: Double, dy: Double) -> (Int32, Int32) {
        restX += min(max(dx, -Self.maximumStep), Self.maximumStep)
        restY += min(max(dy, -Self.maximumStep), Self.maximumStep)
        let ix = restX.rounded(.towardZero), iy = restY.rounded(.towardZero)
        restX -= ix; restY -= iy
        return (Int32(ix), Int32(iy))
    }
}

// MARK: - The island

/// Words the island shows while the phone sees the screen (English in every
/// language, as Zenith's own pages).
enum PocketRemoteIslandText {
    static let title = "Pocket Remote"
    static let label = "Viewing"
    static let isOn = "Your iPhone is viewing this screen"
    static let symbol = "iphone"
    /// The purple macOS gives screen sharing, on the island's black.
    static let tintHex: UInt32 = 0xBF5AF2
}
