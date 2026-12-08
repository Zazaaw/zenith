// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit

/// Zenith fork: Pocket Remote's hands on the Mac. The pointer
/// (`PocketRemotePointer`) posts moves, clicks, drags and scrolls on the
/// local link's queue, so a busy main thread never makes the trackpad lag;
/// keys, text and the Buttons grid (`PocketRemoteActions.perform`) run on the
/// main thread, where the keyboard layout and AppKit live. Every posted event
/// needs Accessibility: without it nothing is posted and the phone hears why.
/// Decisions are in PocketRemoteSupport.swift.
enum PocketRemoteAccess {
    /// Whether macOS lets Zenith post events. Cheap, and read again each time
    /// so a grant in System Settings works at once.
    static var canPost: Bool { AXIsProcessTrusted() }

    /// Whether ScreenCaptureKit may see the screen, without asking.
    static var canCapture: Bool { CGPreflightScreenCaptureAccess() }
}

// MARK: - Pointer

/// Moves, clicks, drags and scrolls. Used on one queue only (the link's).
final class PocketRemotePointer {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var held: Set<PocketMouseButton> = []
    private var scroll = PocketRemoteScroll()
    private var displays: [CGRect] = []
    private var displaysReadAt = Date.distantPast

    /// The last point posted, for a moment: a tap on the shared screen is a
    /// point and a click at once, and the system may not have moved the
    /// pointer yet when the click asks where it is.
    private var posted: (point: CGPoint, at: TimeInterval)?

    /// Where the pointer is now, in global coordinates (top left, y down).
    private var location: CGPoint {
        if let posted, ProcessInfo.processInfo.systemUptime - posted.at < 0.25 { return posted.point }
        return CGEvent(source: nil)?.location ?? .zero
    }

    /// The displays' frames, read again every couple of seconds (one may be
    /// plugged in while the phone drives the pointer).
    private func frames() -> [CGRect] {
        if Date().timeIntervalSince(displaysReadAt) > 2 {
            displaysReadAt = Date()
            var count: UInt32 = 0
            var ids = [CGDirectDisplayID](repeating: 0, count: 16)
            if CGGetActiveDisplayList(16, &ids, &count) == .success {
                displays = ids.prefix(Int(count)).map(CGDisplayBounds)
            }
        }
        return displays
    }

    func move(dx: Double, dy: Double) {
        guard let next = PocketRemoteGeometry.moved(from: location, dx: dx, dy: dy, displays: frames()) else { return }
        moveTo(next)
    }

    func moveTo(_ point: CGPoint) {
        let type: CGEventType
        let button: CGMouseButton
        if held.contains(.left) { type = .leftMouseDragged; button = .left }
        else if held.contains(.right) { type = .rightMouseDragged; button = .right }
        else { type = .mouseMoved; button = .left }
        post(CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button))
        posted = (point, ProcessInfo.processInfo.systemUptime)
    }

    func button(_ which: PocketMouseButton, down: Bool) {
        if down { held.insert(which) } else {
            guard held.contains(which) else { return }
            held.remove(which)
        }
        post(mouseEvent(which, down: down, clicks: 1, at: location))
    }

    func click(_ which: PocketMouseButton, count: Int) {
        guard let count = PocketRemoteGeometry.clickCount(count) else { return }
        let at = location
        // A double click is two clicks, the second saying it is the second.
        for click in 1...count {
            post(mouseEvent(which, down: true, clicks: click, at: at))
            post(mouseEvent(which, down: false, clicks: click, at: at))
        }
    }

    func scroll(dx: Double, dy: Double, phase: PocketScrollPhase) {
        for event in scroll.events(dx: dx, dy: dy, phase: phase) {
            guard let wheel = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                      wheel1: event.dy, wheel2: event.dx, wheel3: 0) else { continue }
            wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: event.phase)
            wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: event.momentum)
            post(wheel)
        }
    }

    /// Lets go of any button the phone still holds (it left mid-drag).
    func releaseAll() {
        let buttons = held
        held.removeAll()
        for which in buttons { post(mouseEvent(which, down: false, clicks: 1, at: location)) }
        scroll = PocketRemoteScroll()
    }

    private func mouseEvent(_ which: PocketMouseButton, down: Bool, clicks: Int, at point: CGPoint) -> CGEvent? {
        let type: CGEventType
        switch (which, down) {
        case (.left, true): type = .leftMouseDown
        case (.left, false): type = .leftMouseUp
        case (.right, true): type = .rightMouseDown
        case (.right, false): type = .rightMouseUp
        }
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                            mouseButton: which == .left ? .left : .right)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        return event
    }

    private func post(_ event: CGEvent?) {
        event?.post(tap: .cghidEventTap)
    }
}

// MARK: - Keys

/// Keys and text, on the main thread (the keyboard layout is read there).
enum PocketRemoteKeyboard {
    private static let source = CGEventSource(stateID: .hidSystemState)

