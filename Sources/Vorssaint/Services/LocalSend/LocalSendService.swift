// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine
import Network
import SystemConfiguration

// Zenith fork: LocalSend in the app. While its switch is on (Settings →
// LocalSend, off by default) Zenith listens on TCP 53317 with its own
// certificate, joins the multicast group and says who it is when it starts
// and when the network changes. A transfer offered to this Mac becomes an
// island notice with Accept and Decline (a panel when the island is off);
// nothing is ever saved without Accept. Files arrive in the chosen folder,
// filling up in Finder and the island's Downloads, and a notice says when
// they are in. Sending goes through the send panel (LocalSendPanel), opened
// from the island's drop zone or the Settings page; only then does Zenith
// ask the network who is there. Off, nothing listens, nothing is sent, and
// tests, the selftest and the catalog (ZenithQuiet) never start it.

final class LocalSendService: ObservableObject {
    static let shared = LocalSendService()

    enum Status: Equatable {
        case off, starting, ready
        /// Something else (usually the LocalSend app on this Mac) holds the port.
        case portInUse
        case failed(String)
    }

    @Published private(set) var status = Status.off
    @Published private(set) var devices: [LocalSendDevice] = []
    @Published private(set) var fingerprint = ""
    @Published private(set) var encrypted = false
    @Published private(set) var scanning = false

    /// The owner-only file that keeps the certificate and its key.
    static let secretName = "localsend-identity"
    /// How often the send panel asks the network again while it is open.
    static let scanInterval: TimeInterval = 3

    private let queue = DispatchQueue(label: "com.satuvisual.zenith.localsend", qos: .userInitiated)
    // Confined to `queue`.
    private var server: LocalSendServer?
    private var receiver: LocalSendReceiver?
    private var discovery: LocalSendDiscovery?
    private var pathMonitor: NWPathMonitor?
    private var lastPath = ""
    private var list = LocalSendDeviceList()
    private var info = LocalSendDeviceInfo(alias: "Mac")
    private var secIdentity: SecIdentity?
    // Main thread.
    private var generation = 0
    private var decisions: [String: (Bool) -> Void] = [:]
    private var requests: [String: LocalSendIncoming] = [:]
    private var claimed: [String: Date] = [:]
    private var scanTimer: Timer?

    private init() {}

    private var text: ZenithLocalSendStrings { ZenithStrings.localSend(L10n.shared.language) }

    static func launch() { shared.syncWithPreferences() }

