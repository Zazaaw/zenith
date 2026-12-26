// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Foundation

/// Zenith fork: Pocket Deck on the Mac. The deck (PocketDeckStore), its apps'
/// icons drawn in, goes into its own sealed box whenever it changes, and the
/// state carries its hash once it's there. A pressed key arrives as its id
/// only; what it does is what this Mac has under that id
/// (`PocketDeckRules.plan`).
final class PocketDeckPart: PocketPart {
    private var context: PocketPartContext?
    private var observers: [NSObjectProtocol] = []
    /// The hash of the deck in the box, once it's there.
    private var sentHash: String?
    private var sending: String?
    /// The picture boxes' hashes as they are in the relay, by box.
    private var sentPictureSets: [String] = []
    private var enabled = PocketDeckPart.isEnabled
    /// Typing a key's title changes the deck at every letter: it goes once
    /// the typing pauses.
    private var pendingPublish: DispatchWorkItem?
    private var frontObserver: NSObjectProtocol?
    private var frontApp: String?

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: PocketDefaults.deckEnabled) as? Bool ?? true
    }

    func start(_ context: PocketPartContext) {
        self.context = context
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: PocketDeckStore.changed, object: nil, queue: .main) { [weak self] _ in self?.publishSoon() },
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.preferencesChanged()
            },
            center.addObserver(forName: PocketSoundboard.changed, object: nil, queue: .main) { [weak self] _ in
                self?.context?.changed()
            },
        ]
        // Zenith fork: the app in front picks a profile on the phone.
        let workspace = NSWorkspace.shared.notificationCenter
        frontObserver = workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                              queue: .main) { [weak self] _ in self?.frontChanged() }
        frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        PocketSoundboard.shared.recover()
        publish()
    }

    func stop() {
        PocketSoundboard.shared.setOpen(false)
        pendingPublish?.cancel(); pendingPublish = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let frontObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontObserver) }
        frontObserver = nil
        context = nil
        sentHash = nil
        sending = nil
        sentPictureSets = []
    }

    func fill(_ state: inout PocketMacState) {
        state.deckHash = enabled ? sentHash : nil
        state.soundboard = enabled ? PocketSoundboard.shared.state : nil
        // Only while the deck has profiles: otherwise the app in front isn't the phone's business.
        state.frontApp = enabled && !PocketDeckStore.shared.deck.profiles.isEmpty ? frontApp : nil
    }

    private func frontChanged() {
        let next = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard next != frontApp else { return }
        frontApp = next
        if !PocketDeckStore.shared.deck.profiles.isEmpty { context?.changed() }
    }

    /// The phone went away: a soundboard it left open gives the microphone back.
    func setWatching(_ watching: Bool) {
        if !watching { PocketSoundboard.shared.setOpen(false) }
    }

    private func preferencesChanged() {
        let next = Self.isEnabled
        guard next != enabled else { return }
        enabled = next
        if next { publish() } else { context?.changed() }
    }

    private func publishSoon() {
        pendingPublish?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.publish() }
        pendingPublish = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// The deck with its icons, into the box when it differs from what's
    /// there; its pictures' boxes first, the changed ones, so a phone that
    /// sees the new deck finds them.
    private func publish() {
        guard let context, enabled else { return }
        var deck = PocketDeckStore.shared.deck
        let pictures = PocketDeckPictures.split(PocketDeckPictureStore.pictures(deck.pictureNames))
        deck.pictureSets = pictures.map(\.hash)
        let bare = deck.canonicalData().count
        deck.icons = PocketDeckIcons.icons(deck.appIcons, budget: max(0, PocketDeck.maxBytes - bare))
        let hash = deck.hash
        guard hash != sentHash, hash != sending else { return }
        sending = hash
        let link = context.link
        let pairing = context.pairing
        let part = PocketWeak(self)
        let body = PocketDeckBox(deck: deck)
        let sets = deck.pictureSets
        let changed = pictures.indices.filter { $0 >= sentPictureSets.count || sentPictureSets[$0] != sets[$0] }
        Task {
            var ok = true
            for index in changed where ok {
                ok = (try? await link.putBox(pairing.deckPicturesBoxID(index), pictures[index])) != nil
            }
            if ok { ok = (try? await link.putBox(pairing.deckBoxID, body)) != nil }
            DispatchQueue.main.async {
                guard let self = part.value, self.sending == hash else { return }
                self.sending = nil
                guard ok else { return }
                self.sentHash = hash
                self.sentPictureSets = sets
                self.context?.changed()
            }
        }
    }

    // MARK: Keys

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        if case .soundboard(let open) = command {
            guard enabled else { context?.reply(id, false, PocketDeckRules.off); return true }
            let problem = PocketSoundboard.shared.setOpen(open)
            context?.reply(id, problem == nil, problem)
            return true
        }
        let deck = PocketDeckStore.shared.deck
        let locked = RemoteControlService.screenLocked()
        switch command {
        case .deck(let keyID):
            run(PocketDeckRules.plan(deck.key(keyID), enabled: enabled, locked: locked, now: Self.now(),
                                     fileExists: { FileManager.default.fileExists(atPath: $0) }), key: keyID, id: id)
        case .deckGesture(let keyID, let gesture):
            run(PocketDeckRules.plan(deck.key(keyID), gesture: gesture, enabled: enabled, locked: locked, now: Self.now(),
                                     fileExists: { FileManager.default.fileExists(atPath: $0) }), key: keyID, id: id)
        case .deckDial(let keyID, let steps):
            run(PocketDeckRules.plan(dial: deck.key(keyID), steps: steps, enabled: enabled, locked: locked), key: keyID, id: id)
        default:
            return false
        }
        return true
    }

    /// Zenith fork: a multi-action or a dial's turn, one step after another
    /// (waits included). Only the last step answers the phone, or the first
    /// that fails; the others answer under ids of their own, which the phone
    /// ignores.
    private func runSequence(_ steps: [PocketDeckStep], key: String, id: UUID) {
        guard let first = steps.first else {
            context?.reply(id, true, nil)
            return
        }
        let rest = Array(steps.dropFirst())
        if case .wait(let milliseconds) = first {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) { [weak self] in
                self?.runSequence(rest, key: key, id: id)
            }
            return
        }
        if rest.isEmpty {
            run(first, key: key, id: id)
            return
        }
        run(first, key: key, id: UUID())
        // A beat between steps, so the front app takes each one.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60)) { [weak self] in
            self?.runSequence(rest, key: key, id: id)
        }
    }

    private func run(_ step: PocketDeckStep, key: String, id: UUID) {
        guard let context else { return }
        switch step {
        case .command(let command):
            context.perform(command, id)
        case .remote(let action):
            let result = PocketRemoteActions.perform(action, device: PocketRemotePart.phoneName(),
                                                     locked: RemoteControlService.screenLocked())
            context.reply(id, result.ok, result.message)
        case .open(let url):
            let opened = NSWorkspace.shared.open(url)
            context.reply(id, opened, opened ? nil : PocketDeckRules.badLink)
        case .openFile(let path):
            let opened = NSWorkspace.shared.open(URL(fileURLWithPath: path))
            context.reply(id, opened, opened ? nil : PocketDeckRules.missingFile)
        case .type(let text):
            guard PocketRemoteAccess.canPost else {
                context.reply(id, false, PocketRemoteText.needsAccessibility)
                return
            }
            let refusal = PocketRemoteKeyboard.type(text)
            context.reply(id, refusal == nil, refusal)
        case .shortcut(let name):
            runShortcut(name, id: id)
        case .sound(let sound):
            let refusal = PocketSoundboard.shared.toggle(key: key, sound: sound)
            context.reply(id, refusal == nil, refusal)
        case .stopSounds:
            PocketSoundboard.shared.stopAll()
            context.reply(id, true, nil)
        case .refuse(let message):
            context.reply(id, false, message)
        case .sequence(let steps):
            runSequence(steps, key: key, id: id)
        case .wait:
            context.reply(id, true, nil)
        }
    }

    /// One of the person's macOS Shortcuts, through the `shortcuts` tool.
    /// The phone hears back when it finished, or that it runs on after a few
    /// seconds (a Shortcut may take its time).
    private func runShortcut(_ name: String, id: UUID) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        var answered = false
        let answer: (Bool, String?) -> Void = { [weak self] ok, message in
            DispatchQueue.main.async {
                guard !answered else { return }
                answered = true
                self?.context?.reply(id, ok, message)
            }
        }
        process.terminationHandler = { finished in
            let ok = finished.terminationStatus == 0
            answer(ok, ok ? nil : "Your Mac couldn't run “\(name)”.")
        }
        do {
            try process.run()
        } catch {
            answer(false, "Your Mac couldn't run “\(name)”.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { answer(true, "“\(name)” is running on your Mac.") }
    }

    /// What the toggle keys turn around.
    static func now() -> PocketDeckNow {
        var settings: [String: Bool] = [:]
        if PocketPhoneSettingsRules.allowed() {
            for setting in PocketSettingsPart.settings {
                settings[setting.id] = PocketPhoneSettingsRules.isOn(setting, in: .standard)
            }
        }
        return PocketDeckNow(micMuted: AppFeature.micMute.isAvailable ? MicMuteService.shared.isMuted : nil,
                             awake: KeepAwakeManager.shared.isActive,
                             timerRunning: NotchTimerService.shared.session.hasSession,
                             settings: settings)
    }
}
