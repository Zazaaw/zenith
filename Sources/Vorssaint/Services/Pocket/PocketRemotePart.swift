// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine

/// Zenith fork: Pocket Remote, the phone as this Mac's remote. Says in the
/// state what the phone may do (`state.remote`), runs the Buttons grid's
/// presses that come through the relay, and while the trackpad or the screen
/// is on, listens on the local network for the paired phone
/// (`PocketLocalServer`, advertised under the pairing's own name) and hands
/// each connection to `PocketRemoteHost`. Switches in Settings take effect at
/// once. Everything here runs on the main thread; the host on its own queue.
final class PocketRemotePart: PocketPart, @unchecked Sendable { // main thread only
    private var context: PocketPartContext?
    private var settings = PocketRemoteSettings()
    private var server: PocketLocalServer?
    private var host: PocketRemoteHost?
    private var streaming = false
    // Away from this network (PocketRemoteFar.swift).
    private var farConfig: PocketFarConfig?
    private var farLink: PocketFarLink?
    private var farOpen = false
    private var watching = false
    private let awake = PocketRemoteAwake()
    private var sinks: Set<AnyCancellable> = []
    private var distributed: [NSObjectProtocol] = []
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.remote", qos: .userInteractive)

    func start(_ context: PocketPartContext) {
        self.context = context
        settings = .current()
        farConfig = PocketRemoteFar.load()
        let host = PocketRemoteHost(queue: queue)
        host.onStreaming = { [weak self] streaming in DispatchQueue.main.async { self?.streamingChanged(streaming) } }
        self.host = host
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.preferencesChanged() }
            .store(in: &sinks)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateHost() }
            .store(in: &sinks)
        NotificationCenter.default.publisher(for: PocketRemoteFar.changed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.farChanged() }
            .store(in: &sinks)
        // Before the link goes for sleep: the phone hears why the screen stopped.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.host?.stopScreen(reason: PocketRemoteText.macAsleep) }
            .store(in: &sinks)
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributed.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.updateHost(locked: locked)
            })
        }
        updateHost()
        syncServer()
    }

    func stop() {
        sinks.removeAll()
        distributed.forEach(DistributedNotificationCenter.default().removeObserver)
        distributed.removeAll()
        stopServer()
        stopFar()
        host?.close()
        host = nil
        watching = false
        streamingChanged(false)
        context = nil
    }

    func setWatching(_ watching: Bool) {
        self.watching = watching
        syncAwake()
    }

    func fill(_ state: inout PocketMacState) {
        guard let context else { return }
        state.remote = PocketRemoteRules.offer(settings, serviceName: context.pairing.localServiceName,
                                               wake: PocketRemoteWake.current(), canUnlock: PocketRemoteUnlock.isReady,
                                               far: farConfig)
    }

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        if case .unlockMac = command {
            unlock(id)
            return true
        }
        if case .remoteFar = command {
            let message = joinFar()
            context?.reply(id, message == nil, message)
            return true
        }
        guard case .remote(let action) = command else { return false }
        guard settings.buttons else {
            context?.reply(id, false, PocketRemoteText.buttonsOff)
            return true
        }
        let result = PocketRemoteActions.perform(action, device: Self.phoneName(),
                                                 locked: RemoteControlService.screenLocked())
        context?.reply(id, result.ok, result.message)
        return true
    }

    /// An unlock through the relay (the service checked it's fresh).
    private func unlock(_ id: UUID) {
        guard settings.unlock else {
            context?.reply(id, false, PocketRemoteText.unlockOff)
            return
        }
        guard RemoteControlService.screenLocked() else {
            context?.reply(id, true, PocketRemoteText.alreadyUnlocked)
            return
        }
        PocketRemoteUnlock.run { [weak self] problem in
            self?.context?.reply(id, problem == nil, problem ?? PocketRemoteText.unlocking)
        }
    }

    /// The paired iPhone's name, for the lock screen and the question.
    static func phoneName() -> String {
        PocketCommands.lockedBy(.phone, devices: PocketStore.shared.devices)
    }

    // MARK: Following the switches

    private func preferencesChanged() {
        let next = PocketRemoteSettings.current()
        guard next != settings else { return }
        let canUnlock = PocketRemoteUnlock.isReady
        let offerChanged = PocketRemoteRules.offer(next, serviceName: "", canUnlock: canUnlock, far: farConfig)
            != PocketRemoteRules.offer(settings, serviceName: "", canUnlock: canUnlock, far: farConfig)
        settings = next
        updateHost()
        syncServer()
        if !settings.far || !settings.wantsLocal { stopFar() }
        streamingChanged(streaming)
        if offerChanged { context?.changed() }
    }

    private func updateHost(locked: Bool? = nil) {
        guard let context, let host else { return }
        let offer = PocketRemoteRules.offer(settings, serviceName: context.pairing.localServiceName,
                                            wake: PocketRemoteWake.current(), canUnlock: PocketRemoteUnlock.isReady, far: farConfig)
            ?? PocketRemoteOffer(buttons: false, trackpad: false, screen: false)
        host.update(settings: settings, offer: offer, displays: PocketRemoteDisplays.current(),
                    locked: locked ?? RemoteControlService.screenLocked(), phone: Self.phoneName())
    }

    /// The local link runs while the trackpad or the screen is on.
    private func syncServer() {
        guard let context, settings.wantsLocal else { return stopServer() }
        guard server == nil, let host else { return }
        let server = PocketLocalServer(pairing: context.pairing, queue: queue)
        server.onConnection = { connection in host.accept(connection) }
        server.start()
        self.server = server
    }

    private func stopServer() {
        server?.stop()
        server = nil
    }

    private func streamingChanged(_ streaming: Bool) {
        self.streaming = streaming
        PocketRemoteViewing.shared.set(streaming && settings.showInNotch)
        syncAwake()
    }

    // MARK: Away from this network

    /// The phone waits on the internet relay: this Mac joins it there, for a
    /// while. The line the phone shows when it can't.
    private func joinFar() -> String? {
        guard settings.far, settings.wantsLocal, let farConfig, let context, let host else { return PocketRemoteText.farOff }
        if farLink == nil {
            let link = PocketFarLink(config: farConfig, pairing: context.pairing, me: .mac, queue: queue,
                                     patience: PocketRemoteRules.farPatience)
            link.onConnection = { connection in host.accept(connection) }
            link.onState = { [weak self, weak link] state in
                DispatchQueue.main.async {
                    guard let self, let link, self.farLink === link else { return }
                    self.farOpen = state != .idle
                    self.syncAwake()
                }
            }
            farLink = link
        }
        farLink?.open()
        return nil
    }

    private func stopFar() {
        farLink?.close()
        farLink = nil
        farOpen = false
        syncAwake()
    }

    private func farChanged() {
        let next = PocketRemoteFar.load()
        guard next != farConfig else { return }
        farConfig = next
        stopFar()
        updateHost()
        context?.changed()
    }

    private func syncAwake() {
        let far = settings.far && farConfig != nil && context != nil
        awake.hold(system: far && (watching || farOpen), display: far && farOpen && streaming)
    }
}

