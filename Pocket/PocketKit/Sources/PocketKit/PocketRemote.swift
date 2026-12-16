// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Pocket Remote: the phone as the Mac's remote, in three modes the person
// turns on in Zenith. Buttons travel either way (the local link when the
// phone is on the Mac's network, the relay otherwise); the trackpad, the
// keyboard and the screen over the local link (PocketLocal*.swift), or, away
// from the Mac's network, over the person's internet relay when Zenith has
// one (PocketFar.swift): the state's own relay is far too slow to move a pointer.

// MARK: What the Mac offers

/// What the Mac lets the phone do, in `PocketMacState.remote`. nil (an older
/// Zenith, or Remote off) hides the Remote tab's modes.
public struct PocketRemoteOffer: Codable, Hashable, Sendable {
    public var buttons: Bool
    public var trackpad: Bool
    public var screen: Bool
    /// The Bonjour instance name the Mac advertises while trackpad or screen
    /// is on: derived from the pairing (`PocketPairing.localServiceName`), so
    /// it says nothing about the Mac and the phone finds its own Mac only.
    public var service: String?
    /// How to wake this Mac from sleep over the local network, while
    /// buttons are on; nil from an older Zenith.
    public var wake: PocketWakeTarget?
    /// The Mac types Face Unlock's stored password into its lock screen when
    /// the phone asks (the phone asks for Face ID first), over the local link
    /// or the relay; nil from an older Zenith.
    public var unlock: Bool?
    /// The internet relay the trackpad and the screen may use away from the
    /// Mac's network; nil while that's off in Zenith, or from an older one.
    public var far: PocketFarConfig?

    public init(buttons: Bool, trackpad: Bool, screen: Bool, service: String? = nil, wake: PocketWakeTarget? = nil,
                unlock: Bool? = nil, far: PocketFarConfig? = nil) {
        self.buttons = buttons; self.trackpad = trackpad; self.screen = screen; self.service = service; self.wake = wake
        self.unlock = unlock; self.far = far
    }

    /// Trackpad or screen: the modes that need the local link.
    public var wantsLocal: Bool { trackpad || screen }
}

// MARK: Waking

/// The Mac's network card and its local addresses, for a Wake-on-LAN magic
/// packet sent straight to it (iOS lets an app without a special
/// entitlement send to an address, not to the whole network).
public struct PocketWakeTarget: Codable, Hashable, Sendable {
    /// "aa:bb:cc:dd:ee:ff".
    public var hardware: String
    /// IPv4 addresses on the local network.
    public var addresses: [String]

    public init(hardware: String, addresses: [String]) {
        self.hardware = hardware; self.addresses = addresses
    }

    /// Six 0xFF bytes, then the card's six bytes sixteen times; nil for a
    /// card address that isn't six hex bytes.
    public var magicPacket: Data? {
        let parts = hardware.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        for part in parts {
            guard part.count == 2, let byte = UInt8(part, radix: 16) else { return nil }
            bytes.append(byte)
        }
        guard bytes.contains(where: { $0 != 0 }) else { return nil }
        return Data(repeating: 0xFF, count: 6) + Data((0..<16).flatMap { _ in bytes })
    }
}

/// Where a window goes, as Zenith's window layout places it.
public enum PocketWindowPlacement: String, Codable, Hashable, Sendable, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize, center, restore
    case previousDisplay, nextDisplay
}

// MARK: Buttons

/// One button of the Buttons grid. A closed list: no shell, no files, no
/// unlock. `openApp` names an app by bundle id, which the Mac checks.
public enum PocketRemoteAction: Codable, Hashable, Sendable {
    case playPause, next, previous
    case volumeUp, volumeDown, mute
    case brightnessUp, brightnessDown
    case missionControl, appSwitcher, showDesktop, launchpad, spotlight
    /// One desktop (Space) to the left or right, and the front app's windows:
    /// what four fingers swiping on the trackpad do.
    case spaceLeft, spaceRight, appExpose
    /// ⌃⌘F, the front window in or out of full screen.
    case fullScreen
    /// Space, which pauses most players in a browser.
    case space
    case closeWindow, quitApp
    case lockScreen, sleepDisplay
    case openApp(bundleID: String)
    /// A key with modifiers, such as ⌘⇧4.
    case shortcut(PocketRemoteKeyPress)
    /// The front window, placed by Zenith's window layout.
    case placeWindow(PocketWindowPlacement)
}

