// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine

// Zenith fork: App Lock in the running app. While it is on with an app to
// lock, it listens to the workspace (an app coming to the front, launching or
// quitting) and to the Mac locking, sleeping and starting its screen saver:
// notifications only, no timer and no polling. Only while a shield is up
// does its tracker follow the covered app's windows (AppLockWindowTracker).
// Off, or with no app chosen, it observes nothing. Tests and the catalog run quiet: no observer, no shield,
// no prompt. Decisions live in AppLockSupport; this file only carries them out.

@MainActor
final class AppLockService: ObservableObject {
    static let shared = AppLockService()

    /// Lock Now just ran: the page says so for a moment.
    @Published private(set) var lockedNow = false

    private var sessions = AppLockSessions()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let shield = AppLockShieldController()
    private let prompt = AppLockPrompt()
    /// The app the shield covers.
    private var covered: NSRunningApplication?
    /// Bumped by every shield, so a late answer for an earlier one changes nothing.
    private var session = 0
    /// Bumped by every face scan, so only the latest one answers.
    private var faceAttempt = 0
    /// The Touch ID round on the shield, if one waits for a finger.
    private var touch: AppLockTouchIDRound?
    /// Zenith came forward once for a Touch ID macOS turned down in the background.
    private var activatedForTouchID = false
    /// Wrong passwords in a row, across shields; the wait after each grows.
    private var passwordFailures = 0
    private var lockedNowWork: DispatchWorkItem?

    private init() {}

    private var preferences: AppLockPreferences { AppLockPreferences(defaults: .standard) }

    /// At launch: only an App Lock that is on, with an app to lock, comes to life.
    static func launch() {
        guard !ZenithQuiet.isOn, AppLockPreferences(defaults: .standard).isWatching else { return }
        shared.sync()
    }

    /// Follows the preferences: called at launch and by the Settings page.
    func sync() {
        guard !ZenithQuiet.isOn else { return stop() } // tests and the catalog never watch the workspace
        let preferences = preferences
        guard preferences.isWatching else {
            stop()
            sessions.lockAll()
            return
        }
        start()
        if let covered, !preferences.isLocked(covered.bundleIdentifier ?? "") { takeShieldDown() }
        coverFrontmostIfLocked()
    }

