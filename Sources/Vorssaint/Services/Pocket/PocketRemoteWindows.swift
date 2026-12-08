// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import IOKit.pwr_mgt
import ScreenCaptureKit

/// Zenith fork: the windows Pocket Remote may stream alone, front to back,
/// and where one is now (for a tap on it to land in the right place).
enum PocketRemoteWindows {
    /// Normal windows of other apps on screen, the front one first.
    static func list() async -> [PocketWindow] {
        guard PocketRemoteAccess.canCapture,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return [] }
        let order = frontToBack()
        let me = ProcessInfo.processInfo.processIdentifier
        let kept = content.windows.filter { window in
            window.isOnScreen && PocketRemoteWindowRules.keeps(layer: window.windowLayer, width: window.frame.width,
                                                               height: window.frame.height,
                                                               isZenith: window.owningApplication?.processID == me)
        }
        .sorted { (order[$0.windowID] ?? .max) < (order[$1.windowID] ?? .max) }
        return kept.prefix(PocketRemoteWindowRules.limit).map { window in
            PocketWindow(id: window.windowID,
                         app: PocketRemoteWindowRules.title(window.owningApplication?.applicationName),
                         title: PocketRemoteWindowRules.title(window.title),
                         width: window.frame.width, height: window.frame.height)
        }
    }

    /// Where the window is now, in global points from the top left; nil once closed.
    static func frame(_ id: UInt32) -> CGRect? {
        guard let raw = info(id)?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw as CFDictionary)
    }

    /// The window's app comes to the front, so clicks reach the window
    /// rather than whatever covers it. Main thread.
    static func bringForward(_ id: UInt32) {
        guard let pid = info(id)?[kCGWindowOwnerPID as String] as? pid_t,
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.activate()
    }

    private static func info(_ id: UInt32) -> [String: Any]? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]])?.first
    }

    private static func frontToBack() -> [CGWindowID: Int] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var order: [CGWindowID: Int] = [:]
        for (index, window) in windows.enumerated() {
            if let number = window[kCGWindowNumber as String] as? CGWindowID, order[number] == nil { order[number] = index }
        }
        return order
    }
}

/// Zenith fork: the clipboard text Pocket Remote reads and writes. Main thread.
enum PocketRemoteClipboard {
    /// What password managers mark a secret with: never sent to the phone.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    enum Reading: Equatable {
        case text(String)
        case none
        case concealed
    }

    static func read() -> Reading {
        let board = NSPasteboard.general
        if board.types?.contains(concealed) == true { return .concealed }
        guard let text = PocketRemoteRules.clipboardText(board.string(forType: .string)) else { return .none }
        return .text(text)
    }

    static func write(_ text: String) {
        guard let text = PocketRemoteRules.clipboardText(text) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

/// Zenith fork: this Mac's network cards and local addresses, for waking it
/// from sleep with a magic packet from the phone.
enum PocketRemoteWake {
    static func current() -> PocketWakeTarget? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        var hardware: [String: String] = [:]
        var ipv4: [String: [String]] = [:]
        var order: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            if !order.contains(name) { order.append(name) }
            switch Int32(address.pointee.sa_family) {
            case AF_LINK:
                address.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { link in
                    let length = Int(link.pointee.sdl_alen), offset = Int(link.pointee.sdl_nlen)
                    // The name and the address share sdl_data's twelve bytes; a
                    // long name (bridge100) leaves no room, and isn't a card anyway.
                    guard length == 6, offset + length <= MemoryLayout.size(ofValue: link.pointee.sdl_data) else { return }
                    let bytes = withUnsafeBytes(of: link.pointee.sdl_data) { raw in
                        (0..<length).map { raw[offset + $0] }
                    }
                    hardware[name] = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
                }
            case AF_INET:
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    ipv4[name, default: []].append(String(cString: host))
                }
            default:
                break
            }
        }
        return PocketRemoteRules.wakeTarget(order.map { (name: $0, hardware: hardware[$0], ipv4: ipv4[$0] ?? []) })
    }
}

// MARK: - Unlocking

/// The lock screen, unlocked from the phone: Face Unlock's own session types
/// its stored password (`FaceUnlockCredentials.typeStoredPassword`, which
/// types only while CGSession says the screen is locked). The display is
/// woken first so the first keys aren't lost to it. Main thread.
enum PocketRemoteUnlock {
    /// Face Unlock holds a password to type.
    static var isReady: Bool { FaceUnlock.credentials?.hasStoredPassword ?? false }

    /// `done` gets nil when the password went in (or the Mac was already
    /// unlocked), else the line for the phone.
    static func run(_ done: @escaping (String?) -> Void) {
        guard let credentials = FaceUnlock.credentials, credentials.hasStoredPassword else {
            return done(PocketRemoteText.unlockNoPassword)
        }
        guard credentials.isSessionUnlocked else { return done(PocketRemoteText.unlockSessionClosed) }
        guard FaceUnlockScreenLock.isLocked() else { return done(nil) }
        wakeDisplay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            credentials.typeStoredPassword { typed in
                done(typed || !FaceUnlockScreenLock.isLocked() ? nil : PocketRemoteText.unlockFailed)
            }
        }
    }

    private static func wakeDisplay() {
        var assertion: IOPMAssertionID = 0
        guard IOPMAssertionDeclareUserActivity("Pocket unlock" as CFString, kIOPMUserActiveLocal, &assertion)
            == kIOReturnSuccess else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { IOPMAssertionRelease(assertion) }
    }
}