// MARK: - One phone on the local link

/// The phone on the local link, on the link's queue: the welcome, its
/// requests, the stream, and the reasons it stops. Main-thread work (keys,
/// buttons, the question) hops there and answers back here.
final class PocketRemoteHost: @unchecked Sendable {
    private let queue: DispatchQueue
    private var settings = PocketRemoteSettings()
    private var offer = PocketRemoteOffer(buttons: false, trackpad: false, screen: false)
    private var displays: [PocketDisplay] = []
    private var locked = false
    private var phone = "iPhone"
    private var connection: PocketLocalConnection?
    private var screen: PocketRemoteScreen?
    private var request: PocketScreenRequest?
    /// The person said yes on the Mac for this connection.
    private var approved = false
    private var asking = false
    private let pointer = PocketRemotePointer()
    private var heardAt = Date()
    private var idleTimer: DispatchSourceTimer?
    private var refusedAt: [String: Date] = [:]
    private var canPost = false
    private var canPostReadAt = Date.distantPast
    // The focused text field, while the phone watches (`.watchTyping`).
    private let focus = PocketRemoteFocus()
    private var watchingTyping = false
    /// What the phone last heard; nil inside means no field.
    private var sentTyping: PocketTypingFocus??
    private var typingCheck: DispatchWorkItem?
    private var typingAsking = false
    private var typingAgain = false
    /// A click asked: the phone hears a field even if it's the same one,
    /// so clicking into it again raises the keyboard again.
    private var typingClicked = false
    private var typingTimer: DispatchSourceTimer?
    /// The windows last listed for the phone, to stream one alone.
    private var windows: [PocketWindow] = []
    private var pointerTimer: DispatchSourceTimer?
    private var pointerSent: (x: Double, y: Double)?
    private var unlockAskedAt = Date.distantPast