extension PocketRemoteAction {
    /// Presses a remote makes many of in a row (a crown turned for the
    /// volume, slides clicked through) and that change nothing lasting: the
    /// Mac gives them their own, roomier limit over the relay
    /// (`pocketLightPressesPerMinute`) instead of the ten a minute every
    /// other command shares.
    public var isLight: Bool {
        switch self {
        case .playPause, .next, .previous, .volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown,
             .spaceLeft, .spaceRight, .missionControl, .appExpose:
            return true
        case .shortcut(let press):
            guard press.modifiers.isEmpty else { return false }
            switch press.key {
            case .left, .right, .up, .down, .space, .pageUp, .pageDown: return true
            default: return false
            }
        default:
            return false
        }
    }
}

/// Light presses the Mac takes over the relay in a minute, every device together.
public let pocketLightPressesPerMinute = 180

// MARK: Input (local link only)

public enum PocketMouseButton: String, Codable, Hashable, Sendable {
    case left, right
}

public enum PocketScrollPhase: String, Codable, Hashable, Sendable {
    /// Fingers on the glass.
    case began, changed, ended
    /// The glide after the fingers left.
    case momentum, momentumEnded
}

/// The keys the keyboard row and shortcuts may press. Letters and digits
/// come as `.character`, so the Mac types them in its own layout.
public enum PocketRemoteKey: Codable, Hashable, Sendable {
    case `return`, tab, space, delete, forwardDelete, escape
    case up, down, left, right
    case home, end, pageUp, pageDown
    case function(Int)
    /// One printable character, pressed as the key that types it.
    case character(String)
}

public struct PocketModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let command = PocketModifiers(rawValue: 1 << 0)
    public static let option = PocketModifiers(rawValue: 1 << 1)
    public static let control = PocketModifiers(rawValue: 1 << 2)
    public static let shift = PocketModifiers(rawValue: 1 << 3)
}

public struct PocketRemoteKeyPress: Codable, Hashable, Sendable {
    public var key: PocketRemoteKey
    public var modifiers: PocketModifiers
    public init(_ key: PocketRemoteKey, _ modifiers: PocketModifiers = []) {
        self.key = key; self.modifiers = modifiers
    }
}

/// What the trackpad, the keyboard and the screen send, many times a second.
public enum PocketRemoteInput: Codable, Hashable, Sendable {
    /// Moves the pointer by points on the Mac (the phone applies speed).
    case move(dx: Double, dy: Double)
    /// Puts the pointer at a point of the shared display, 0…1 from its top left.
    case point(x: Double, y: Double)
    case button(PocketMouseButton, down: Bool)
    /// A whole click, `count` 2 for a double click.
    case click(PocketMouseButton, count: Int)
    /// Scrolls by points; positive dy moves the content down, as a finger does.
    case scroll(dx: Double, dy: Double, phase: PocketScrollPhase)
    case key(PocketRemoteKeyPress)
    /// Text typed on the phone's keyboard, inserted as typed.
    case text(String)
    /// Two fingers pinching: 1 + magnification, for apps that zoom.
    case magnify(Double)
    /// A key held down or let go, as a game reads it (the gamepad).
    case hold(PocketRemoteKey, down: Bool)
    /// ⌘ ⌥ ⌃ ⇧ held down or let go on their own (Shift to run).
    case holdModifier(PocketModifiers, down: Bool)
}

// MARK: Screen

