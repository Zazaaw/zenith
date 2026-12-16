// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Network
import Observation
import PocketKit
import QuartzCore
import UIKit

/// The Remote tab's link to the Mac, kept beside the model.
///
/// The trackpad, the keyboard and the screen go over the local link
/// (`PocketLocalClient`), which runs only while the Remote tab is on screen,
/// the app is in front and the Mac offers a mode that needs it. Buttons take
/// the local link when it is ready and the relay otherwise.
///
/// Away from the Mac's network, and when Zenith offers its internet relay,
/// the person may connect through that instead (`connectFar`): Face ID
/// first, then the same messages over `PocketFarLink`. The search for the
/// local link goes on meanwhile, and takes over when it finds the Mac.
///
/// Pointer moves, scrolls and pinches are summed and sent at most once a
/// display frame, so a 120 Hz finger doesn't flood the link; anything
/// discrete (a click, a key) first sends what was summed, so the Mac sees
/// everything in the order it happened. The glide after a scroll is drawn
/// here too, a frame at a time.
@MainActor
@Observable
final class RemoteSession {
    static let shared = RemoteSession()

    enum Link: Equatable {
        /// Not wanted: the tab is away, the app is behind, or the Mac offers
        /// nothing that needs the local link.
        case off
        case searching
        case connecting
        case ready
        /// Searched a while without finding the Mac: another network, or
        /// Local Network access turned off. The search goes on.
        case unavailable
    }

    enum Screen: Equatable {
        case idle
        /// Asked for; the Mac hasn't said which display yet.
        case starting
        /// `name`: the display's, or the window's ("Safari — Apple").
        case streaming(name: String, width: Int, height: Int)
        case stopped(String?)
    }

    /// The way through the internet relay.
    enum Far: Equatable {
        case off
        /// Face ID, then reaching the relay and waiting for the Mac there.
        case connecting
        /// The Mac didn't come; the person may try again.
        case failed
    }

    /// Searching longer than this reads as another network; sooner when
    /// there is another way to offer.
    static let unavailableAfter: Duration = .seconds(8)
    static let unavailableAfterWithFar: Duration = .seconds(3)
    /// The Mac is asked to the relay again this often, until it comes.
    static let farAskEvery: Duration = .seconds(8)
    static let farAsks = 4
    /// Face ID is good for coming back this soon after the link was last used.
    static let farGrace: TimeInterval = 10 * 60
    /// Over the relay, summed input goes at most this often (seconds).
    static let farFlushEvery: CFTimeInterval = 1.0 / 30
    static let pingEvery: Duration = .seconds(5)
    /// The glide after a scroll slows like an iOS list: per millisecond.
    static let glideDecay = 0.998
    /// Below this (points a second) the glide stops.
    static let glideStop = 18.0

    private(set) var link: Link = .off
    private(set) var far: Far = .off
    /// The link that's ready goes through the internet relay.
    private(set) var overInternet = false
    /// What the Mac said in its welcome over the local link.
    private(set) var welcome: PocketRemoteOffer?
    private(set) var displays: [PocketDisplay] = []
    /// The Mac's screen is locked, as it says over the local link.
    private(set) var macLocked = false
    /// Face ID passed and the Mac is typing the password.
    private(set) var unlocking = false
    private var unlockTimeout: Task<Void, Never>?
    private(set) var screen: Screen = .idle
    /// The last ping's round trip, in milliseconds.
    private(set) var latency: Int?
    /// Modifiers armed on the keyboard row; they go with the next key or
    /// character, then let go.
    var armed: PocketModifiers = []
    /// What was typed lately, for the keyboard page's echo.
    private(set) var typed = ""
    /// The screen is shown full screen: the tab under it keeps the link
    /// and the stream even though SwiftUI says it disappeared.
    var fullScreen = false
    /// The iOS keyboard is up (or wanted up) over whichever Remote view
    /// is in front; its `KeyCatcher` follows this.
    private(set) var keyboardUp = false
    /// The text field focused on the Mac, while the phone watches.
    private(set) var typingFocus: PocketTypingFocus?
    /// The windows the Mac last listed, to stream one alone.
    private(set) var windows: [PocketWindow] = []
    /// Asked for the windows and waiting.
    private(set) var listingWindows = false
    /// Speaking into the Mac: what's heard is typed there when it ends.
    let dictation = Dictation()
    /// The phone is moving the pointer through the air.
    private(set) var airMouse = false
    @ObservationIgnored private let sound = RemoteSound()
    /// Keys the gamepad holds down on the Mac now.
    @ObservationIgnored private var heldKeys: Set<PocketRemoteKey> = []
    @ObservationIgnored private var heldModifiers: PocketModifiers = []
    @ObservationIgnored private let air = RemoteAirMouse()
    /// The keyboard rose because a field took the focus, so it goes when
    /// the focus leaves; one the person raised stays.
    @ObservationIgnored private var keyboardAuto = false
    /// When the phone last clicked: a field reported soon after was clicked into.
    @ObservationIgnored private var clickedAt = Date.distantPast
    /// The first word on the focus after connecting only says where things
    /// stand; it raises nothing unless a click asked.
    @ObservationIgnored private var heardTyping = false