    // MARK: On and off

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: LocalSendDefaults.enabled)
        syncWithPreferences()
    }

    func syncWithPreferences() {
        guard !ZenithQuiet.isOn, LocalSendDefaults.isEnabled() else { return stop() }
        switch status {
        case .off, .portInUse, .failed: start()
        case .starting, .ready: preferencesChanged()
        }
    }

    /// Turns it off and on, after a port that was busy is free again.
    func restart() {
        stop()
        syncWithPreferences()
    }

    private func start() {
        generation += 1
        let token = generation
        status = .starting
        let configuration = currentConfiguration()
        queue.async { [self] in
            let identity = loadIdentity(create: true)
            secIdentity = identity?.secIdentity()
            let scheme: LocalSendScheme = secIdentity == nil ? .http : .https
            let print = identity?.fingerprint ?? LocalSendFingerprint.random()
            info = LocalSendDeviceInfo(alias: configuration.alias, deviceModel: LocalSendProtocol.deviceModel,
                                       deviceType: LocalSendDeviceType.desktop.rawValue, fingerprint: print,
                                       port: Int(LocalSendProtocol.port), scheme: scheme, download: false)
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.fingerprint = print
                self.encrypted = scheme == .https
            }
            let receiver = LocalSendReceiver(queue: queue, configuration: .init(info: info, pin: configuration.pin,
                                                                                folder: configuration.folder))
            receiver.publishesProgress = true
            receiver.ask = { [weak self] incoming, decide in
                DispatchQueue.main.async { self?.present(incoming, decide: decide, token: token) }
            }
            receiver.withdrawn = { [weak self] id in DispatchQueue.main.async { self?.withdraw(id) } }
            receiver.onPeer = { [weak self] peer, host in self?.saw(peer, host: host) }
            receiver.onFileStarted = { [weak self] url in DispatchQueue.main.async { self?.claim(url) } }
            receiver.onFinished = { [weak self] result in DispatchQueue.main.async { self?.received(result) } }
            self.receiver = receiver
            let server = LocalSendServer(queue: queue) { [weak receiver] head, peer in
                receiver?.route(head, peer) ?? .respond(.status(503))
            }
            self.server = server
            server.start(port: LocalSendProtocol.port, identity: secIdentity) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success:
                    self.startDiscovery()
                    DispatchQueue.main.async { if self.generation == token { self.status = .ready } }
                case .failure(let error):
                    self.server = nil
                    let inUse: Bool
                    if case .posix(let code) = error as? NWError, code == .EADDRINUSE { inUse = true } else { inUse = false }
                    DispatchQueue.main.async {
                        guard self.generation == token else { return }
                        self.status = inUse ? .portInUse : .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    func stop() {
        generation += 1
        if status != .off { status = .off }
        stopScanning()
        if !devices.isEmpty { devices = [] }
        // What still waits for an answer is declined.
        let waiting = decisions
        decisions.removeAll()
        requests.removeAll()
        for (id, decide) in waiting {
            decide(false)
            ZenithNoticeCenter.shared.localSendWithdrawn(id)
        }
        LocalSendPanelController.shared.featureStopped()
        queue.async { [self] in
            receiver?.stopAll()
            receiver = nil
            server?.stop()
            server = nil
            discovery?.stop()
            discovery = nil
            pathMonitor?.cancel()
            pathMonitor = nil
            lastPath = ""
            list.removeAll()
            secIdentity = nil
        }
    }

    /// Zenith is quitting: half-received files go, senders hear nothing more.
    func prepareForTermination() {
        guard status != .off else { return }
        queue.sync {
            receiver?.stopAll()
            server?.stop()
        }
    }

    /// The name, PIN or folder changed in Settings.
    func preferencesChanged() {
        guard status == .ready || status == .starting else { return }
        let configuration = currentConfiguration()
        queue.async { [self] in
            let renamed = info.alias != configuration.alias
            info.alias = configuration.alias
            receiver?.configuration = .init(info: info, pin: configuration.pin, folder: configuration.folder)
            if renamed { discovery?.send(info, announce: true) }
        }
    }

    /// A new certificate and fingerprint, then a fresh start.
    func resetIdentity() {
        ZenithSecretStore.delete(Self.secretName)
        fingerprint = ""
        if status != .off { restart() }
    }

    /// The fingerprint for Settings while LocalSend is off, without making one.
    func refreshFingerprint() {
        guard status == .off, !ZenithQuiet.isOn else { return }
        queue.async { [self] in
            let print = loadIdentity(create: false)?.fingerprint ?? ""
            DispatchQueue.main.async { if self.status == .off { self.fingerprint = print } }
        }
    }

    // MARK: Configuration

    private struct Configuration {
        var alias: String
        var pin: String?
        var folder: URL
    }

    private func currentConfiguration() -> Configuration {
        Configuration(alias: LocalSendDefaults.alias(computerName: Self.computerName),
                      pin: LocalSendDefaults.pin(),
                      folder: LocalSendDefaults.saveFolder(downloads: Self.downloadsFolder))
    }

    static var computerName: String {
#if VORSSAINT_DEVELOPMENT
        // Zenith fork: the catalog shows a sample name, never this Mac's.
        if IslandCatalog.isRendering { return "MacBook Pro" }
#endif
        return (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? Host.current().localizedName ?? "Mac"
    }

    static var downloadsFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    private func loadIdentity(create: Bool) -> LocalSendIdentity? {
        if let stored = ZenithSecretStore.read(Self.secretName), let identity = LocalSendIdentity(stored: stored) {
            return identity
        }
        guard create, let identity = LocalSendIdentity.generate() else { return nil }
        ZenithSecretStore.save(identity.stored, as: Self.secretName)
        return identity
    }

    // MARK: Discovery

    private func startDiscovery() {
        let discovery = LocalSendDiscovery(queue: queue)
        discovery.onReady = { [weak self, weak discovery] ready in
            guard let self, ready else { return }
            discovery?.send(self.info, announce: true)
        }
        discovery.onMessage = { [weak self] message, host in self?.heard(message, host: host) }
        self.discovery = discovery
        discovery.start()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            // A new interface or address set: join again and say hello there.
            let signature = path.status == .satisfied
                ? path.availableInterfaces.map(\.name).joined(separator: ",") : ""
            guard signature != self.lastPath else { return }
            let first = self.lastPath.isEmpty
            self.lastPath = signature
            if !first, !signature.isEmpty { self.discovery?.rejoin() }
        }
        pathMonitor = monitor
        monitor.start(queue: queue)
    }

    /// A multicast message, on `queue`.
    private func heard(_ message: LocalSendDeviceInfo, host: String) {
        guard !LocalSendFingerprint.matches(message.fingerprint, info.fingerprint) else { return }
        saw(message, host: host)
        guard message.announce == true, let device = LocalSendDevice.from(message, host: host,
                                                                         own: info.fingerprint ?? "") else { return }
        // Answer the way the protocol prefers: register with the device over
        // HTTP; a multicast reply when that does not get through.
        var mine = info
        mine.announce = nil
        let call = LocalSendClientCall(target: LocalSendTarget(device), method: "POST",
                                       path: LocalSendProtocol.Route.register.path,
                                       body: .data(LocalSendMessages.encode(mine), contentType: "application/json"),
                                       queue: queue, timeout: 5)
        call.start(identity: secIdentity) { [weak self] result in
            _ = call
            guard let self else { return }
            if case .success(let response) = result, response.status == 200,
               var reply = LocalSendMessages.decode(LocalSendDeviceInfo.self, from: response.body) {
                reply.fingerprint = reply.fingerprint ?? device.fingerprint
                reply.port = reply.port ?? device.port
                reply.scheme = reply.scheme ?? device.scheme
                self.saw(reply, host: host)
            } else {
                self.discovery?.send(self.info, announce: false)
            }
        }
    }

    /// A device made itself known, on `queue`.
    private func saw(_ peer: LocalSendDeviceInfo, host: String) {
        guard let device = LocalSendDevice.from(peer, host: host, own: info.fingerprint ?? "") else { return }
        list.prune(now: Date())
        list.update(device)
        let sorted = list.sorted
        DispatchQueue.main.async { if self.status == .ready, self.devices != sorted { self.devices = sorted } }
    }

    /// While the send panel shows: ask everyone now and every few seconds.
    func startScanning() {
        guard status == .ready, scanTimer == nil else { return }
        scanning = true
        announce()
        let timer = Timer(timeInterval: Self.scanInterval, repeats: true) { [weak self] _ in self?.announce() }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
    }

    func stopScanning() {
        scanTimer?.invalidate()
        scanTimer = nil
        if scanning { scanning = false }
    }

    /// Settings' Look Again: one round of asking.
    func lookAgain() {
        guard status == .ready else { return }
        announce()
    }

    private func announce() {
        queue.async { [self] in
            list.prune(now: Date())
            let sorted = list.sorted
            DispatchQueue.main.async { if self.devices != sorted { self.devices = sorted } }
            discovery?.send(info, announce: true)
        }
    }

    // MARK: Receiving

    private func present(_ incoming: LocalSendIncoming, decide: @escaping (Bool) -> Void, token: Int) {
        guard generation == token, status == .ready, !ZenithQuiet.isOn else { return decide(false) }
        decisions[incoming.id] = decide
        requests[incoming.id] = incoming
        show(incoming)
    }

    private func show(_ incoming: LocalSendIncoming) {
        let island = NotchService.shared
        if island.running, island.showsSystemFeedback {
            let words = LocalSendFormat.request(sender: incoming.sender.alias, files: incoming.files, text: text)
            ZenithNoticeCenter.shared.localSendRequest(id: incoming.id, title: words.title, subtitle: words.subtitle,
                                                       symbol: incoming.sender.type.symbol(model: incoming.sender.deviceModel),
                                                       accept: text.accept, decline: text.decline)
        } else {
            LocalSendPanelController.shared.showIncoming(incoming)
        }
    }

    /// Accept or Decline, from the island or the panel.
    func answer(_ id: String, accept: Bool) {
        requests[id] = nil
        guard let decide = decisions.removeValue(forKey: id) else { return }
        decide(accept && status == .ready)
        LocalSendPanelController.shared.incomingAnswered(id)
    }

    /// The notice went without an answer: that is a no.
    func requestLapsed(_ id: String) { answer(id, accept: false) }

    /// The notice had to make way (the island opened, something more urgent
    /// came): it asks again while the sender still waits.
    func requestInterrupted(_ id: String) {
        guard let incoming = requests[id], decisions[id] != nil else { return }
        show(incoming)
    }

    private func withdraw(_ id: String) {
        decisions[id] = nil
        requests[id] = nil
        ZenithNoticeCenter.shared.localSendWithdrawn(id)
        LocalSendPanelController.shared.incomingAnswered(id)
    }

    private func claim(_ url: URL) {
        let now = Date()
        claimed = claimed.filter { now.timeIntervalSince($0.value) < 30 * 60 }
        claimed[url.standardizedFileURL.path] = now
    }

    /// Whether a file the island's Downloads saw finish came by LocalSend,
    /// whose own notice tells of it.
    func claimsArrival(_ url: URL) -> Bool { claimed[url.standardizedFileURL.path] != nil }

    private func received(_ result: LocalSendReceiveResult) {
        guard !ZenithQuiet.isOn else { return }
        let folder = FileManager.default.displayName(atPath: result.folder.path)
        let words = LocalSendFormat.received(sender: result.sender, saved: result.saved.map(\.lastPathComponent),
                                             expected: result.expected, folder: folder, text: text)
        let reveal: URL? = result.saved.count == 1 ? result.saved.first : (result.saved.isEmpty ? nil : result.folder)
        let complete = !result.stopped && !result.saved.isEmpty
        if NotchService.shared.running, NotchService.shared.showsSystemFeedback {
            ZenithNoticeCenter.shared.localSendFinished(key: "receive." + result.id, title: words.title,
                                                        subtitle: words.subtitle,
                                                        symbol: complete ? "tray.and.arrow.down.fill" : "exclamationmark.triangle.fill",
                                                        tone: complete ? .green : .amber, reveal: reveal,
                                                        selecting: result.saved)
        } else if complete {
            NSWorkspace.shared.activateFileViewerSelecting(result.saved)
        }
    }

    // MARK: Sending

    /// Opens the send panel with these files; false while LocalSend is off.
    @discardableResult
    func beginSending(_ urls: [URL]) -> Bool {
        guard !ZenithQuiet.isOn, status == .ready, !urls.isEmpty else { return false }
        LocalSendPanelController.shared.showSend(urls)
        return true
    }

    /// A job sending `files` to `device`, not started yet.
    func job(sending files: [LocalSendOutgoingFile], to device: LocalSendDevice) -> LocalSendSendJob? {
        guard !ZenithQuiet.isOn, status == .ready else { return nil }
        let job = LocalSendSendJob(files: files, target: LocalSendTarget(device), ours: queue.sync { info },
                                   identity: queue.sync { secIdentity }, queue: queue)
        return job
    }

    /// The island's word on how a send ended. False when the island can't show it.
    @discardableResult
    func announce(_ state: LocalSendSendJob.State, files: [LocalSendOutgoingFile], device: String) -> Bool {
        guard !ZenithQuiet.isOn, NotchService.shared.running, NotchService.shared.showsSystemFeedback else { return false }
        let title: String, subtitle: String, symbol: String, tone: ZenithNotice.Tone
        switch state {
        case .done:
            let words = LocalSendFormat.sent(device: device, files: files.count,
                                             firstName: LocalSendFormat.displayName(files.first?.info.fileName ?? ""),
                                             bytes: files.reduce(0) { $0 + $1.info.size }, text: text)
            (title, subtitle, symbol, tone) = (words.title, words.subtitle, "paperplane.fill", .green)
        case .declined:
            (title, subtitle, symbol, tone) = (LocalSendFormat.fill(text.declined, ["device": device]), text.declinedDetail,
                                               "hand.raised.fill", .amber)
        case .busy:
            (title, subtitle, symbol, tone) = (LocalSendFormat.fill(text.sendFailed, ["device": device]), text.failedBusy,
                                               "exclamationmark.triangle.fill", .amber)
        case .failed(let failure):
            (title, subtitle, symbol, tone) = (LocalSendFormat.fill(text.sendFailed, ["device": device]),
                                               text.failure(failure), "exclamationmark.triangle.fill", .red)
        case .waiting, .needsPIN, .sending, .cancelled:
            return false
        }
        ZenithNoticeCenter.shared.localSendFinished(key: "send." + UUID().uuidString, title: title, subtitle: subtitle,
                                                    symbol: symbol, tone: tone, reveal: nil, selecting: [])
        return true
    }
}

#if VORSSAINT_DEVELOPMENT
// Zenith fork: sample state for the island catalog, which never starts
// LocalSend (it runs quiet). Nothing else calls this, and the release build
// does not have it.
extension LocalSendService {
    func catalogPose(status: Status, encrypted: Bool, fingerprint: String, devices: [LocalSendDevice]) {
        self.status = status
        self.encrypted = encrypted
        self.fingerprint = fingerprint
        self.devices = devices
    }
}
#endif
