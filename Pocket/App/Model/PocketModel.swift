// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import PocketKit
import UIKit
import WidgetKit

/// Everything the screens show, and the one link to the Mac.
///
/// While the app is open, a `PocketLink` (`.phone`) keeps the sealed live
/// channel: the Mac's state arrives as it changes, commands go out and their
/// results come back. On opening, the Mac's box and the wallpaper box give
/// the last known state at once, and `.refresh` asks the Mac for a fresh one.
/// In the background the link is closed; only the battery report goes on,
/// through the phone's box (see `BackgroundReport`).
@MainActor
@Observable
final class PocketModel {
    struct Toast: Equatable, Identifiable {
        let id = UUID()
        let text: String
        let ok: Bool
    }

    /// What the island bar opens: Home, Claude and Mac always, a module
    /// (pinned there, or opened from the Shelf), and the Shelf itself.
    enum Tab: Hashable, Identifiable {
        case home, claude, mac, module(PocketModuleID), shelf
        var id: String {
            if case .module(let module) = self { return "module." + module.rawValue }
            return String(describing: self)
        }

        static let remote = Tab.module(.remote)
        static let devices = Tab.module(.devices)

        /// A widget's link: `zenith-pocket://claude`, `zenith-pocket://remote` and the like.
        init?(route url: URL) {
            guard url.scheme == PocketPairing.urlScheme, let host = url.host() else { return nil }
            switch host {
            case "home": self = .home
            case "claude": self = .claude
            case "mac": self = .mac
            case "shelf": self = .shelf
            default:
                guard let module = PocketModuleID(saved: host) else { return nil }
                self = .module(module)
            }
        }
    }

    /// The keep-awake lengths offered; 0 is until turned off.
    static let awakeChoices = [15, 60, 240]
    /// While the app stays open, the Mac's box is read again this often.
    static let boxPoll: TimeInterval = 3 * 60
    /// A Mac that has said nothing for this long over a live channel is
    /// asked for its state, so a quiet Mac never reads as offline.
    static let quietAfter: TimeInterval = 8 * 60
    /// How long a command waits for the Mac's result.
    static let resultTimeout: TimeInterval = 10
    /// While open, Pocket tells the Mac it is watching this often, so the Mac
    /// samples what only an open phone needs and stops once the phone is quiet.
    static let presenceEvery: TimeInterval = 60

    private(set) var pairing: PocketPairing?
    /// A card is open in the Wallet, or a site in Projects: the island bar steps aside.
    var barAside = false
    /// How dark the whole screen goes, 0 to 1: Power's chart, near the end of the token.
    var dusk = 0.0
    private(set) var link: PocketLink.Status = .offline
    private(set) var state: PocketMacState?
    /// The Mac's clock when the shown state was sent (to count a song on).
    private(set) var stateSentAt: Date?
    /// When the newest state was sent (box) or received (live).
    private(set) var heardAt: Date?
    private(set) var stateIsLive = false
    /// The first box read after opening is still on its way.
    private(set) var loading = false
    private(set) var relayProblem: String?
    private(set) var wallpaper: UIImage?
    /// The wrong-password photo the Mac sent, and its hash.
    private(set) var intruderPhoto: UIImage?
    private(set) var intruderHash: String?
    @ObservationIgnored private var fetchingIntruder: String?
    /// The wrong-password spell the person put away here, by its time.
    private(set) var dismissedIntruder: Date? = {
        let stamp = UserDefaults.standard.double(forKey: "pocketDismissedIntruder")
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }()
    /// Pocket Deck's keys as the Mac last sent them (kept on disk), and their hash.
    private(set) var deck: PocketDeck?
    private(set) var deckHash: String?
    @ObservationIgnored private var fetchingDeck: String?
    @ObservationIgnored private var fetchingProjects: String?
    @ObservationIgnored private var fetchingWifi: String?
    /// The keys' pictures by name, from the deck's picture boxes (kept on disk).
    private(set) var deckPictures: [String: Data] = [:]
    /// The picture boxes held, by box: each one's hash and pictures.
    @ObservationIgnored private var pictureBoxes: [Int: DeckPictureCache.Held] = [:]
    /// When a picture box was last asked for, so a missing one isn't asked for at every state.
    @ObservationIgnored private var pictureAsked: [Int: Date] = [:]
    /// A pressed key's answer, shown on it for a moment: ✓ or ✗, by key id.
    private(set) var deckMarks: [String: DeckMark] = [:]
    /// A soundboard folder is open here, so the Mac has its sounds on the microphone.
    @ObservationIgnored var soundboardOpen = false
    @ObservationIgnored private var soundboardResent: Date?
    private(set) var phone: PocketDeviceReport.Device?
    /// The paired Apple Watch's battery, as the Watch app last sent it.
    private(set) var watch: PocketDeviceReport.Device? = WatchBridge.storedWatch()
    private(set) var toast: Toast?
    /// The Mac's reply to an answer, by question id.
    private(set) var answers: [String: String] = [:]
    private(set) var answering: Set<String> = []
    /// The keep-awake length last asked for here, for the meter's whole.
    private(set) var awakeChoice: Int?
    /// The question the island bar is open on, nil when it is a bar.
    private(set) var islandQuestion: PocketMacState.AgentQuestion?
    private var dismissedQuestions: Set<String> = []