public enum PocketScreenQuality: String, Codable, Hashable, Sendable, CaseIterable {
    case saver, balanced, sharp

    /// Longest side of the stream, in pixels.
    public var maxPixels: Int {
        switch self {
        case .saver: return 1280
        case .balanced: return 1920
        case .sharp: return 2880
        }
    }

    /// Average bit rate at 30 fps; 60 fps asks for half again as much.
    public func bitRate(fps: Int) -> Int {
        let base: Int
        switch self {
        case .saver: base = 2_500_000
        case .balanced: base = 6_000_000
        case .sharp: base = 12_000_000
        }
        return fps > 30 ? base * 3 / 2 : base
    }
}

/// The size of a stream for a display of `width`×`height` points scaled by
/// `scale`: never larger than the display's pixels nor the quality's longest
/// side, even numbers for the encoder.
public func pocketStreamSize(width: Double, height: Double, scale: Double, quality: PocketScreenQuality) -> (width: Int, height: Int) {
    pocketStreamSize(width: width, height: height, scale: scale, maxPixels: quality.maxPixels)
}

public func pocketStreamSize(width: Double, height: Double, scale: Double, maxPixels: Int) -> (width: Int, height: Int) {
    guard width > 0, height > 0 else { return (2, 2) }
    let pixelsW = width * max(scale, 1), pixelsH = height * max(scale, 1)
    let fit = min(1, Double(maxPixels) / max(pixelsW, pixelsH))
    func even(_ v: Double) -> Int { max(2, Int(v.rounded()) & ~1) }
    return (even(pixelsW * fit), even(pixelsH * fit))
}

public struct PocketDisplay: Codable, Hashable, Sendable, Identifiable {
    public var id: UInt32
    public var name: String
    /// Points.
    public var width: Double
    public var height: Double
    public var main: Bool
    public init(id: UInt32, name: String, width: Double, height: Double, main: Bool) {
        self.id = id; self.name = name; self.width = width; self.height = height; self.main = main
    }
}

/// A window the phone may stream alone, from `.listWindows`.
public struct PocketWindow: Codable, Hashable, Sendable, Identifiable {
    /// The window server's number for it.
    public var id: UInt32
    public var app: String
    public var title: String
    /// Points.
    public var width: Double
    public var height: Double

    public init(id: UInt32, app: String, title: String, width: Double, height: Double) {
        self.id = id; self.app = app; self.title = title; self.width = width; self.height = height
    }

    /// "Safari — Apple", or the app alone for an untitled window.
    public var name: String { title.isEmpty ? app : app + " — " + title }
}

/// The phone's ask for a stream.
public struct PocketScreenRequest: Codable, Hashable, Sendable {
    public var quality: PocketScreenQuality
    public var fps: Int
    /// nil: the Mac's choice (Settings, else the main display).
    public var display: UInt32?
    /// One window instead of a display (`PocketWindow.id`).
    public var window: UInt32?
    /// The Mac's sound too, on the audio channel. nil reads as false.
    public var audio: Bool?

    public init(quality: PocketScreenQuality, fps: Int, display: UInt32? = nil, window: UInt32? = nil, audio: Bool? = nil) {
        self.quality = quality; self.fps = fps; self.display = display; self.window = window; self.audio = audio
    }

    public var wantsAudio: Bool { audio ?? false }
}

// MARK: Control messages (local link)

/// Phone → Mac over the local link.
public enum PocketLocalRequest: Codable, Hashable, Sendable {
    case input(PocketRemoteInput)
    case action(PocketRemoteAction)
    case startScreen(PocketScreenRequest)
    case stopScreen
    /// The decoder lost its place: send a key frame.
    case keyFrame
    /// Over the internet relay: every video frame up to this one (its time)
    /// has arrived, so the Mac knows how much the connection takes.
    case seen(UInt64)
    /// Still here (every few seconds while the Remote tab is open).
    case ping
    /// Whether the phone wants `.typing` events: it raises its keyboard
    /// when a text field on the Mac takes the focus. Off by default.
    case watchTyping(Bool)
    /// The windows that could be streamed alone (answered with `.windows`).
    case listWindows
    /// Text the phone copied, onto the Mac's clipboard.
    case setClipboard(String)
    /// The Mac's clipboard text, please (answered with `.clipboard`).
    case getClipboard
    /// Unlock the Mac's lock screen with Face Unlock's password (the phone
    /// has asked for Face ID). Answered by `.lock(false)`, or `.refused`.
    case unlock
}