    /// Whether a stream is running, for the island. Called on the queue.
    var onStreaming: (@Sendable (Bool) -> Void)?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func update(settings: PocketRemoteSettings, offer: PocketRemoteOffer, displays: [PocketDisplay],
                locked: Bool, phone: String) {
        queue.async { [self] in
            let changed = self.offer != offer || self.displays != displays
            let lockChanged = self.locked != locked
            self.settings = settings
            self.offer = offer
            self.displays = displays
            self.locked = locked
            self.phone = phone
            if screen != nil {
                if !settings.screen { stopScreen(reason: PocketRemoteText.screenTurnedOff) }
                else if locked { stopScreen(reason: PocketRemoteText.macLocked) }
                else if let request, let plan = plan(for: request), plan != screen?.plan { begin(plan) }
            }
            if changed { welcome() } else if lockChanged { send(.lock(locked)) }
        }
    }

    /// A phone finished the handshake. On the queue, where the server calls it.
    func accept(_ connection: PocketLocalConnection) {
        dispatchPrecondition(condition: .onQueue(queue))
        if self.connection != nil { ended(self.connection) }
        self.connection = connection
        approved = false
        heardAt = Date()
        connection.onControl = { [weak self, weak connection] data in
            guard let self, let connection, self.connection === connection else { return }
            self.receive(data)
        }
        connection.onState = { [weak self, weak connection] state in
            guard case .closed = state, let self else { return }
            self.ended(connection)
        }
        welcome()
        startIdleTimer()
    }

    /// The link is going: the stream stops and the phone is let go.
    func close() {
        queue.async { [self] in
            let connection = self.connection
            ended(connection)
            connection?.close("stopped")
        }
    }

    func stopScreen(reason: String?) {
        queue.async { [self] in stopScreen(reason: reason, tell: true) }
    }

    // MARK: On the queue

    private func ended(_ which: PocketLocalConnection?) {
        guard let which, which === connection else { return }
        if asking { DispatchQueue.main.async { PocketRemoteAsk.cancel() } }
        stopScreen(reason: nil, tell: false)
        pointer.releaseAll()
        DispatchQueue.main.async { PocketRemoteKeyboard.releaseHeld() }
        connection = nil
        approved = false
        idleTimer?.cancel(); idleTimer = nil
        watchTyping(false)
    }

    private func send(_ event: PocketLocalEvent) {
        connection?.send(control: event)
    }

    private func welcome() {
        send(.welcome(offer: offer, displays: displays))
        send(.lock(locked))
    }

    /// A refusal, at most every few seconds for the same line: a trackpad
    /// without Accessibility would otherwise answer every move.
    private func refuse(_ message: String) {
        let now = Date()
        if let last = refusedAt[message], now.timeIntervalSince(last) < 3 { return }
        refusedAt[message] = now
        send(.refused(message))
    }

    /// The phone asked to unlock (it checked Face ID): Face Unlock types its
    /// password, only while the screen is locked and the switch is on.
    private func unlock() {
        guard settings.unlock else { return refuse(PocketRemoteText.unlockOff) }
        guard locked else { return send(.lock(false)) }
        let now = Date()
        guard now.timeIntervalSince(unlockAskedAt) >= PocketRemoteRules.unlockEvery else { return }
        unlockAskedAt = now
        DispatchQueue.main.async { [weak self] in
            PocketRemoteUnlock.run { problem in
                guard let problem else { return }
                self?.queue.async { self?.refuse(problem) }
            }
        }
    }