    var tab: Tab = .home
    var showingSettings = false
    /// Pocket Files, opened from the Shelf or the island bar (the Mac tab
    /// keeps its own card for it).
    var showingFiles = false
    var showingCamera = false
    /// A page a notification opened, or Home's day.
    var showingPage: PocketPage?
    /// The Shelf's modules: on or off, their order, and the island's pins.
    private(set) var modules: PocketModulePrefs = PocketModel.loadModules()
    /// A code scanned (or opened) while already paired, waiting for a yes.
    var replacement: PocketPairing?

    private(set) var pocketLink: PocketLink?
    private var generation = 0
    private var active = false
    private var poll: Task<Void, Never>?
    private var presence: Task<Void, Never>?
    private var pending: [UUID: PocketCommand] = [:]
    /// A renewal asked for, until the Mac's state shows it (PocketModel+Renew.swift).
    var renewAsk: RenewAsk?
    private var wallpaperHash: String?
    private var fetchingWallpaper: String?
    private var reportWork: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        if PocketDemo.isOn {
            enterDemo()
            return
        }
        pairing = PairingStore.load()
        PairingStore.share()
        // Unpaired while the widgets still hold a Mac (a reinstall keeps the group).
        if pairing == nil, WidgetVault.load() != nil { WidgetFeed.shared.pairingChanged(paired: false, phone: nil, watch: watch) }
        WatchBridge.shared.start(model: self, pairing: pairing)
        if let cached = WallpaperCache.load() {
            wallpaperHash = cached.hash
            wallpaper = UIImage(data: cached.jpeg)
        }
        if let cached = DeckCache.load() {
            deck = cached.deck
            deckHash = cached.hash
            pictureBoxes = DeckPictureCache.load(count: cached.deck.pictureSets.count)
            deckPictures = DeckPictureCache.merged(pictureBoxes)
        }
    }

    // MARK: Derived

    func freshness(now: Date = Date()) -> PocketFreshness {
        PocketPresentation.freshness(heardAt: heardAt, live: stateIsLive, now: now)
    }

    /// Commands need the channel joined and a Mac that is awake to hear them.
    func canControl(now: Date = Date()) -> Bool {
        link == .live && freshness(now: now).isReachable
    }

    /// Why the controls are off, nil when they work.
    func controlProblem(now: Date = Date()) -> String? {
        if !freshness(now: now).isReachable {
            return "Your Mac is asleep, off or offline. Lock and Keep Awake work again once Zenith is back."
        }
        if link != .live { return "Connecting to your Mac…" }
        return nil
    }

    var batteryItems: [PocketBatteryItem] { PocketPresentation.batteryItems(state, phone: phone, watch: watch) }

    /// The Watch app sent its battery: shown at once, and passed on to Zenith
    /// with this iPhone's (live when open, else straight into the box).
    func watchBatteryChanged(_ device: PocketDeviceReport.Device) {
        guard device != watch else { return }
        watch = device
        WidgetFeed.shared.watchChanged(device)
        if pocketLink != nil {
            sendReport()
        } else if let pairing, let report = PhoneBattery.report() {
            Task { try? await PocketLink(pairing: pairing, me: .phone).putBox(pairing.phoneBoxID, report) }
        }
    }

    // MARK: Lifecycle

    func becameActive() {
        guard !active else { return }
        active = true
        guard !PocketDemo.isOn else { return }
        observeBattery()
        phone = PhoneBattery.read()
        WidgetFeed.shared.phoneChanged(phone)
        WidgetVault.openedAt = Date()
        WidgetCenter.shared.reloadTimelines(ofKind: "PocketTerminal")
        PocketFollow.shared.sync()
        Task { await PocketNotices.shared.opened(paired: pairing != nil) }
        AlarmStore.shared.opened()
        guard let pairing else { return }
        start(pairing)
    }

    /// Where a tapped notification leads.
    func go(to route: PocketAlert.Route) {
        showingSettings = false
        showingFiles = false
        showingCamera = false
        showingPage = nil
        switch route {
        case .today: showingPage = .today
        case .week: showingPage = .week
        case .prayers: showingPage = .prayers
        case .sites: showingPage = .sites
        case .safety: showingPage = .safety
        case .devices: open(PocketModuleID.devices)
        case .claude: tab = .claude
        case .settings: showingSettings = true
        case .home: tab = .home
        case .power:
            open(PocketModuleID.power)
            if tab == .module(.power) { PowerStore.shared.asked = true }
        case .motor: open(PocketModuleID.motor)
        case .places: open(PocketModuleID.places)
        case .alarm: open(PocketModuleID.alarm)
        case .meetings: open(PocketModuleID.meetings)
        case .wifi: open(PocketModuleID.wifi)
        }
    }

    func movedToBackground() {
        guard active else { return }
        active = false
        guard !PocketDemo.isOn else { return }
        unobserveBattery()
        WidgetFeed.shared.flush()
        // The link closes after telling the Mac the phone stopped watching.
        let leaving = pocketLink, watching = link == .live
        pocketLink = nil
        stop()
        if let leaving {
            Task {
                if watching { _ = try? await leaving.send(.command(.presence(watching: false))) }
                await leaving.stop()
            }
        }
        guard let pairing else { return }
        // One last report for Zenith, then the background refresh takes over.
        let report = PhoneBattery.report()
        let task = UIApplication.shared.beginBackgroundTask(withName: "Pocket report")
        Task {
            if let report { try? await PocketLink(pairing: pairing, me: .phone).putBox(pairing.phoneBoxID, report) }
            UIApplication.shared.endBackgroundTask(task)
        }
        BackgroundReport.schedule()
    }

    private func start(_ pairing: PocketPairing) {
        stop()
        generation += 1
        let generation = self.generation
        let link = PocketLink(pairing: pairing, me: .phone)
        pocketLink = link
        loading = state == nil
        let onLive: @Sendable (PocketEnvelope<PocketLive>) -> Void = { [weak self] envelope in
            Task { @MainActor in self?.receive(envelope, generation: generation) }
        }
        let onStatus: @Sendable (PocketLink.Status) -> Void = { [weak self] status in
            Task { @MainActor in self?.linkChanged(status, generation: generation) }
        }
        Task { await link.start(onLive: onLive, onStatus: onStatus) }
        Task { await readMacBox(generation: generation) }
        sendReport()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(PocketModel.boxPoll))
                guard !Task.isCancelled, let self else { return }
                await self.check(generation: generation)
            }
        }
        presence = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(PocketModel.presenceEvery))
                guard !Task.isCancelled, let self, generation == self.generation, self.link == .live,
                      let link = self.pocketLink else { return }
                _ = try? await link.send(.command(.presence(watching: true)))
            }
        }
    }

    private func stop() {
        generation += 1
        poll?.cancel(); poll = nil
        presence?.cancel(); presence = nil
        reportWork?.cancel(); reportWork = nil
        if let pocketLink { Task { await pocketLink.stop() } }
        pocketLink = nil
        link = .offline
        stateIsLive = false
        pending.removeAll()
        answering.removeAll()
    }

    // MARK: Pairing

    /// A scanned code or an opened link. Returns whether it was a pairing code.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard let next = PocketPairing(url: url) else { return false }
        if let pairing, pairing != next {
            replacement = next
        } else if pairing == nil {
            pair(with: next)
        }
        return true
    }

    func pair(with next: PocketPairing) {
        replacement = nil
        guard PairingStore.save(next) else {
            show("Pocket couldn't save the pairing on this iPhone.", ok: false)
            return
        }
        stop()
        forgetMac()
        PocketNotices.shared.forget()
        pairing = next
        WatchBridge.shared.pairingChanged(next)
        WakeListener.shared.start(next)
        WidgetFeed.shared.pairingChanged(paired: true, phone: phone, watch: watch)
        tab = .home
        if active { start(next) }
        Task { await PocketNotices.shared.opened(paired: true) }
    }

    /// Forgets the key. The phone's box is emptied first, so Zenith drops
    /// this iPhone from Batteries.
    func unpair() {
        guard let pairing else { return }
        stop()
        Task { try? await PocketLink(pairing: pairing, me: .phone).putBox(pairing.phoneBoxID, PocketDeviceReport(devices: [])) }
        PairingStore.delete()
        self.pairing = nil
        WatchBridge.shared.pairingChanged(nil)
        WakeListener.shared.start(nil)
        WidgetFeed.shared.pairingChanged(paired: false, phone: phone, watch: watch)
        forgetMac()
        PocketNotices.shared.forget()
        Task { await PocketFollow.shared.unfollow(.claude); await PocketFollow.shared.unfollow(.timer) }
        showingSettings = false
    }

    private func forgetMac() {
        state = nil; stateSentAt = nil; heardAt = nil; stateIsLive = false
        relayProblem = nil; answers = [:]; awakeChoice = nil
        islandQuestion = nil; dismissedQuestions = []
        wallpaper = nil; wallpaperHash = nil
        WallpaperCache.clear()
        deck = nil; deckHash = nil; deckMarks = [:]
        DeckCache.clear()
        deckPictures = [:]; pictureBoxes = [:]; pictureAsked = [:]
        DeckPictureCache.clear()
        ProjectsStore.shared.forget()
        WifiStore.shared.forget()
        mac.clearHistory()
    }

    // MARK: From the Mac

    private func linkChanged(_ status: PocketLink.Status, generation: Int) {
        guard generation == self.generation else { return }
        link = status
        guard status == .live, let pocketLink else { return }
        // Joined: ask for the state as it is now, and tell Zenith our battery.
        let report = PhoneBattery.report()
        Task {
            _ = try? await pocketLink.send(.command(.refresh))
            _ = try? await pocketLink.send(.command(.presence(watching: true)))
            if let report { _ = try? await pocketLink.send(.report(report)) }
        }
    }

    private func receive(_ envelope: PocketEnvelope<PocketLive>, generation: Int) {
        guard generation == self.generation, envelope.from == .mac else { return }
        switch envelope.body {
        case .macState(let next):
            // Received now: the phone's clock, as the Mac's may differ.
            apply(next, sentAt: envelope.sentAt, heard: Date(), live: true)
        case .result(let result):
            finish(result)
        case .wallpaperChanged(let hash):
            fetchWallpaper(hash)
        case .files(let reply):
            FilesStore.shared.receive(reply)
        case .projects(let pushed):
            ProjectsStore.shared.pushEnded(pushed.path, ok: pushed.ok)
            show(pushed.line, ok: pushed.ok)
        case .report, .command:
            break
        }
    }

    /// The box first; a live channel that has been quiet asks the Mac too.
    private func check(generation: Int) async {
        await readMacBox(generation: generation)
        guard generation == self.generation, link == .live, let pocketLink,
              Date().timeIntervalSince(heardAt ?? .distantPast) > Self.quietAfter else { return }
        _ = try? await pocketLink.send(.command(.refresh))
    }

    private func readMacBox(generation: Int) async {
        guard let pocketLink, let pairing else { return }
        do {
            let envelope = try await pocketLink.getBox(pairing.macBoxID, as: PocketMacState.self)
            guard generation == self.generation else { return }
            loading = false
            relayProblem = nil
            if let envelope, envelope.from == .mac {
                apply(envelope.body, sentAt: envelope.sentAt, heard: min(envelope.sentAt, Date()), live: false)
            }
        } catch {
            guard generation == self.generation else { return }
            loading = false
            relayProblem = Self.describe(error)
        }
    }

    private func apply(_ next: PocketMacState, sentAt: Date, heard: Date, live: Bool) {
        // A box older than what the channel already said is no news.
        if !live, let heardAt, heard <= heardAt { return }
        state = next
        stateSentAt = sentAt
        heardAt = max(heard, heardAt ?? heard)
        stateIsLive = live
        loading = false
        if !PocketDemo.isOn {
            WatchBridge.shared.stateChanged(next, sentAt: sentAt, heardAt: heardAt ?? heard)
            WidgetFeed.shared.stateChanged(next, sentAt: sentAt, heardAt: heardAt ?? heard)
            Task { await PocketHeard.tell(next, heardAt: heardAt ?? heard) }
        }
        mac.record(next.health, at: heard)
        if next.awakeUntil == nil { awakeChoice = nil }
        if let hash = next.wallpaperHash {
            if hash != wallpaperHash { fetchWallpaper(hash) }
        } else if wallpaperHash != nil {
            // Sharing the wallpaper was turned off on the Mac.
            wallpaper = nil; wallpaperHash = nil
            WallpaperCache.clear()
        }
        updateIsland(next.questions)
        if let hash = next.deckHash, hash != deckHash { fetchDeck(hash) }
        syncDeckPictures()
        if let hash = next.projectsHash, hash != ProjectsStore.shared.hash { fetchProjects(hash) }
        if let hash = next.wifiHash, hash != WifiStore.shared.hash { fetchWifi(hash) }
        resendSoundboard(next)
        if let hash = next.intruder?.photoHash, hash != intruderHash { fetchIntruder(hash) }
        if next.intruder == nil, intruderPhoto != nil { intruderPhoto = nil; intruderHash = nil }
    }

    /// The wrong-password spell to show on Home, unless put away.
    var intruder: PocketIntruder? {
        guard let note = state?.intruder else { return nil }
        if let dismissedIntruder, abs(dismissedIntruder.timeIntervalSince(note.at)) < 1 { return nil }
        return note
    }

    func dismissIntruder() {
        guard let note = state?.intruder else { return }
        dismissedIntruder = note.at
        UserDefaults.standard.set(note.at.timeIntervalSince1970, forKey: "pocketDismissedIntruder")
    }

    private func fetchIntruder(_ hash: String) {
        guard hash != fetchingIntruder, let pocketLink, let pairing else { return }
        fetchingIntruder = hash
        let generation = self.generation
        Task {
            let envelope = try? await pocketLink.getBox(pairing.intruderBoxID, as: PocketWallpaper.self)
            guard generation == self.generation else { return }
            fetchingIntruder = nil
            guard let jpeg = envelope?.body.jpeg, !jpeg.isEmpty, let image = UIImage(data: jpeg) else { return }
            intruderPhoto = image
            intruderHash = hash
        }
    }

    private func fetchDeck(_ hash: String) {
        guard hash != fetchingDeck, let pocketLink, let pairing else { return }
        fetchingDeck = hash
        let generation = self.generation
        Task {
            let envelope = try? await pocketLink.getBox(pairing.deckBoxID, as: PocketDeckBox.self)
            guard generation == self.generation else { return }
            fetchingDeck = nil
            // A box still holding the deck before this one is taken too: the
            // next state asks again for the newer one.
            guard let box = envelope?.body else { return }
            deck = box.deck
            deckHash = box.hash
            DeckCache.save(box)
            syncDeckPictures()
        }
    }

    private func fetchProjects(_ hash: String) {
        guard hash != fetchingProjects, let pocketLink, let pairing else { return }
        fetchingProjects = hash
        let generation = self.generation
        Task {
            let envelope = try? await pocketLink.getBox(pairing.projectsBoxID, as: PocketProjectsBox.self)
            guard generation == self.generation else { return }
            fetchingProjects = nil
            if let box = envelope?.body { ProjectsStore.shared.take(box) }
        }
    }

    private func fetchWifi(_ hash: String) {
        guard hash != fetchingWifi, let pocketLink, let pairing else { return }
        fetchingWifi = hash
        let generation = self.generation
        Task {
            let envelope = try? await pocketLink.getBox(pairing.wifiBoxID, as: PocketWifiBox.self)
            guard generation == self.generation else { return }
            fetchingWifi = nil
            if let box = envelope?.body { WifiStore.shared.take(box) }
        }
    }

    /// The deck's picture boxes whose hash changed, fetched; those it no
    /// longer has, let go.
    private func syncDeckPictures() {
        guard let deck, let pocketLink, let pairing, !PocketDemo.isOn else { return }
        let sets = deck.pictureSets
        let gone = pictureBoxes.keys.filter { $0 >= sets.count }
        if !gone.isEmpty {
            gone.forEach { pictureBoxes[$0] = nil }
            DeckPictureCache.drop(from: sets.count)
            deckPictures = DeckPictureCache.merged(pictureBoxes)
        }
        let now = Date()
        for (index, hash) in sets.enumerated() where pictureBoxes[index]?.hash != hash {
            if let asked = pictureAsked[index], now.timeIntervalSince(asked) < 20 { continue }
            pictureAsked[index] = now
            let generation = self.generation
            Task {
                let envelope = try? await pocketLink.getBox(pairing.deckPicturesBoxID(index), as: PocketDeckPictures.self)
                guard generation == self.generation, let pictures = envelope?.body,
                      self.deck?.pictureSets.indices.contains(index) == true else { return }
                // Kept under the hash it really has: an older box than the
                // deck names is asked for again a little later.
                let held = DeckPictureCache.Held(hash: pictures.hash, pictures: pictures.pictures)
                pictureBoxes[index] = held
                DeckPictureCache.save(held, index: index)
                deckPictures = DeckPictureCache.merged(pictureBoxes)
                if held.hash == self.deck?.pictureSets[index] { pictureAsked[index] = nil }
            }
        }
    }

    /// The phone has a soundboard open but the Mac's state shows none (it
    /// restarted, or the opening didn't arrive): it's said again, now and
    /// then, until the Mac has it.
    private func resendSoundboard(_ next: PocketMacState) {
        guard soundboardOpen, deckOn, next.soundboard == nil, !PocketDemo.isOn else { return }
        let now = Date()
        if let last = soundboardResent, now.timeIntervalSince(last) < 8 { return }
        soundboardResent = now
        send(.soundboard(open: true))
    }

    private func fetchWallpaper(_ hash: String) {
        guard hash != wallpaperHash, hash != fetchingWallpaper, let pocketLink, let pairing else { return }
        fetchingWallpaper = hash
        let generation = self.generation
        Task {
            let envelope = try? await pocketLink.getBox(pairing.wallpaperBoxID, as: PocketWallpaper.self)
            guard generation == self.generation else { return }
            fetchingWallpaper = nil
            guard let jpeg = envelope?.body.jpeg else { return }
            if jpeg.isEmpty {
                wallpaper = nil; wallpaperHash = nil
                WallpaperCache.clear()
                return
            }
            guard let image = UIImage(data: jpeg) else { return }
            wallpaper = image
            wallpaperHash = WallpaperCache.hash(jpeg)
            WallpaperCache.save(jpeg)
        }
    }

    // MARK: Island

    private func updateIsland(_ questions: [PocketMacState.AgentQuestion]) {
        let ids = Set(questions.map(\.id))
        dismissedQuestions.formIntersection(ids)
        answers = answers.filter { ids.contains($0.key) }
        islandQuestion = questions.first { !dismissedQuestions.contains($0.id) }
    }

    /// Folds the island back into the bar until another question comes.
    func collapseIsland() {
        if let islandQuestion { dismissedQuestions.insert(islandQuestion.id) }
        islandQuestion = nil
    }

    // MARK: Commands

    func lock() { send(.lock) }

    /// nil turns keep-awake off; 0 keeps the Mac awake until turned off.
    func keepAwake(_ minutes: Int?) {
        guard send(.keepAwake(minutes: minutes)) else { return }
        awakeChoice = minutes
    }

    func media(_ action: PocketCommand.MediaAction) { send(.media(action)) }

    /// Sent as asked; the Mac answers whether it can (not yet: its reply
    /// says so, and it shows under the question).
    func answer(_ question: PocketMacState.AgentQuestion, allow: Bool) {
        guard send(.answer(questionID: question.id, allow: allow)) else { return }
        answering.insert(question.id)
    }

    /// Sends a command the screens have no named method for (`.muteMic`,
    /// `.refresh` …); false, with a toast saying why, when the Mac can't hear it.
    @discardableResult
    func send(_ command: PocketCommand) -> Bool {
        if PocketDemo.isOn {
            demoSend(command)
            return true
        }
        guard canControl(), let pocketLink else {
            show(controlProblem() ?? PocketPresentation.unreachable, ok: false)
            return false
        }
        let generation = self.generation
        Task {
            do {
                let id = try await pocketLink.send(.command(command))
                guard generation == self.generation else { return }
                pending[id] = command
                try? await Task.sleep(for: .seconds(Self.resultTimeout))
                guard generation == self.generation, pending.removeValue(forKey: id) != nil else { return }
                if case .answer(let questionID, _) = command { answering.remove(questionID) }
                if case .deck(let key) = command { mark(key, ok: false) }
                // The Renew page says it itself, in its steps.
                if case .renew = command { renewAsk?.unanswered = true; return }
                show(PocketPresentation.noAnswer, ok: false)
            } catch {
                guard generation == self.generation else { return }
                show("Pocket isn't connected yet. Try again in a moment.", ok: false)
            }
        }
        return true
    }

    private func finish(_ result: PocketCommandResult) {
        guard let command = pending.removeValue(forKey: result.commandID) else { return }
        let line = PocketPresentation.resultLine(result, for: command)
        switch command {
        case .refresh, .remote, .soundboard, .projectsLook, .wifiLook:
            // A Remote button through the relay says nothing when it worked.
            if !result.ok { show(line, ok: false) }
        case .nameNetwork, .nameDevice:
            if !result.ok { WifiStore.shared.refused() }
            show(result.ok ? "Saved" : line, ok: result.ok)
        case .answer(let questionID, _):
            answering.remove(questionID)
            answers[questionID] = line
        case .deck(let key), .deckGesture(let key, _):
            // A key says it on its own face; only a refusal needs words.
            mark(key, ok: result.ok)
            if !result.ok { show(line, ok: false) }
        case .projectIdea(let siteID, let text):
            if !result.ok { ProjectsStore.shared.ideaRefused(text, siteID: siteID) }
            show(line, ok: result.ok)
        case .pushProject(let path):
            // Its row shows the work; how it ended comes later (`PocketLive.projects`).
            if !result.ok { ProjectsStore.shared.pushEnded(path, ok: false); show(line, ok: false) }
        case .claudeStart(_, let text, _, _):
            ProjectsStore.shared.answered(task: text, ok: result.ok)
            show(line, ok: result.ok)
        case .renew:
            renewAnswered(result)
            if !result.ok { show(line, ok: false) }
        case .deckDial:
            // A dial turns quietly; only a refusal needs words.
            if !result.ok { show(line, ok: false) }
        default:
            show(line, ok: result.ok)
        }
    }

    // MARK: Deck

    struct DeckMark: Equatable {
        let id = UUID()
        let ok: Bool
    }

    private func mark(_ key: String, ok: Bool) {
        let mark = DeckMark(ok: ok)
        deckMarks[key] = mark
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if deckMarks[key]?.id == mark.id { deckMarks[key] = nil }
        }
    }

    // MARK: Modules

    /// The Shelf's one setter (PocketModel+Modules.swift saves it).
    func setModules(_ next: PocketModulePrefs) { modules = next }

    // MARK: Zenith's settings

    /// Switches one of the settings the Mac shares. Shown switched at once;
    /// the Mac's next state (or its refusal) has the last word.
    func setSetting(_ id: String, on: Bool) {
        guard let index = state?.settings?.toggles.firstIndex(where: { $0.id == id }) else { return }
        guard send(.setSetting(id: id, on: on)) else { return }
        state?.settings?.toggles[index].on = on
    }

    // MARK: Demo

    /// `PocketDemo`: the made-up Mac, live, its health drifting a little.
    private func enterDemo() {
        let now = Date()
        pairing = PocketDemo.pairing
        (phone, watch) = PocketDemo.devices(now: now)
        wallpaper = PocketDemo.wallpaper()
        deck = PocketDemo.deck
        deckHash = PocketDemo.deck.hash
        ProjectsStore.shared.take(PocketProjectsBox(PocketDemo.projects(now: now)))
        WifiStore.shared.take(PocketWifiBox(PocketDemo.wifi(now: now)))
        if let tab = PocketDemo.tab { self.tab = tab }
        for (at, health) in PocketDemo.history(now: now) { mac.record(health, at: at) }
        link = .live
        apply(PocketDemo.state(now: now), sentAt: now, heard: now, live: true)
        poll = Task { [weak self] in
            var step = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, var next = self.state else { return }
                step += 1
                let now = Date()
                next.health = PocketDemo.health(now, wobble: sin(step / 3) * 0.8)
                if var song = next.nowPlaying, song.playing, let elapsed = song.elapsed {
                    song.elapsed = min(elapsed + 4, song.duration ?? elapsed + 4)
                    next.nowPlaying = song
                }
                self.apply(next, sentAt: now, heard: now, live: true)
            }
        }
    }

    /// A command the made-up Mac does at once, answering as Zenith would.
    private func demoSend(_ command: PocketCommand) {
        let id = UUID()
        pending[id] = command
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if var next = state {
                PocketDemo.apply(command, to: &next)
                apply(next, sentAt: Date(), heard: Date(), live: true)
            }
            finish(PocketCommandResult(commandID: id, ok: true))
        }
    }

    // MARK: Toast

    func show(_ text: String, ok: Bool) {
        let next = Toast(text: text, ok: ok)
        toast = next
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            if toast?.id == next.id { toast = nil }
        }
    }

    // MARK: Battery report

    private func observeBattery() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { [weak self] in self?.batteryChanged() }
            })
        }
    }

    private func unobserveBattery() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    /// Level and state often change together; one report covers both.
    private func batteryChanged() {
        reportWork?.cancel()
        reportWork = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.phone = PhoneBattery.read()
            WidgetFeed.shared.phoneChanged(self.phone)
            self.sendReport()
        }
    }

    /// The person renamed this iPhone or its Watch: Zenith hears the new names at once.
    func deviceNamesChanged() {
        phone = PhoneBattery.read()
        watch = WatchBridge.storedWatch()
        WidgetFeed.shared.phoneChanged(phone)
        WidgetFeed.shared.watchChanged(watch)
        sendReport()
    }

    /// This iPhone's battery: live when the channel is joined, and in the box.
    private func sendReport() {
        guard let pocketLink, let pairing, let report = PhoneBattery.report() else { return }
        phone = report.devices.first { $0.kind == .iphone }
        WatchBridge.shared.phoneChanged(phone)
        let live = link == .live
        Task {
            if live { _ = try? await pocketLink.send(.report(report)) }
            try? await pocketLink.putBox(pairing.phoneBoxID, report)
        }
    }

    private static func describe(_ error: Error) -> String {
        if case PocketRelayError.http(let code) = error {
            return "The relay refused Pocket (HTTP \(code))."
        }
        return "Pocket couldn't reach the relay."
    }
}
