// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual
//
// The session around the fold (when capture starts and stops, sleep, wake,
// Spaces and displays) is adapted from Softfold by Reff Wu
// (https://github.com/ReffWu/softfold, MIT License, Copyright (c) 2026 Reff Wu
// and Copyright (c) 2026 Noveum.ai, Sources/LiveDesktop.swift) and Lid Plane
// by Jhey (https://github.com/jh3y/lid-plane, GPL-3.0-or-later,
// Sources/LidPlane/MenuBarApp.swift). Notices in About.

import AppKit
import Combine
import QuartzCore

// Zenith fork: Lid Fold's state on the main thread. It follows the
// preferences (Settings → Lid Fold, a restored backup, the shortcut) and the
// lid. Off, nothing runs but the optional shortcut. On, only the sensor's
// callback runs until the lid goes below the open angle; then the panel
// shows, the built-in display is captured and the fold is drawn at the
// display's rate. A couple of seconds after the desktop rests again (the lid
// back up, or stopped partway and back in focus) capture stops. While quiet
// (tests, selftest, catalog) it never opens the sensor, captures or draws.

/// The motion behind a lock: the sensor's queue writes, the frames read.
final class LidFoldMotionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var motion = LidFoldMotion()

    func with<T>(_ body: (inout LidFoldMotion) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&motion)
    }
}

@MainActor
final class LidFoldService: ObservableObject {
    static let shared = LidFoldService()
    /// Past Privacy Blur's 2760, with room between.
    private static let hotkeyID: UInt32 = 2820

    /// Whether this Mac has the lid sensor; nil until looked up.
    @Published private(set) var sensorPresent: Bool?
    /// The lid angle the page shows, in whole degrees.
    @Published private(set) var degree: Int?
    @Published private(set) var status: LidFoldStatus = .off
    @Published private(set) var shortcutRefused = false
    @Published private(set) var screenRecording = CGPreflightScreenCaptureAccess()

    private let sensor = LidFoldSensor()
    private let motion = LidFoldMotionBox()
    private let overlay = LidFoldOverlay()
    private let hotkey = QuickToolHotkey(id: LidFoldService.hotkeyID)
    private var gate = LidFoldSafetyGate()
    private var capture = LidFoldCaptureGate()
    private var applied: LidFoldPreferences?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var batterySaver: AnyCancellable?
    private var started = false
    private var sensorOpen = false
    private var pageWatchers = 0
    private var angle: Double?
    private var lastCallbackAngle: Double?
    private var trackUntil = 0.0
    private var readMode = LidFoldReadMode.callbacks
    private var display = LidFoldBuiltInDisplay.missing
    private var folding = false
    private var asleep = false
    private var failed = false
    /// The sensor stopped answering or went away.
    private var silent = false
    private var calibrateOnReading = false
    private var registeredShortcut: String?
    private var releaseCheck: DispatchWorkItem?
    private var gateCheck: DispatchWorkItem?
    private var trackCheck: DispatchWorkItem?