    @ObservationIgnored private weak var model: PocketModel?
    @ObservationIgnored private var pairing: PocketPairing?
    @ObservationIgnored private var client: PocketLocalClient?
    @ObservationIgnored private var farLink: PocketFarLink?
    @ObservationIgnored private var farAsking: Task<Void, Never>?
    /// When the relay was last in use after Face ID; nil asks again.
    @ObservationIgnored private var farUsedAt: Date?
    @ObservationIgnored private var flushedAt: CFTimeInterval = 0
    @ObservationIgnored private var connection: PocketLocalConnection?
    @ObservationIgnored private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.remote", qos: .userInteractive)
    @ObservationIgnored private var unavailableTimer: Task<Void, Never>?
    @ObservationIgnored private var pinger: Task<Void, Never>?
    @ObservationIgnored private var pingSentAt: Date?
    @ObservationIgnored private var screenWanted: PocketScreenRequest?
    @ObservationIgnored private var decoders: [WeakDecoder] = []
    @ObservationIgnored private var keyFrameAskedAt: Date?

    // Summed input, sent on the next display frame.
    @ObservationIgnored private var pendingPoint: (x: Double, y: Double)?
    @ObservationIgnored private var pendingMove: (dx: Double, dy: Double) = (0, 0)
    @ObservationIgnored private var pendingScroll: (dx: Double, dy: Double, phase: PocketScrollPhase)?
    @ObservationIgnored private var pendingMagnify = 1.0
    @ObservationIgnored private var glide: (vx: Double, vy: Double)?
    @ObservationIgnored private var idleFrames = 0
    @ObservationIgnored private lazy var ticker = DisplayTicker { [weak self] dt in self?.tick(dt) }

    // MARK: Lifecycle

    /// The Remote tab calls this whenever what decides the link changes:
    /// it shows or hides, the app comes or goes, the Mac's offer moves.
    func sync(model: PocketModel, visible: Bool, active: Bool) {
        self.model = model
        if model.pairing != pairing {
            stopLink()
            farUsedAt = nil
            pairing = model.pairing
            welcome = nil
            displays = []
        }
        let wanted = visible && active && pairing != nil && (model.state?.remote?.wantsLocal ?? false)
        if wanted { startLink() } else { stopLink() }
    }