    /// Presses a key with its modifiers; a refusal line when it can't.
    static func press(_ press: PocketRemoteKeyPress) -> String? {
        var modifiers = press.modifiers
        let code: CGKeyCode
        if case .character(let value) = press.key {
            guard let character = PocketRemoteKeys.character(value) else { return PocketRemoteText.noKey }
            if let stroke = MouseNavigationKeys.keyStroke(for: character, command: modifiers.contains(.command)) {
                code = stroke.keyCode
                if stroke.needsShift { modifiers.insert(.shift) }
            } else if modifiers.subtracting(.shift).isEmpty {
                // No key types it here (an accent on a US layout): typed as text.
                type(character)
                return nil
            } else {
                return PocketRemoteText.noKey
            }
        } else {
            guard let known = PocketRemoteKeys.keyCode(press.key) else { return PocketRemoteText.noKey }
            code = known
        }
        strike(code, flags: PocketRemoteKeys.flags(modifiers, key: press.key), holding: modifiers)
        return nil
    }

    /// Posts a key with its modifier keys held down around it, so whoever
    /// waits for ⌘ to come up (the app switcher) sees it come up.
    static func strike(_ code: CGKeyCode, flags: CGEventFlags, holding modifiers: PocketModifiers) {
        let modifierCodes = PocketRemoteKeys.modifierKeyCodes(modifiers)
        var down: CGEventFlags = []
        for modifier in modifierCodes {
            down.insert(flag(for: modifier))
            post(modifier, down: true, flags: down)
        }
        post(code, down: true, flags: flags)
        post(code, down: false, flags: flags)
        for modifier in modifierCodes.reversed() {
            down.remove(flag(for: modifier))
            post(modifier, down: false, flags: down)
        }
    }

    private static func flag(for modifier: CGKeyCode) -> CGEventFlags {
        switch Int(modifier) {
        case kVK_Command: return .maskCommand
        case kVK_Option: return .maskAlternate
        case kVK_Control: return .maskControl
        case kVK_Shift: return .maskShift
        default: return []
        }
    }

    private static func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    // MARK: Held keys (the gamepad)

    /// Keys and modifiers the phone holds down now. Main thread only.
    private static var heldKeys: [CGKeyCode] = []
    private static var heldModifiers: [CGKeyCode] = []

    private static var heldFlags: CGEventFlags {
        heldModifiers.reduce(into: CGEventFlags()) { $0.insert(flag(for: $1)) }
    }

    /// A key held down or let go, as a game reads it; a refusal line when
    /// there is no such key. Main thread.
    static func hold(_ key: PocketRemoteKey, down: Bool) -> String? {
        let code: CGKeyCode
        if case .character(let value) = key {
            guard let character = PocketRemoteKeys.character(value),
                  let stroke = MouseNavigationKeys.keyStroke(for: character) else { return PocketRemoteText.noKey }
            code = stroke.keyCode
        } else {
            guard let known = PocketRemoteKeys.keyCode(key) else { return PocketRemoteText.noKey }
            code = known
        }
        if down {
            guard !heldKeys.contains(code) else { return nil }
            heldKeys.append(code)
        } else {
            guard let index = heldKeys.firstIndex(of: code) else { return nil }
            heldKeys.remove(at: index)
        }
        post(code, down: down, flags: heldFlags)
        return nil
    }

    /// ⌘ ⌥ ⌃ ⇧ held down or let go on their own. Main thread.
    static func holdModifier(_ modifiers: PocketModifiers, down: Bool) {
        for code in PocketRemoteKeys.modifierKeyCodes(modifiers) {
            if down {
                guard !heldModifiers.contains(code) else { continue }
                heldModifiers.append(code)
            } else {
                guard let index = heldModifiers.firstIndex(of: code) else { continue }
                heldModifiers.remove(at: index)
            }
            post(code, down: down, flags: heldFlags)
        }
    }

    /// The phone went away: nothing stays held down. Main thread.
    static func releaseHeld() {
        for code in heldKeys.reversed() { post(code, down: false, flags: heldFlags) }
        heldKeys.removeAll()
        while let code = heldModifiers.popLast() { post(code, down: false, flags: heldFlags) }
    }

    /// Types text as typed: runs of characters as unicode events, line
    /// breaks and tabs as their keys.
    @discardableResult
    static func type(_ text: String) -> String? {
        guard text.count <= PocketRemoteRules.maximumText else { return PocketRemoteText.longText }
        for piece in PocketRemoteTyping.pieces(text) {
            switch piece {
            case .key(let key):
                if let code = PocketRemoteKeys.keyCode(key) { strike(code, flags: [], holding: []) }
            case .text(let run):
                let units = Array(run.utf16)
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                    event.flags = []
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event.post(tap: .cghidEventTap)
                }
            }
        }
        return nil
    }
}

// MARK: - Buttons

