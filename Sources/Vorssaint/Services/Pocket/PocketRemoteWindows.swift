// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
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
