// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine

// Zenith fork: whether Caps Lock is on, for the island (CapsLockIslandSupport).
// While the island and its Caps Lock card are on: one modifier-keys monitor
// (another app in front, and Zenith's own windows), and a fresh read when an
// app comes forward or the Mac wakes, for a change no key event told (a
// keyboard plugged in, Caps Lock set while Zenith was not listening). No
// timer. Off, nothing listens. Tests and the catalog never listen.

/// Used on the main thread only, as the island is.
final class CapsLockIslandService: ObservableObject {
    static let shared = CapsLockIslandService()

    @Published private(set) var isOn = false

    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Follows the preferences: called with the island's own.
    func syncWithPreferences() {
        guard !ZenithQuiet.isOn, CapsLockIslandSupport.isEnabled() else { return stop() }
        start()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
        set(false)
    }

    private func start() {
        refresh()
        guard monitors.isEmpty else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            let on = event.modifierFlags.contains(.capsLock)
            self?.set(on)
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            let on = event.modifierFlags.contains(.capsLock)
            self?.set(on)
            return event
        }) {
            monitors.append(local)
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    /// Reads Caps Lock again from the session.
    func refresh() {
        set(CapsLockIslandSupport.isCapsLockOn())
    }

    #if VORSSAINT_DEVELOPMENT
    /// The island catalog's pose: Caps Lock on or off, nothing listening.
    func catalogPose(isOn: Bool) { set(isOn) }
    #endif

    private func set(_ on: Bool) {
        guard isOn != on else { return }
        isOn = on
    }
}