    private func receive(_ data: Data) {
        guard let request = try? PocketLocalCoding.decode(PocketLocalRequest.self, data) else { return }
        // The phone pings while Remote is open, touched or not: only a real
        // request keeps an idle stream going.
        switch request {
        case .ping, .seen: break
        default: heardAt = Date()
        }
        switch request {
        case .ping:
            send(.pong)
        case .seen(let time):
            screen?.seen(time)
        case .input(let input):
            handle(input)
        case .action(let action):
            guard settings.buttons else { return refuse(PocketRemoteText.buttonsOff) }
            let phone = self.phone
            DispatchQueue.main.async { [weak self] in
                let result = PocketRemoteActions.perform(action, device: phone, locked: RemoteControlService.screenLocked())
                guard !result.ok, let message = result.message else { return }
                self?.queue.async { self?.refuse(message) }
            }
        case .startScreen(let request):
            startScreen(request)
        case .stopScreen:
            stopScreen(reason: nil, tell: true)
        case .keyFrame:
            screen?.requestKeyFrame()
        case .watchTyping(let on):
            watchTyping(on)
        case .listWindows:
            guard settings.screen else { return send(.windows([])) }
            Task { [weak self] in
                let list = await PocketRemoteWindows.list()
                self?.queue.async { [weak self] in
                    self?.windows = list
                    self?.send(.windows(list))
                }
            }
        case .setClipboard(let text):
            guard PocketRemoteRules.acceptsInput(settings, streaming: screen != nil) else { return refuse(PocketRemoteText.trackpadOff) }
            guard !locked else { return refuse(PocketRemoteText.locked) }
            DispatchQueue.main.async { PocketRemoteClipboard.write(text) }
        case .unlock:
            unlock()
        case .getClipboard:
            guard PocketRemoteRules.acceptsInput(settings, streaming: screen != nil) else { return refuse(PocketRemoteText.trackpadOff) }
            guard !locked else { return refuse(PocketRemoteText.locked) }
            DispatchQueue.main.async { [weak self] in
                let reading = PocketRemoteClipboard.read()
                self?.queue.async { [weak self] in
                    switch reading {
                    case .text(let text): self?.send(.clipboard(text))
                    case .none: self?.send(.clipboard(nil))
                    case .concealed: self?.refuse(PocketRemoteText.clipboardConcealed)
                    }
                }
            }
        }
    }

    /// What's shared now, in global points from the top left: the window
    /// where it is now, else the display.
    private func sharedBounds() -> CGRect? {
        guard let plan = screen?.plan else { return nil }
        if let window = plan.window { return PocketRemoteWindows.frame(window.id) }
        return CGDisplayBounds(plan.display.id)
    }