    private init() {
        hotkey.onPress = { [weak self] in MainActor.assumeIsolated { self?.toggleFromShortcut() } }
        sensor.onAngle = { [weak self, motion] angle in
            let update = motion.with { $0.receive(angle, at: CACurrentMediaTime()) }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(angle, update: update) } }
        }
        overlay.progress = { [motion] time in motion.with { $0.sample(at: time) } }
        overlay.onRest = { [weak self] in self?.rested() }
        overlay.onFailure = { [weak self] _ in self?.failedWhileFolding() }
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: LidFoldDefaults.enabled)
    }

    /// At launch: the shortcut, and the sensor when Lid Fold is on.
    static func launch() {
        guard !ZenithQuiet.isOn else { return }
        shared.start()
    }

    private func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        // A restored backup, the shortcut or the page changed a preference.
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.sync() }
        })
        observers.append(center.addObserver(forName: .zenithShortcutCaptureEnded, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.syncShortcut(force: true) }
        })
        // Coming back from System Settings, where Screen Recording is granted.
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermission() }
        })
        sync()
    }

    private var preferences: LidFoldPreferences { LidFoldPreferences(defaults: .standard) }

    /// Applies the preferences; cheap when nothing changed, as it runs on
    /// every defaults change.
    func sync() {
        guard !ZenithQuiet.isOn else { return shutDown() }
        syncShortcut()
        let preferences = preferences
        guard preferences != applied else { return }
        let before = applied
        applied = preferences
        guard preferences.enabled else {
            shutDown()
            return
        }
        if before?.enabled != true { turnOn() }
        overlay.setLook(preferences.look.shape)
        motion.with {
            let now = CACurrentMediaTime()
            if $0.baseline != preferences.openAngle { $0.setBaseline(preferences.openAngle, at: now) }
            $0.refocuses = preferences.refocus
        }
        updateReadMode()
        refreshStatus()
    }

    // MARK: On and off

    private func turnOn() {
        if sensorPresent == nil { sensorPresent = LidFoldSensor.isPresent() }
        installWorkspaceObservers()
        batterySaver = ZenithAppearance.shared.$isSavingBattery.removeDuplicates().sink { [weak self] saving in
            MainActor.assumeIsolated { self?.applyRates(saving: saving) }
        }
        display = LidFoldDisplay.state()
        gate.reset()
        failed = false
        motion.with { $0.setEnabled(true, at: CACurrentMediaTime()) }
        openSensor()
    }

    private func shutDown() {
        stopFolding()
        overlay.tearDown()
        motion.with { $0.setEnabled(false, at: CACurrentMediaTime()) }
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        batterySaver = nil
        releaseCheck?.cancel()
        gateCheck?.cancel()
        trackCheck?.cancel()
        if pageWatchers == 0 { closeSensor() } else { setReadMode(.callbacks) }
        if applied?.enabled == true { applied = nil }
        refreshStatus()
    }

    /// The page's switch. Turning it on asks for Screen Recording the first
    /// time, and takes the open angle from the lid the first time.
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: LidFoldDefaults.enabled)
        guard !ZenithQuiet.isOn else { return }
        if on, !UserDefaults.standard.bool(forKey: LidFoldDefaults.calibrated) {
            if !useCurrentAngle() { calibrateOnReading = true }
        }
        if on, !CGPreflightScreenCaptureAccess() { Permissions.shared.requestScreenRecording() }
        sync()
    }

    private func toggleFromShortcut() {
        setEnabled(!preferences.enabled)
    }

    /// Takes the lid's current angle as the open angle. False when there is
    /// no reading or the lid is not at a viewing position.
    @discardableResult
    func useCurrentAngle() -> Bool {
        guard let open = LidFoldAngles.calibrated(from: angle) else { return false }
        calibrateOnReading = false
        UserDefaults.standard.set(open, forKey: LidFoldDefaults.openAngle)
        UserDefaults.standard.set(true, forKey: LidFoldDefaults.calibrated)
        sync()
        return true
    }

    // MARK: The page

    /// The page shows the live angle: the sensor stays open while it is on
    /// screen, even with Lid Fold off.
    func watch(_ on: Bool) {
        guard !ZenithQuiet.isOn else {
            if sensorPresent == nil { sensorPresent = LidFoldSensor.isPresent() }
            return
        }
        pageWatchers = max(0, pageWatchers + (on ? 1 : -1))
        if sensorPresent == nil { sensorPresent = LidFoldSensor.isPresent() }
        refreshPermission()
        if pageWatchers > 0 {
            openSensor()
        } else if applied?.enabled != true {
            closeSensor()
        }
    }

    private func refreshPermission() {
        let granted = CGPreflightScreenCaptureAccess()
        if granted != screenRecording { screenRecording = granted }
        refreshStatus()
    }

    // MARK: Sensor

    private func openSensor() {
        guard !sensorOpen, sensorPresent == true, !asleep else { return }
        sensorOpen = true
        sensor.open()
    }

    private func closeSensor() {
        guard sensorOpen else { return }
        sensorOpen = false
        sensor.close()
        setReadMode(.callbacks)
        angle = nil
        lastCallbackAngle = nil
        if degree != nil { degree = nil }
    }

    private func received(_ value: Double?, update: LidFoldMotion.Update) {
        guard sensorOpen else { return }
        angle = value
        silent = value == nil
        let shown = LidFoldReadout.degree(value, shown: degree)
        if shown != degree { degree = shown }
        if value != nil, calibrateOnReading, useCurrentAngle() { return }
        guard let preferences = applied, preferences.enabled else { return }
        let now = CACurrentMediaTime()
        if failed, !motion.with({ $0.isClosing }) { failed = false }
        if let value, readMode == .callbacks {
            if LidFoldReadMode.isMoving(from: lastCallbackAngle, to: value, openAngle: preferences.openAngle) {
                trackUntil = now + LidFoldReadMode.moveWindow
                scheduleTrackCheck()
            }
            lastCallbackAngle = value
        } else {
            lastCallbackAngle = value
        }
        evaluateGate(now: now)
        if update.approaching { Task { _ = await overlay.prepare() } }
        if update.beganClosing || (motion.with({ $0.isClosing }) && !folding) { beginFolding() }
        updateReadMode()
        refreshStatus()
    }

    private func updateReadMode() {
        guard sensorOpen else { return }
        guard let preferences = applied, preferences.enabled else { return setReadMode(.callbacks) }
        let closing = motion.with { $0.isClosing }
        setReadMode(LidFoldReadMode.mode(angle: angle, openAngle: preferences.openAngle, closing: closing || folding,
                                         trackUntil: trackUntil, now: CACurrentMediaTime()))
    }

    private func setReadMode(_ mode: LidFoldReadMode) {
        guard mode != readMode else { return }
        readMode = mode
        sensor.setMode(mode)
    }

    private func scheduleTrackCheck() {
        trackCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateReadMode() } }
        trackCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + LidFoldReadMode.moveWindow + 0.05, execute: item)
    }

    // MARK: Safety

    @discardableResult
    private func evaluateGate(now: Double) -> Bool {
        let allowed = gate.update(angle: angle, display: asleep ? .asleep : display, now: now)
        if gate.state == .recovering {
            gateCheck?.cancel()
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.evaluateGate(now: CACurrentMediaTime())
                    if self.motion.with({ $0.isClosing }), !self.folding { self.beginFolding() }
                    self.refreshStatus()
                }
            }
            gateCheck = item
            DispatchQueue.main.asyncAfter(deadline: .now() + gate.recoveryDelay + 0.05, execute: item)
        }
        if !allowed, folding { stopFolding() }
        return allowed
    }

    // MARK: Folding

    private func beginFolding() {
        guard let preferences = applied, preferences.enabled, !failed, !asleep else { return }
        guard evaluateGate(now: CACurrentMediaTime()) else { return }
        refreshPermission()
        guard screenRecording else { return }
        folding = true
        updateReadMode()
        cancelRelease()
        Task {
            let ready = await overlay.prepare()
            guard ready, folding, motion.with({ $0.isClosing }) else {
                if !ready { stopFolding() } else { folding = false }
                updateReadMode()
                refreshStatus()
                return
            }
            overlay.setLook(preferences.look.shape)
            applyRates(saving: ZenithAppearance.shared.isSavingBattery)
            overlay.show()
            if capture.update(wanted: true, now: CACurrentMediaTime()) == .start {
                overlay.startCapture(fps: LidFoldFrameRate.capture(savingBattery: ZenithAppearance.shared.isSavingBattery))
            }
            refreshStatus()
        }
        refreshStatus()
    }

    /// The renderer drew a clear frame: the desktop rests.
    private func rested() {
        guard !motion.with({ $0.isClosing }) else { return }
        overlay.rest()
        folding = false
        _ = capture.update(wanted: false, now: CACurrentMediaTime())
        scheduleRelease()
        updateReadMode()
        refreshStatus()
    }

    private func scheduleRelease() {
        releaseCheck?.cancel()
        guard let at = capture.releaseAt else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.capture.update(wanted: self.folding, now: CACurrentMediaTime()) == .stop {
                    self.overlay.stopCapture()
                }
            }
        }
        releaseCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, at - CACurrentMediaTime()) + 0.01, execute: item)
    }

    private func cancelRelease() {
        releaseCheck?.cancel()
        releaseCheck = nil
    }

    /// Stops at once: unsafe, asleep, off or failed.
    private func stopFolding() {
        cancelRelease()
        overlay.rest()
        _ = capture.stopNow()
        overlay.stopCapture()
        folding = false
    }

    /// One failure leaves the desktop alone until the lid next rises above
    /// the open angle (`received` clears it).
    private func failedWhileFolding() {
        stopFolding()
        failed = true
        refreshStatus()
    }

    private func applyRates(saving: Bool) {
        let maximum = overlay.displayID.flatMap(LidFoldDisplay.screen(for:))?.maximumFramesPerSecond
            ?? NSScreen.main?.maximumFramesPerSecond ?? 60
        overlay.setDrawRate(LidFoldFrameRate.draw(displayMaximum: maximum, savingBattery: saving))
        if overlay.isCapturing { overlay.setCaptureRate(LidFoldFrameRate.capture(savingBattery: saving)) }
    }

    // MARK: Workspace

    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleep() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wake() }
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                     object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.overlay.raise() }
        })
        // Not the workspace's center, but removed with the rest.
        workspaceObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        })
    }

    private func sleep() {
        asleep = true
        stopFolding()
        gate.reset()
        closeSensor()
        refreshStatus()
    }

    private func wake() {
        guard asleep else { return }
        asleep = false
        display = LidFoldDisplay.state()
        gate.reset()
        if applied?.enabled == true || pageWatchers > 0 { openSensor() }
        refreshStatus()
    }

    private func displaysChanged() {
        display = LidFoldDisplay.state()
        if let id = overlay.displayID, LidFoldDisplay.builtInID() != id || display != .usable {
            stopFolding()
            overlay.tearDown()
        }
        evaluateGate(now: CACurrentMediaTime())
        refreshStatus()
    }

    // MARK: Status

    private func refreshStatus() {
        let next: LidFoldStatus
        if applied?.enabled != true {
            next = .off
        } else if sensorPresent == nil {
            next = .checking
        } else if sensorPresent == false {
            next = .noSensor
        } else if !screenRecording {
            next = .needsPermission
        } else if angle == nil {
            next = silent ? .paused(.noSensor) : .checking
        } else if gate.state != .ready, gate.state != .recovering {
            next = .paused(gate.state)
        } else if folding {
            next = .folding
        } else if motion.with({ $0.isHeldInFocus }) || (angle.map { $0 < preferences.openAngle } ?? false) {
            next = .inFocus
        } else {
            next = .waiting
        }
        if next != status { status = next }
    }

    // MARK: Shortcut

    func syncShortcut(force: Bool = false) {
        let raw = UserDefaults.standard.string(forKey: LidFoldDefaults.shortcut) ?? ""
        guard force || raw != registeredShortcut else { return }
        registeredShortcut = raw
        guard !ZenithQuiet.isOn, let shortcut = GlobalShortcut(storageValue: raw) else {
            hotkey.unregister()
            if shortcutRefused { shortcutRefused = false }
            return
        }
        let refused = !hotkey.sync(enabled: true, shortcut: shortcut, storageKey: LidFoldDefaults.shortcut)
        if refused != shortcutRefused { shortcutRefused = refused }
    }

    func conflict(for shortcut: GlobalShortcut) -> String? {
        GlobalShortcutRole.conflict(for: shortcut, excluding: nil)?.title(L10n.shared.s)
    }

    #if VORSSAINT_DEVELOPMENT
    /// The catalog's page shots: a reading and a state, with nothing opened.
    func catalogSample(degree: Int?, present: Bool, status: LidFoldStatus) {
        guard ZenithQuiet.isOn else { return }
        sensorPresent = present
        self.degree = degree
        self.status = status
    }
    #endif
}