/// Mac → phone over the local link.
public enum PocketLocalEvent: Codable, Hashable, Sendable {
    /// Right after the handshake: what the Mac allows and the displays.
    case welcome(offer: PocketRemoteOffer, displays: [PocketDisplay])
    /// The stream started (or changed size): its display and pixel size.
    case screen(display: PocketDisplay, width: Int, height: Int)
    case screenStopped(reason: String?)
    /// An action or input the Mac refused, in an English line.
    case refused(String)
    case pong
    /// A text field on the Mac took the focus (or, nil, lost it), sent
    /// only while the phone watches and only when it changes.
    case typing(PocketTypingFocus?)
    /// One window is streamed (or changed size) instead of a display.
    case windowScreen(window: PocketWindow, width: Int, height: Int)
    case windows([PocketWindow])
    /// The Mac's clipboard text; nil when it holds no text.
    case clipboard(String?)
    /// Where the pointer is while the screen is shared: 0…1 of what's
    /// shared, from its top left; sent when it moves, a few times a second.
    case pointer(x: Double, y: Double)
    /// Whether the Mac's screen is locked: after the welcome, and on change.
    case lock(Bool)
}

/// How far an unlock's sending time (sealed in its envelope) may be from the
/// Mac's clock, in seconds; outside it, or seen before, it's refused, so a
/// recorded unlock can't be played back later.
public let pocketUnlockWindow: TimeInterval = 60

/// Whether an unlock sent at `sentAt` with `id` is fresh and new; `seen`
/// keeps the ids of the fresh ones (and forgets the stale).
public func pocketUnlockIsFresh(id: UUID, sentAt: Date, now: Date, seen: inout [UUID: Date]) -> Bool {
    seen = seen.filter { now.timeIntervalSince($0.value) < pocketUnlockWindow * 2 }
    guard abs(now.timeIntervalSince(sentAt)) <= pocketUnlockWindow, seen[id] == nil else { return false }
    seen[id] = now
    return true
}

/// The most clipboard text that travels at once, in UTF-8 bytes.
public let pocketClipboardLimit = 512 * 1024

// MARK: Typing

/// A text field has the Mac's focus, so the phone may raise its keyboard.
public struct PocketTypingFocus: Codable, Hashable, Sendable {
    /// A password field: the phone echoes nothing and its keyboard learns nothing.
    public var secure: Bool
    /// The insertion point, 0…1 of the shared display from its top left,
    /// while the screen is shared and the app says where it is.
    public var caret: PocketRect?

    public init(secure: Bool, caret: PocketRect? = nil) {
        self.secure = secure; self.caret = caret
    }
}

public struct PocketRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    /// `rect` (global points, top left origin, as Accessibility gives) as
    /// 0…1 of `display`; nil when it lies outside or either is empty.
    public static func normalized(x: Double, y: Double, width: Double, height: Double,
                                  inDisplayX dx: Double, y dy: Double, width dw: Double, height dh: Double) -> PocketRect? {
        guard dw > 0, dh > 0, width >= 0, height >= 0, x.isFinite, y.isFinite else { return nil }
        let midX = x + width / 2, midY = y + height / 2
        guard midX >= dx, midX <= dx + dw, midY >= dy, midY <= dy + dh else { return nil }
        return PocketRect(x: (x - dx) / dw, y: (y - dy) / dh, width: width / dw, height: height / dh)
    }
}