extension PocketRemoteActions {
    /// Runs a button on the main thread: ok, and a line for the phone.
    /// `device` names who asked, for the lock screen's mark.
    static func perform(_ action: PocketRemoteAction, device: String, locked: Bool) -> (ok: Bool, message: String?) {
        if locked, !PocketRemoteRules.allowedWhileLocked(action) { return (false, PocketRemoteText.locked) }
        let plan = plan(action)
        if plan.needsAccessibility, !PocketRemoteAccess.canPost { return (false, PocketRemoteText.needsAccessibility) }
        switch plan {
        case .media(let key):
            let music = NotchMusicService.shared
            let command: NotchPlaybackCommand = key == .nextTrack ? .next : key == .previousTrack ? .previous : .toggle
            if music.canPerform(command), music.send(command) { return (true, nil) }
            // A player the island isn't following still hears the media keys.
            guard PocketRemoteAccess.canPost else { return (false, PocketRemoteText.needsAccessibility) }
            RadialMenuService.postMediaKey(key)
            return (true, nil)
        case .systemKey(let key):
            postSystemKey(key)
            return (true, nil)
        case .keys(let press):
            if let refusal = PocketRemoteKeyboard.press(press) { return (false, refusal) }
            return (true, nil)
        case .systemShortcut(let id, let fallback):
            if let live = SymbolicHotKeys.entries(for: [id])?.first(where: { $0.id == id && $0.enabled }) {
                var flags = live.shortcut.syntheticEventFlags
                if live.requiresFunctionKey { flags.insert(.maskSecondaryFn) }
                PocketRemoteKeyboard.strike(CGKeyCode(clamping: live.shortcut.keyCode), flags: flags,
                                            holding: modifiers(live.shortcut.modifiers))
                return (true, nil)
            }
            if let refusal = PocketRemoteKeyboard.press(fallback) { return (false, refusal) }
            return (true, nil)
        case .systemApp(let paths, let arguments):
            guard let path = paths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                return (false, PocketRemoteText.cannotOpen)
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = arguments
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
            return (true, nil)
        case .quitFrontApp:
            guard let front = NSWorkspace.shared.frontmostApplication else { return (false, nil) }
            if front.processIdentifier == ProcessInfo.processInfo.processIdentifier
                || front.bundleIdentifier == Bundle.main.bundleIdentifier {
                return (false, PocketRemoteText.zenithStays)
            }
            if let refusal = PocketRemoteKeyboard.press(PocketRemoteKeyPress(.character("q"), .command)) {
                return (false, refusal)
            }
            return (true, front.localizedName.map { "Quitting \($0)." })
        case .lockScreen:
            if RemoteControlService.screenLocked() {
                return (true, RemoteText.alreadyLocked(macBook: PowerSampler.hasInternalBattery))
            }
            // The lock screen says who asked, as for the relay's lock.
            ZenithRemoteLockMark.mark(device: device, symbol: ZenithRemoteLockMark.phoneSymbol)
            let immediate = QuickTogglesService.shared.lockScreenForRemote()
            return (true, immediate ? RemoteText.locked(macBook: PowerSampler.hasInternalBattery) : RemoteText.screenSaver)
        case .sleepDisplay:
            return sleepDisplay() ? (true, nil) : (false, PocketRemoteText.cannotSleepDisplay)
        case .openApp(let bundleID):
            guard let url = PocketRemoteApps.resolve(bundleID, lookup: {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
            }) else { return (false, PocketRemoteText.noApp) }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            let name = FileManager.default.displayName(atPath: url.path)
            return (true, "Opening \(name.hasSuffix(".app") ? String(name.dropLast(4)) : name).")
        case .placeWindow(let placement):
            guard let action = WindowLayoutAction(rawValue: placement.rawValue) else { return (false, PocketRemoteText.windowStays) }
            switch WindowLayoutService.shared.apply(action) {
            case .success: return (true, nil)
            case .failure(.missingAccessibility): return (false, PocketRemoteText.needsAccessibility)
            case .failure(.noWindow): return (false, PocketRemoteText.noWindowToPlace)
            case .failure(.noRestore): return (true, nil)
            case .failure(.failed): return (false, PocketRemoteText.windowStays)
            }
        case .refuse(let message):
            return (false, message)
        }
    }

    private static func modifiers(_ shortcut: GlobalShortcutModifiers) -> PocketModifiers {
        var modifiers: PocketModifiers = []
        if shortcut.contains(.command) { modifiers.insert(.command) }
        if shortcut.contains(.option) { modifiers.insert(.option) }
        if shortcut.contains(.control) { modifiers.insert(.control) }
        if shortcut.contains(.shift) { modifiers.insert(.shift) }
        return modifiers
    }

    /// A top-row key (volume, brightness, mute), as the keyboard sends it,
    /// so macOS (or Zenith's island) shows its level.
    private static func postSystemKey(_ key: PocketRemoteSystemKey) {
        for down in [true, false] {
            let data1 = (Int(key.rawValue) << 16) | ((down ? 0xA : 0xB) << 8)
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                           context: nil, subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Turns the displays off now, as the power settings would when idle:
    /// the display wrangler is asked to go idle (no process is started).
    /// False when this Mac has no wrangler or it refuses.
    private static func sleepDisplay() -> Bool {
        let wrangler = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IODisplayWrangler"))
        guard wrangler != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(wrangler) }
        return IORegistryEntrySetCFProperty(wrangler, "IORequestIdle" as CFString, kCFBooleanTrue) == KERN_SUCCESS
    }
}