    /// Says where the pointer is while the screen is shared, when it moves.
    private func startPointerTimer() {
        pointerTimer?.cancel()
        pointerSent = nil
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 1.0 / 15, leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self, let bounds = self.sharedBounds(), let location = CGEvent(source: nil)?.location,
                  let at = PocketRect.normalized(x: location.x, y: location.y, width: 0, height: 0,
                                                 inDisplayX: bounds.minX, y: bounds.minY,
                                                 width: bounds.width, height: bounds.height) else { return }
            let next = (x: at.x, y: at.y)
            guard PocketRemoteRules.pointerMoved(from: self.pointerSent, to: next) else { return }
            self.pointerSent = next
            self.send(.pointer(x: next.x, y: next.y))
        }
        timer.resume()
        pointerTimer = timer
    }

    private func announce(_ plan: PocketRemoteScreen.Plan) {
        if let window = plan.window {
            send(.windowScreen(window: window, width: plan.width, height: plan.height))
        } else {
            send(.screen(display: plan.display, width: plan.width, height: plan.height))
        }
    }

    private var mayPost: Bool {
        if Date().timeIntervalSince(canPostReadAt) > 2 {
            canPost = PocketRemoteAccess.canPost
            canPostReadAt = Date()
        }
        return canPost
    }

    private func handle(_ input: PocketRemoteInput) {
        guard PocketRemoteRules.acceptsInput(settings, streaming: screen != nil) else {
            return refuse(PocketRemoteText.trackpadOff)
        }
        guard !locked else { return refuse(PocketRemoteText.locked) }
        guard mayPost else { return refuse(PocketRemoteText.needsAccessibility) }
        switch input {
        case .click, .button(_, down: false):
            // A click may have focused a field.
            typingClicked = true
            scheduleTypingCheck(after: 0.15)
        case .key, .text:
            // Typing moves the caret.
            scheduleTypingCheck(after: 0.15)
        default:
            break
        }
        switch input {
        case .move(let dx, let dy):
            pointer.move(dx: dx, dy: dy)
        case .point(let x, let y):
            guard let bounds = sharedBounds(), let point = PocketRemoteGeometry.point(x: x, y: y, in: bounds) else {
                return refuse(PocketRemoteText.notSharing)
            }
            pointer.moveTo(point)
        case .button(let which, let down):
            pointer.button(which, down: down)
        case .click(let which, let count):
            pointer.click(which, count: count)
        case .scroll(let dx, let dy, let phase):
            pointer.scroll(dx: dx, dy: dy, phase: phase)
        case .key(let press):
            onMain { PocketRemoteKeyboard.press(press) }
        case .text(let text):
            onMain { PocketRemoteKeyboard.type(text) }
        case .magnify:
            // No public event pinches: an app that zooms still takes ⌘+ and
            // ⌘− from the keyboard row. Ignored, quietly.
            break
        case .hold(let key, let down):
            onMain { PocketRemoteKeyboard.hold(key, down: down) }
        case .holdModifier(let modifiers, let down):
            onMain { PocketRemoteKeyboard.holdModifier(modifiers, down: down); return nil }
        }
    }

    /// Runs on the main thread and refuses with its line, if any.
    private func onMain(_ body: @escaping () -> String?) {
        DispatchQueue.main.async { [weak self] in
            guard let message = body() else { return }
            self?.queue.async { self?.refuse(message) }
        }
    }

    // MARK: The focused text field

    private func watchTyping(_ on: Bool) {
        guard on != watchingTyping else { return }
        watchingTyping = on
        sentTyping = nil
        typingClicked = false
        typingCheck?.cancel(); typingCheck = nil
        typingTimer?.cancel(); typingTimer = nil
        guard on else { return focus.release() }
        scheduleTypingCheck(after: 0)
        // Now and then too, for a field focused some other way, while the
        // phone has been used lately.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self, Date().timeIntervalSince(self.heardAt) < PocketRemoteFocusRules.watchAfterInput else { return }
            self.checkTyping()
        }
        timer.resume()
        typingTimer = timer
    }

    private func scheduleTypingCheck(after delay: TimeInterval) {
        guard watchingTyping else { return }
        typingCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkTyping() }
        typingCheck = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// One question at a time; one asked meanwhile runs after it.
    private func checkTyping() {
        guard watchingTyping, connection != nil, !locked else { return }
        guard !typingAsking else { typingAgain = true; return }
        typingAsking = true
        focus.check { [weak self] found in
            guard let self else { return }
            self.queue.async { self.typingFound(found) }
        }
    }

    private func typingFound(_ found: PocketRemoteFocus.Found?) {
        typingAsking = false
        if typingAgain {
            typingAgain = false
            return checkTyping()
        }
        guard watchingTyping else { return }
        let next = found.map { found in
            PocketTypingFocus(secure: found.secure, caret: found.caret.flatMap { caret -> PocketRect? in
                guard let bounds = sharedBounds() else { return nil }
                return PocketRect.normalized(x: caret.minX, y: caret.minY, width: caret.width, height: caret.height,
                                             inDisplayX: bounds.minX, y: bounds.minY,
                                             width: bounds.width, height: bounds.height)
            })
        }
        let clicked = typingClicked
        typingClicked = false
        if case .some(let sent) = sentTyping, sent == next, !(clicked && next != nil) { return }
        sentTyping = .some(next)
        send(.typing(next))
    }

    // MARK: The screen

    private func plan(for request: PocketScreenRequest) -> PocketRemoteScreen.Plan? {
        guard let stream = PocketRemoteRules.stream(for: request, settings: settings, displays: displays) else { return nil }
        let far = connection?.far ?? false
        guard let id = request.window else {
            return .make(display: stream.display, quality: stream.quality, fps: stream.fps, audio: request.wantsAudio, far: far)
        }
        guard let window = windows.first(where: { $0.id == id }) else { return nil }
        // The display the window is on, for how many pixels a point holds.
        let frame = PocketRemoteWindows.frame(id)
        let display = frame.flatMap { frame in
            displays.first { CGDisplayBounds($0.id).contains(CGPoint(x: frame.midX, y: frame.midY)) }
        } ?? stream.display
        return .make(display: display, window: window, quality: stream.quality, fps: stream.fps, audio: request.wantsAudio,
                     far: far)
    }

    private func startScreen(_ request: PocketScreenRequest) {
        guard settings.screen else { return send(.screenStopped(reason: PocketRemoteText.screenOff)) }
        guard !locked else { return send(.screenStopped(reason: PocketRemoteText.locked)) }
        guard let plan = plan(for: request) else {
            return send(.screenStopped(reason: request.window != nil ? PocketRemoteText.windowGone : PocketRemoteText.noDisplay))
        }
        self.request = request
        if let screen, screen.plan == plan {
            announce(plan)
            screen.requestKeyFrame()
            return
        }
        guard !settings.askFirst || approved else { return ask() }
        begin(plan)
    }

    private func ask() {
        guard !asking else { return }
        asking = true
        let phone = self.phone
        let asked = connection
        DispatchQueue.main.async { [weak self] in
            PocketRemoteAsk.ask(phone: phone) { yes in
                self?.queue.async {
                    guard let self else { return }
                    self.asking = false
                    guard let asked, asked === self.connection else { return }
                    guard yes else { return self.send(.screenStopped(reason: PocketRemoteText.declined)) }
                    self.approved = true
                    if let request = self.request { self.startScreen(request) }
                }
            }
        }
    }

    private func begin(_ plan: PocketRemoteScreen.Plan) {
        guard let connection else { return }
        screen?.stop()
        let screen = PocketRemoteScreen(connection: connection, plan: plan)
        self.screen = screen
        heardAt = Date()
        screen.onEnded = { [weak self, weak screen] message in
            guard let self, let screen, self.screen === screen else { return }
            self.stopScreen(reason: message, tell: true)
        }
        if plan.far { DispatchQueue.main.async { PocketRemoteAwake.wakeDisplay() } }
        // Its size first, so the phone is ready for the first frame.
        announce(plan)
        if let window = plan.window { DispatchQueue.main.async { PocketRemoteWindows.bringForward(window.id) } }
        startPointerTimer()
        screen.start { [weak self, weak screen] message in
            guard let self, let screen, self.screen === screen else { return }
            if let message { return self.stopScreen(reason: message, tell: true) }
            self.onStreaming?(true)
        }
    }

    private func stopScreen(reason: String?, tell: Bool) {
        guard let screen else { return }
        screen.stop()
        self.screen = nil
        pointerTimer?.cancel(); pointerTimer = nil
        if tell { send(.screenStopped(reason: reason)) }
        onStreaming?(false)
    }

    /// Stops a stream nobody has touched for the chosen while.
    private func startIdleTimer() {
        idleTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 15, repeating: 15, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in
            guard let self, self.screen != nil,
                  let timeout = PocketRemoteRules.idleTimeout(minutes: self.settings.idleMinutes),
                  Date().timeIntervalSince(self.heardAt) >= timeout else { return }
            self.stopScreen(reason: PocketRemoteText.idle(minutes: self.settings.idleMinutes), tell: true)
        }
        timer.resume()
        idleTimer = timer
    }
}