    private func startLink() {
        if PocketDemo.isOn {
            link = .ready
            latency = 4
            macLocked = PocketDemo.locked
            return
        }
        guard client == nil, let pairing else { return }
        let client = PocketLocalClient(pairing: pairing, queue: queue)
        let id = ObjectIdentifier(client)
        self.client = client
        client.onState = { [weak self] state in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.clientChanged(state, client: id) } }
        }
        client.onConnection = { [weak self] connection in
            self?.listen(to: connection)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.connected(connection, from: id) } }
        }
        link = .searching
        armUnavailable()
        client.start()
        // Back soon after using the relay: straight on, no second Face ID.
        if let farUsedAt, Date().timeIntervalSince(farUsedAt) < Self.farGrace, farOffer != nil { startFar() }
    }

    /// On the link's queue, before any frame after the handshake is read.
    nonisolated private func listen(to connection: PocketLocalConnection) {
        connection.onControl = { [weak self, weak connection] data in
            guard let connection, let event = try? PocketLocalCoding.decode(PocketLocalEvent.self, data) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(event, on: connection) } }
        }
        connection.onVideo = { [weak self, weak connection] data in
            guard let connection, let packet = try? PocketVideoPacket(decoding: data) else { return }
            // Said here, as it arrives: the Mac paces the picture by it.
            if connection.far, case .frame(_, let time, _) = packet {
                connection.send(control: PocketLocalRequest.seen(time))
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(packet, on: connection) } }
        }
        // Played right here on the link's queue, never waiting for the main thread.
        connection.onAudio = { [sound] data in
            guard let packet = try? PocketAudioPacket(decoding: data) else { return }
            sound.play(packet)
        }
    }

    // MARK: The internet relay

    /// The relay Zenith offers, while the Mac can be heard at all.
    private var farOffer: PocketFarConfig? {
        guard let offer = model?.state?.remote, offer.wantsLocal else { return nil }
        return offer.far
    }

    var canConnectFar: Bool { farOffer != nil }

    /// Face ID, then the relay.
    func connectFar() {
        guard far != .connecting, !isReady, farOffer != nil else { return }
        far = .connecting
        Task { @MainActor [weak self] in
            let outcome = await OwnerCheck.confirm(reason: "Connect to your Mac over the internet.")
            guard let self, self.far == .connecting else { return }
            switch outcome {
            case .passed:
                // Face ID puts the app behind for a moment; the link is back by now or will be.
                self.farUsedAt = Date()
                if self.client != nil { self.startFar() }
            case .cancelled:
                self.far = .off
            case .unavailable:
                self.far = .off
                self.model?.show("Set a passcode on this iPhone to reach your Mac from elsewhere.", ok: false)
            }
        }
    }

    private func startFar() {
        guard farLink == nil, !isReady, let pairing, let farOffer else { return }
        let link = PocketFarLink(config: farOffer, pairing: pairing, me: .phone, queue: queue)
        let id = ObjectIdentifier(link)
        farLink = link
        far = .connecting
        link.onState = { [weak self] state in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.farChanged(state, link: id) } }
        }
        link.onConnection = { [weak self] connection in
            self?.listen(to: connection)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.connected(connection, from: id) } }
        }
        link.open()
        askToRelay()
    }

    private func farChanged(_ state: PocketFarLink.State, link id: ObjectIdentifier) {
        guard let farLink, ObjectIdentifier(farLink) == id, state != .ready, overInternet else { return }
        // It was up and went: a network change, or the Mac. It dials again by itself.
        dropConnection()
        link = .unavailable
        far = .connecting
        askToRelay()
    }

    /// Asks the Mac, through the state's relay, to come to the internet one.
    private func askToRelay() {
        farAsking?.cancel()
        farAsking = Task { [weak self] in
            for _ in 0..<Self.farAsks {
                guard !Task.isCancelled, let self, self.far == .connecting else { return }
                _ = self.model?.send(.remoteFar)
                try? await Task.sleep(for: Self.farAskEvery)
            }
            guard !Task.isCancelled, let self, self.far == .connecting else { return }
            self.stopFar()
            self.far = .failed
        }
    }

    private func stopFar() {
        farAsking?.cancel(); farAsking = nil
        farLink?.close()
        farLink = nil
        if far == .connecting, !overInternet { far = .off }
        if overInternet {
            dropConnection()
            far = .off
        }
    }

    private func stopLink() {
        guard client != nil || link != .off else { return }
        if overInternet { farUsedAt = Date() }
        // Face ID's own sheet can hide the app for a moment: its answer still counts.
        let asking = far == .connecting && farLink == nil
        stopFar()
        far = asking ? .connecting : .off
        client?.stop()
        client = nil
        dropConnection()
        unavailableTimer?.cancel(); unavailableTimer = nil
        link = .off
        latency = nil
        if screenWanted != nil { screen = .starting }
    }

    private func clientChanged(_ state: PocketLocalClient.State, client id: ObjectIdentifier) {
        guard let client, ObjectIdentifier(client) == id else { return }
        // The relay carries the link; the search only looks for a better one.
        guard !overInternet else { return }
        switch state {
        case .searching:
            if connection != nil { dropConnection() }
            if link != .unavailable {
                link = .searching
                armUnavailable()
            }
        case .connecting:
            if link != .ready { link = .connecting }
        case .ready:
            break // `connected` follows with the connection.
        }
    }

    private func connected(_ connection: PocketLocalConnection, from id: ObjectIdentifier) {
        // A client stopped since closes its own connection.
        if connection.far {
            guard let farLink, ObjectIdentifier(farLink) == id, !isReady else { return }
            farAsking?.cancel(); farAsking = nil
            far = .off
            farUsedAt = Date()
        } else {
            guard let client, ObjectIdentifier(client) == id else { return }
            // The Mac is on this network after all: no need for the relay.
            stopFar()
        }
        self.connection = connection
        overInternet = connection.far
        unavailableTimer?.cancel(); unavailableTimer = nil
        link = .ready
        ping()
        pinger?.cancel()
        pinger = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pingEvery)
                guard !Task.isCancelled, let self else { return }
                self.ping()
            }
        }
        if let screenWanted {
            screen = .starting
            send(.startScreen(screenWanted))
        }
        heardTyping = false
        send(.watchTyping(Self.autoKeyboard))
    }

    private func dropConnection() {
        connection = nil
        overInternet = false
        heldKeys.removeAll()
        heldModifiers = []
        typingFocus = nil
        listingWindows = false
        macLocked = false
        finishUnlocking()
        sound.stop()
        stopAirMouse()
        if keyboardAuto { keyboardUp = false; keyboardAuto = false }
        pinger?.cancel(); pinger = nil
        pingSentAt = nil
        clearPending()
        if screenWanted != nil { screen = .starting }
    }

    private func armUnavailable() {
        unavailableTimer?.cancel()
        unavailableTimer = Task { [weak self] in
            try? await Task.sleep(for: self?.farOffer == nil ? Self.unavailableAfter : Self.unavailableAfterWithFar)
            guard !Task.isCancelled, let self, self.link == .searching || self.link == .connecting else { return }
            self.link = .unavailable
        }
    }

    private func ping() {
        pingSentAt = Date()
        send(.ping)
    }

    // MARK: From the Mac

    private func received(_ event: PocketLocalEvent, on from: PocketLocalConnection) {
        guard from === connection else { return }
        switch event {
        case .welcome(let offer, let displays):
            welcome = offer
            self.displays = displays
        case .screen(let display, let width, let height):
            guard screenWanted != nil else { return }
            screen = .streaming(name: display.name, width: width, height: height)
        case .windowScreen(let window, let width, let height):
            guard screenWanted != nil else { return }
            screen = .streaming(name: window.name, width: width, height: height)
        case .screenStopped(let reason):
            screenWanted = nil
            screen = .stopped(reason)
            sound.stop()
        case .windows(let list):
            windows = list
            listingWindows = false
        case .clipboard(let text):
            guard let text else {
                model?.show("Your Mac's clipboard has no text.", ok: false)
                return
            }
            UIPasteboard.general.string = text
            Haptics.success()
            model?.show("Copied from your Mac.", ok: true)
        case .pointer(let x, let y):
            decoders.removeAll { $0.value == nil }
            decoders.last?.value?.onPointer?(CGPoint(x: x, y: y))
        case .refused(let line):
            finishUnlocking()
            model?.show(line, ok: false)
        case .lock(let locked):
            macLocked = locked
            if !locked, unlocking {
                finishUnlocking()
                Haptics.success()
            }
        case .pong:
            if let sent = pingSentAt { latency = max(1, Int(Date().timeIntervalSince(sent) * 1000)) }
            pingSentAt = nil
        case .typing(let focus):
            typingFocused(focus)
        }
    }

    private func typingFocused(_ focus: PocketTypingFocus?) {
        let was = typingFocus
        let first = !heardTyping
        heardTyping = true
        typingFocus = focus
        guard Self.autoKeyboard else { return }
        let clicked = Date().timeIntervalSince(clickedAt) < 1.5
        if focus != nil, !keyboardUp, clicked || (was == nil && !first) {
            keyboardUp = true
            keyboardAuto = true
        } else if focus == nil, was != nil, keyboardAuto {
            keyboardUp = false
            keyboardAuto = false
        }
    }

    private func received(_ packet: PocketVideoPacket, on from: PocketLocalConnection) {
        guard from === connection, screenWanted != nil else { return }
        decoders.removeAll { $0.value == nil }
        decoders.last?.value?.show(packet)
    }

    // MARK: Sending

    var isReady: Bool { link == .ready && (connection != nil || PocketDemo.isOn) }

    private func send(_ request: PocketLocalRequest) {
        guard let connection else { return }
        queue.async { connection.send(control: request) }
    }

    /// A Buttons press: over the local link when it's up, else the relay
    /// (which says so if the Mac can't be reached).
    func press(_ action: PocketRemoteAction) {
        if isReady {
            flush()
            send(.action(action))
        } else {
            model?.send(.remote(action))
        }
    }

    /// Anything that isn't summed: a click, a button, a key, text.
    func input(_ input: PocketRemoteInput) {
        guard isReady else { return }
        switch input {
        case .click, .button(_, down: false): clickedAt = Date()
        default: break
        }
        flush()
        send(.input(input))
    }

    /// Pointer travel in Mac points, speed already applied.
    func move(dx: Double, dy: Double) {
        guard isReady, dx != 0 || dy != 0 else { return }
        pendingMove.dx += dx
        pendingMove.dy += dy
        wake()
    }

    /// The pointer at a point of the shared display, 0…1; only the newest
    /// point of a frame is sent.
    func point(x: Double, y: Double) {
        guard isReady else { return }
        if pendingMove != (0, 0) || pendingScroll != nil { flush() }
        pendingPoint = (min(1, max(0, x)), min(1, max(0, y)))
        wake()
    }

    /// `.changed` and `.momentum` are summed; the other phases go at once.
    func scroll(dx: Double, dy: Double, phase: PocketScrollPhase) {
        guard isReady else { return }
        switch phase {
        case .changed, .momentum:
            if let pending = pendingScroll, pending.phase == phase {
                pendingScroll = (pending.dx + dx, pending.dy + dy, phase)
            } else {
                flush()
                pendingScroll = (dx, dy, phase)
            }
            wake()
        case .began, .ended, .momentumEnded:
            flush()
            send(.input(.scroll(dx: dx, dy: dy, phase: phase)))
        }
    }

    /// A pinch step, as the ratio since the last one.
    func magnify(_ ratio: Double) {
        guard isReady, ratio.isFinite, ratio > 0 else { return }
        pendingMagnify *= ratio
        wake()
    }

    /// Fingers left the glass mid-scroll at this speed (points a second,
    /// already signed for the Mac): the content glides on and slows.
    func startGlide(vx: Double, vy: Double) {
        guard isReady, hypot(vx, vy) > Self.glideStop * 4 else { return }
        glide = (vx, vy)
        wake()
    }

    /// A finger landed: the glide stops where it is.
    func stopGlide() {
        guard glide != nil else { return }
        glide = nil
        scroll(dx: 0, dy: 0, phase: .momentumEnded)
    }

    // MARK: Keyboard

    /// A key from the keyboard row, with whatever modifiers are armed.
    func key(_ key: PocketRemoteKey) {
        input(.key(PocketRemoteKeyPress(key, armed)))
        armed = []
    }

    /// Text from the iOS keyboard. Armed modifiers turn the first character
    /// into a shortcut (⌘ then c is ⌘C); return and tab go as keys.
    func type(_ text: String) {
        guard isReady, !text.isEmpty else { return }
        var rest = Substring(text)
        if !armed.isEmpty, let first = rest.first {
            rest = rest.dropFirst()
            let key: PocketRemoteKey = first == "\n" ? .return : first == "\t" ? .tab : first == " " ? .space
                : .character(String(first).lowercased())
            self.key(key)
        }
        var chunk = ""
        func sendChunk() {
            guard !chunk.isEmpty else { return }
            input(.text(chunk))
            chunk = ""
        }
        for character in rest {
            switch character {
            case "\n", "\r\n": sendChunk(); input(.key(PocketRemoteKeyPress(.return)))
            case "\t": sendChunk(); input(.key(PocketRemoteKeyPress(.tab)))
            default: chunk.append(character)
            }
        }
        sendChunk()
        echo(String(rest))
    }

    func deleteBackward() {
        key(.delete)
        if !typed.isEmpty { typed.removeLast() }
    }

    func clearEcho() { typed = "" }

    /// The person raised or lowered the keyboard: it stays as they left it
    /// until a field on the Mac takes or leaves the focus again.
    func showKeyboard(_ up: Bool) {
        keyboardAuto = false
        guard up != keyboardUp else { return }
        keyboardUp = up
    }

    /// The keyboard went down on its own (iOS took it away).
    func keyboardDismissed() {
        keyboardAuto = false
        keyboardUp = false
    }

    /// Whether a field focused on the Mac raises the keyboard (Settings).
    static var autoKeyboard: Bool {
        UserDefaults.standard.object(forKey: RemotePrefs.autoKeyboard) as? Bool ?? true
    }

    /// Settings turned the automatic keyboard on or off.
    func autoKeyboardChanged() {
        if !Self.autoKeyboard { typingFocus = nil; keyboardAuto = false }
        send(.watchTyping(Self.autoKeyboard))
    }

    private func echo(_ text: String) {
        // A password typed into the Mac isn't shown on the phone.
        guard typingFocus?.secure != true else { return }
        typed = String((typed + text.replacingOccurrences(of: "\n", with: "↩")).suffix(80))
    }

    // MARK: Screen

    func startScreen(_ request: PocketScreenRequest) {
        guard request != screenWanted || !isStreaming else { return }
        screenWanted = request
        screen = .starting
        if isReady { send(.startScreen(request)) }
    }

    func stopScreen() {
        guard screenWanted != nil else { return }
        screenWanted = nil
        screen = .idle
        sound.stop()
        send(.stopScreen)
    }

    /// Asks the Mac which windows it could stream alone.
    func listWindows() {
        guard isReady else { return }
        listingWindows = true
        send(.listWindows)
    }

    // MARK: Clipboard

    /// The phone's clipboard text onto the Mac's (iOS asks once whether
    /// Pocket may paste).
    func sendClipboard() {
        guard isReady else { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            Haptics.failure()
            model?.show("This iPhone's clipboard has no text.", ok: false)
            return
        }
        guard text.utf8.count <= pocketClipboardLimit else {
            Haptics.failure()
            model?.show("That's too much text for your Mac's clipboard.", ok: false)
            return
        }
        send(.setClipboard(text))
        Haptics.success()
        model?.show("On your Mac's clipboard.", ok: true)
    }

    /// The Mac's clipboard text onto the phone's.
    func fetchClipboard() {
        guard isReady else { return }
        send(.getClipboard)
    }

    // MARK: Dictation

    /// Starts listening, or stops early; what was heard is typed on the Mac
    /// once listening ends.
    func toggleDictation() {
        if dictation.listening {
            dictation.stop()
            return
        }
        guard isReady else { return }
        // The microphone takes the audio session from the Mac's sound.
        sound.stop()
        Task { [weak self] in
            guard let self else { return }
            await self.dictation.start()
            if let problem = self.dictation.problem {
                self.model?.show(problem, ok: false)
                return
            }
            while self.dictation.listening { try? await Task.sleep(for: .milliseconds(100)) }
            let heard = self.dictation.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty else { return }
            self.type(heard)
        }
    }

    // MARK: Gamepad

    /// A key held down on the Mac or let go, as games read it.
    func hold(_ key: PocketRemoteKey, down: Bool) {
        guard isReady else { return }
        if down { guard heldKeys.insert(key).inserted else { return } } else { guard heldKeys.remove(key) != nil else { return } }
        input(.hold(key, down: down))
    }

    func holdModifier(_ modifier: PocketModifiers, down: Bool) {
        guard isReady else { return }
        if down { guard !heldModifiers.contains(modifier) else { return }; heldModifiers.insert(modifier) }
        else { guard heldModifiers.contains(modifier) else { return }; heldModifiers.remove(modifier) }
        input(.holdModifier(modifier, down: down))
    }

    /// Lets go of everything the gamepad holds (the Mac does too when the
    /// link goes).
    func releaseHeld() {
        for key in heldKeys { input(.hold(key, down: false)) }
        if !heldModifiers.isEmpty { input(.holdModifier(heldModifiers, down: false)) }
        heldKeys.removeAll()
        heldModifiers = []
    }

    // MARK: Waking the Mac

    /// Sends Wake-on-LAN magic packets straight to the Mac's addresses on
    /// this network, a few times. It wakes a Mac set to wake for network
    /// access; the relay hears it back once it's up.
    func wakeMac() {
        guard let target = model?.state?.remote?.wake, let packet = target.magicPacket, !target.addresses.isEmpty else {
            model?.show("Pocket doesn't know how to wake this Mac yet. Open Zenith once with Remote's buttons on.", ok: false)
            return
        }
        Haptics.press()
        for address in target.addresses {
            for port: UInt16 in [9, 7] {
                guard let endpointPort = NWEndpoint.Port(rawValue: port) else { continue }
                let connection = NWConnection(host: NWEndpoint.Host(address), port: endpointPort, using: .udp)
                connection.start(queue: queue)
                for attempt in 0..<3 {
                    queue.asyncAfter(deadline: .now() + .milliseconds(150 * attempt)) {
                        connection.send(content: packet, completion: .contentProcessed { _ in })
                    }
                }
                queue.asyncAfter(deadline: .now() + 2) { connection.cancel() }
            }
        }
        model?.show("Sent a wake-up to your Mac.", ok: true)
    }

    // MARK: Unlocking

    /// Face ID here, then the Mac types Face Unlock's password into its
    /// lock screen: over the local link when it's up, else the relay.
    /// `model` for a caller outside the Remote tab (Home), which may come
    /// before the tab ever synced.
    func unlockMac(using model: PocketModel? = nil) {
        if let model { self.model = model }
        guard isReady ? macLocked : model?.state?.locked == true, !unlocking else { return }
        unlocking = true
        if PocketDemo.isOn {
            // The made-up Mac opens without a face to check.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                Haptics.press()
                self?.macLocked = false
                self?.unlocking = false
                _ = self?.model?.send(.unlockMac)
            }
            return
        }
        Task { @MainActor [weak self] in
            let outcome = await OwnerCheck.confirm(reason: "Unlock your Mac.")
            guard let self else { return }
            switch outcome {
            case .passed:
                Haptics.press()
                guard self.isReady else {
                    // The relay answers with a toast either way.
                    self.model?.send(.unlockMac)
                    return self.finishUnlocking()
                }
                guard self.macLocked else { return self.finishUnlocking() }
                self.send(.unlock)
                self.unlockTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled, let self, self.unlocking else { return }
                    self.finishUnlocking()
                    self.model?.show("Your Mac didn't unlock. Try again, or unlock it by hand.", ok: false)
                }
            case .cancelled:
                self.finishUnlocking()
            case .unavailable:
                self.finishUnlocking()
                self.model?.show("Set a passcode on this iPhone to unlock your Mac from it.", ok: false)
            }
        }
    }

    private func finishUnlocking() {
        unlocking = false
        unlockTimeout?.cancel()
        unlockTimeout = nil
    }

    // MARK: Air mouse

    func startAirMouse() {
        guard isReady, !airMouse else { return }
        let speed = UserDefaults.standard.object(forKey: RemotePrefs.speed) as? Double ?? RemotePrefs.defaultSpeed
        airMouse = true
        air.start(speed: speed) { [weak self] dx, dy in self?.move(dx: dx, dy: dy) }
    }

    func stopAirMouse() {
        guard airMouse else { return }
        airMouse = false
        air.stop()
    }

    private var isStreaming: Bool {
        if case .streaming = screen { return true }
        return false
    }

    /// The newest decoder shows the stream (a full-screen view over the
    /// tab's); it starts from a key frame.
    func attach(_ decoder: ScreenDecoder) {
        decoders.removeAll { $0.value == nil || $0.value === decoder }
        decoders.append(WeakDecoder(value: decoder))
        decoder.reset()
        askKeyFrame(force: true)
    }

    func detach(_ decoder: ScreenDecoder) {
        let wasShowing = decoders.last?.value === decoder
        decoders.removeAll { $0.value == nil || $0.value === decoder }
        if wasShowing, let next = decoders.last?.value {
            next.reset()
            askKeyFrame(force: true)
        }
    }

    /// The decoder lost its place; asked at most twice a second.
    func askKeyFrame(force: Bool = false) {
        guard isReady, screenWanted != nil else { return }
        if !force, let asked = keyFrameAskedAt, Date().timeIntervalSince(asked) < 0.5 { return }
        keyFrameAskedAt = Date()
        send(.keyFrame)
    }

    // MARK: Frames

    private func wake() {
        idleFrames = 0
        ticker.start()
    }

    private func tick(_ dt: CFTimeInterval) {
        if let glide {
            let step = min(max(dt, 1.0 / 240), 1.0 / 20)
            let decay = pow(Self.glideDecay, step * 1000)
            let next = (vx: glide.vx * decay, vy: glide.vy * decay)
            if hypot(next.vx, next.vy) < Self.glideStop || !isReady {
                self.glide = nil
                scroll(dx: 0, dy: 0, phase: .momentumEnded)
            } else {
                self.glide = next
                scroll(dx: next.vx * step, dy: next.vy * step, phase: .momentum)
            }
        }
        // Every message counts against the relay's day, so fewer, larger steps.
        let now = CACurrentMediaTime()
        if overInternet, now - flushedAt < Self.farFlushEvery { return }
        flushedAt = now
        if flush() || glide != nil {
            idleFrames = 0
        } else {
            idleFrames += 1
            if idleFrames > 20 { ticker.pause() }
        }
    }

    /// Sends what was summed; true when there was anything.
    @discardableResult
    private func flush() -> Bool {
        guard let connection, link == .ready else { clearPending(); return false }
        var out: [PocketLocalRequest] = []
        if let point = pendingPoint { out.append(.input(.point(x: point.x, y: point.y))) }
        if pendingMove != (0, 0) { out.append(.input(.move(dx: pendingMove.dx, dy: pendingMove.dy))) }
        if let scroll = pendingScroll { out.append(.input(.scroll(dx: scroll.dx, dy: scroll.dy, phase: scroll.phase))) }
        if abs(pendingMagnify - 1) > 0.0001 { out.append(.input(.magnify(pendingMagnify))) }
        pendingPoint = nil; pendingMove = (0, 0); pendingScroll = nil; pendingMagnify = 1
        guard !out.isEmpty else { return false }
        let requests = out
        queue.async { for request in requests { connection.send(control: request) } }
        return true
    }

    private func clearPending() {
        pendingPoint = nil; pendingMove = (0, 0); pendingScroll = nil; pendingMagnify = 1
        glide = nil
    }
}

private struct WeakDecoder {
    weak var value: ScreenDecoder?
}

/// A display link that hands each frame's length to its owner; paused while
/// there is nothing to send.
@MainActor
private final class DisplayTicker: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private let onTick: @MainActor (CFTimeInterval) -> Void

    init(onTick: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.onTick = onTick
    }

    func start() {
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        if link?.isPaused == true { last = 0 }
        link?.isPaused = false
    }

    func pause() {
        link?.isPaused = true
        last = 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last == 0 ? link.duration : link.timestamp - last
        last = link.timestamp
        onTick(dt)
    }
}