    /// The page's Lock Now: every unlock ends and the locked apps that are
    /// open leave the screen.
    func lockNow() {
        sessions.lockAll()
        guard !ZenithQuiet.isOn else { return }
        hideRunningLockedApps()
        lockedNow = true
        lockedNowWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.lockedNow = false }
        lockedNowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// Whether Zenith's own Face Unlock can look for a face right now: on,
    /// set up, and its face store open (Touch ID opened its session).
    static var faceUnlockReady: Bool {
        guard FaceUnlockRuntime.isSupported, FaceUnlockSetup.isRecognitionAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.faceUnlockEnabled),
              UserDefaults.standard.bool(forKey: DefaultsKey.faceUnlockNoticeAccepted) else { return false }
        return FaceUnlock.recognizer?.hasEnrolledFace ?? false
    }

    /// Face Unlock is on and set up (its faces may still be sealed).
    static var faceUnlockSetUp: Bool {
        FaceUnlockRuntime.isSupported && FaceUnlockSetup.isRecognitionAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.faceUnlockEnabled)
            && UserDefaults.standard.bool(forKey: DefaultsKey.faceUnlockNoticeAccepted)
    }

    // MARK: Observing

    private func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observeApp(workspace, NSWorkspace.didActivateApplicationNotification) { $0.activated($1) }
        observeApp(workspace, NSWorkspace.didLaunchApplicationNotification) { $0.launched($1) }
        observeApp(workspace, NSWorkspace.didTerminateApplicationNotification) { $0.terminated($1) }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.macLocked() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.macLocked() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.macLocked() } // another user
        observe(workspace, NSWorkspace.didWakeNotification) { $0.macReturned() }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.macLocked() }
        observe(distributed, Notification.Name("com.apple.screensaver.didstart")) { $0.macLocked() }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.macReturned() }
    }

    private func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        takeShieldDown()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ handle: @escaping (AppLockService) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handle(self)
            }
        }
        observers.append((center, token))
    }

    private func observeApp(_ center: NotificationCenter, _ name: Notification.Name,
                            _ handle: @escaping (AppLockService, NSRunningApplication) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                handle(self, app)
            }
        }
        observers.append((center, token))
    }

    // MARK: Workspace events

    private func activated(_ app: NSRunningApplication) {
        let preferences = preferences
        let bundleID = app.bundleIdentifier
        let isRegular = app.activationPolicy == .regular
        if let covered, let shielded = covered.bundleIdentifier {
            switch AppLockShieldAction.when(bundleID, isRegular: isRegular, covering: shielded) {
            case .keep: break
            case .refocus:
                shield.focus()
                return
            case .cancel:
                cancelUnlock()
            }
        }
        let previous = sessions.frontmost
        if AppLockSessions.hidesOnLeaving(previous, for: bundleID, isRegular: isRegular, preferences),
           let previous, let leaving = Self.running(previous).first {
            leaving.hide()
        }
        if sessions.activated(bundleID, isRegular: isRegular, at: Date(), preferences) == .lock {
            cover(app)
        }
    }

    private func launched(_ app: NSRunningApplication) {
        // Usually followed by its activation; this catches one that is in front already.
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              covered?.processIdentifier != app.processIdentifier else { return }
        activated(app)
    }

    private func terminated(_ app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier else { return }
        if covered?.processIdentifier == app.processIdentifier { takeShieldDown() }
        let running = Set(NSWorkspace.shared.runningApplications
            .filter { $0.processIdentifier != app.processIdentifier }
            .compactMap(\.bundleIdentifier))
        sessions.terminated(bundleID, stillRunning: running, preferences)
    }

    /// The screen locked, the screen saver started, the Mac is going to sleep
    /// or another user took over.
    private func macLocked() {
        let preferences = preferences
        if covered != nil { cancelUnlock() }
        sessions.macLocked(preferences)
        if preferences.lockWithMac { hideRunningLockedApps() }
    }

    /// Back from the lock screen or sleep: whatever is in front is checked again.
    private func macReturned() {
        coverFrontmostIfLocked()
    }

    private func coverFrontmostIfLocked() {
        guard covered == nil, !FaceUnlockScreenLock.isLocked(),
              let front = NSWorkspace.shared.frontmostApplication else { return }
        activated(front)
    }

    private func hideRunningLockedApps() {
        let preferences = preferences
        for app in NSWorkspace.shared.runningApplications
        where preferences.isLocked(app.bundleIdentifier ?? "") && app.processIdentifier != covered?.processIdentifier {
            app.hide()
        }
    }

    private static func running(_ bundleID: String) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    }

    // MARK: Covering and unlocking

    private func cover(_ app: NSRunningApplication) {
        guard !ZenithQuiet.isOn else { return } // never a shield or a prompt in tests or the catalog
        if covered?.processIdentifier == app.processIdentifier {
            shield.focus()
            return
        }
        if covered != nil { takeShieldDown() }
        covered = app
        session &+= 1
        let info = AppLockAppInfo(app: app)
        let model = AppLockShieldModel(name: info.name, icon: info.icon)
        model.onSubmit = { [weak self] in self?.submitPassword() }
        model.onCancel = { [weak self] in self?.cancelUnlock() }
        model.onRetryFace = { [weak self] in self?.scanFace() }
        model.onKeyboard = { [weak self] in self?.resumeTouchID() }
        shield.show(model, coveringProcess: app.processIdentifier)
        startTouchID()
        if preferences.faceUnlock, Self.faceUnlockReady { scanFace() }
    }

    private var reason: String {
        ZenithStrings.appLock(.enUS).reason(covered.map { AppLockAppInfo(app: $0).name } ?? "")
    }

    // MARK: Face

    /// Zenith's Face Unlock, beside Touch ID and the password: Glance's
    /// scanning animation on the shield while it looks.
    private func scanFace() {
        guard covered != nil, let model = shield.model, !model.unlocked, model.face != .scanning,
              Self.faceUnlockReady else { return }
        faceAttempt &+= 1
        let current = faceAttempt, session = self.session
        model.face = .scanning
        model.note = .lookingForFace
        FaceUnlockRecognitionService.shared.scan(
            timeout: FaceUnlockRecognition.scanTimeout,
            while: { [weak self] in
                self?.faceAttempt == current && self?.session == session && self?.shield.model?.unlocked == false
            }) { [weak self] outcome in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.faceAttempt == current, self.session == session,
                          let model = self.shield.model, !model.unlocked else { return }
                    if case .matched = outcome { return self.succeed(byFace: true) }
                    // The Mac locked meanwhile: nothing to ask on the lock screen.
                    if FaceUnlockScreenLock.isLocked() { return self.cancelUnlock() }
                    model.face = .missed
                    if model.note == .lookingForFace { model.note = .faceMissed }
                }
            }
        }
    }

    // MARK: Touch ID

    /// A round of Touch ID on the shield: touching the sensor unlocks, with
    /// no prompt. A miss starts a new round; a lockout leaves the password.
    private func startTouchID() {
        touch?.stop()
        touch = nil
        guard covered != nil, let model = shield.model, !model.unlocked else { return }
        guard AppLockTouchIDRound.isAvailable else {
            model.touch = .unavailable
            model.touchView = nil
            return
        }
        let round = AppLockTouchIDRound()
        touch = round
        model.touchView = round.view
        model.touch = .ready
        let session = self.session, started = ProcessInfo.processInfo.systemUptime
        round.start(reason: reason) { [weak self, weak round] next in
            guard let self, let round, self.touch === round, self.session == session,
                  let model = self.shield.model, !model.unlocked else { return }
            switch next {
            case .unlocked:
                self.succeed(byFace: false)
            case .retry:
                model.touch = .retry
                model.note = .touchRetry
                DispatchQueue.main.asyncAfter(deadline: .now() + AppLockTouchID.retryDelay) { [weak self, weak round] in
                    MainActor.assumeIsolated {
                        guard let self, let round, self.touch === round else { return }
                        self.startTouchID()
                    }
                }
            case .lockedOut:
                self.touch = nil
                model.touch = .lockedOut
                model.note = .touchLocked
            case .paused:
                self.touch = nil
                model.touch = .paused
                // Turned down at once: macOS wants Zenith in front for it.
                if ProcessInfo.processInfo.systemUptime - started < 0.5, !self.activatedForTouchID {
                    self.activatedForTouchID = true
                    NSApp.activate(ignoringOtherApps: true)
                    self.shield.focus()
                }
            case .unavailable:
                self.touch = nil
                model.touch = .unavailable
                model.touchView = nil
            }
        }
    }

    /// The shield has the keyboard again: a paused Touch ID starts over.
    private func resumeTouchID() {
        guard touch == nil, shield.model?.touch == .paused else { return }
        startTouchID()
    }

    // MARK: Password

    /// The Mac password typed on the shield (Return or the arrow).
    private func submitPassword() {
        guard covered != nil, let model = shield.model, !model.unlocked, !model.checking, !model.passwordPaused,
              !model.password.isEmpty else { return }
        let password = model.password
        model.checking = true
        let session = self.session
        AppLockPassword.check(password) { [weak self] result in
            guard let self, self.session == session, let model = self.shield.model, !model.unlocked else { return }
            model.checking = false
            model.password = ""
            switch result {
            case .passed:
                self.succeed(byFace: false)
            case .wrong:
                self.passwordFailures += 1
                model.wrongPasswords += 1
                model.note = .wrongPassword
                let wait = AppLockPasswordThrottle.wait(afterFailures: self.passwordFailures)
                guard wait > 0 else { return model.focusRequest += 1 }
                model.passwordPaused = true
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.session == session, let model = self.shield.model else { return }
                        model.passwordPaused = false
                        model.focusRequest += 1
                    }
                }
            case .unavailable:
                self.askSystem()
            }
        }
    }

    /// macOS's own prompt, only when the account can't be checked here.
    private func askSystem() {
        guard covered != nil, let model = shield.model else { return }
        let session = self.session
        model.systemPrompting = true
        prompt.ask(reason: reason) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, self.session == session, let model = self.shield.model else { return }
                model.systemPrompting = false
                if result == .passed { return self.succeed(byFace: false) }
                if result == .failed { model.note = .wrongPassword }
                self.shield.focus()
            }
        }
    }

    // MARK: Unlocking

    /// It's you: the padlock opens (after Glance's unlock animation for a
    /// face), then the shield goes and the app comes forward.
    private func succeed(byFace: Bool) {
        guard let model = shield.model, !model.unlocked else { return }
        model.unlocked = true
        model.note = nil
        if byFace { model.face = .matched } else if model.face == .scanning { model.face = .off }
        touch?.stop()
        touch = nil
        prompt.cancel()
        passwordFailures = 0
        let delay = byFace ? FaceUnlockIslandTiming.successVideo + FaceUnlockIslandTiming.successBeat : 0.4
        let session = self.session
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.session == session else { return }
                self.unlocked()
            }
        }
    }

    private func unlocked() {
        guard let app = covered, let bundleID = app.bundleIdentifier else { return takeShieldDown() }
        sessions.unlocked(bundleID, at: Date(), preferences)
        takeShieldDown()
        app.activate()
    }

    /// Cancelled, or the person went elsewhere: the app hides and the shield goes.
    private func cancelUnlock() {
        let app = covered
        takeShieldDown()
        app?.hide()
    }

    /// A face scan of ours stops by itself on its next frame (its `while`
    /// sees the new session). It is never cancelled from here: by now it may
    /// be the lock screen's scan that runs.
    private func takeShieldDown() {
        session &+= 1
        faceAttempt &+= 1
        touch?.stop()
        touch = nil
        activatedForTouchID = false
        prompt.cancel()
        covered = nil
        shield.dismiss()
    }
}

// MARK: - The app's name and icon

/// A locked app as Settings and the shield show it.
struct AppLockAppInfo {
    let bundleID: String
    let name: String
    let icon: NSImage
    /// The app was found on this Mac.
    let isInstalled: Bool

    init(bundleID: String) {
        self.bundleID = bundleID
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            name = Self.name(of: url)
            icon = NSWorkspace.shared.icon(forFile: url.path)
            isInstalled = true
        } else {
            name = bundleID
            icon = NSWorkspace.shared.icon(for: .applicationBundle)
            isInstalled = false
        }
    }

    init(app: NSRunningApplication) {
        bundleID = app.bundleIdentifier ?? ""
        name = app.localizedName ?? app.bundleURL.map(Self.name(of:)) ?? bundleID
        icon = app.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)
        isInstalled = true
    }

    static func name(of url: URL) -> String {
        (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
    }
}