// MARK: - Displays

enum PocketRemoteDisplays {
    /// The displays as the phone sees them: id, name and size in points.
    static func current() -> [PocketDisplay] {
        let main = CGMainDisplayID()
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let id = CGDirectDisplayID(number.uint32Value)
            return PocketDisplay(id: id, name: String(screen.localizedName.prefix(60)),
                                 width: screen.frame.width, height: screen.frame.height, main: id == main)
        }
    }
}

// MARK: - The island

/// Whether the island shows that the phone sees the screen. Main thread.
final class PocketRemoteViewing: ObservableObject {
    static let shared = PocketRemoteViewing()

    @Published private(set) var isShown = false

    private init() {}

    func set(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
    }
}

// MARK: - Asking first

/// "Share this screen with Faiz's iPhone?", when the person wants to be
/// asked. Left unanswered for half a minute, it declines.
enum PocketRemoteAsk {
    static let wait: TimeInterval = 30

    static func ask(phone: String, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Share this screen with \(phone)?"
        alert.informativeText = "Pocket Remote asks to see and control this Mac. The island shows while it does, "
            + "and it stops when you close Remote on the phone."
        alert.addButton(withTitle: "Share Screen")
        alert.addButton(withTitle: "Don't Share")
        NSApp.activate()
        let timer = Timer(timeInterval: wait, repeats: false) { _ in cancel() }
        RunLoop.main.add(timer, forMode: .modalPanel)
        isAsking = true
        let response = alert.runModal()
        isAsking = false
        timer.invalidate()
        completion(response == .alertFirstButtonReturn)
    }

    /// Main thread only.
    private static var isAsking = false

    /// Takes the question away (the phone left, or no answer came): a no.
    static func cancel() {
        if isAsking { NSApp.abortModal() }
    }
}
