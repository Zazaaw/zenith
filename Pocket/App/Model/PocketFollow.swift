// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import ActivityKit
import Foundation
import PocketKit

/// The Live Activity: started from the app or a button (iOS allows nothing
/// else without push), kept current whenever the Mac is heard, open or not.
/// While Claude's card shows, the Mac also signals each step it takes.
@MainActor
final class PocketFollow {
    static let shared = PocketFollow()

    /// The turn a Stop was asked for, so its end reads as stopped.
    private var stopped: String? {
        get { UserDefaults.standard.string(forKey: "pocketStoppedTurn") }
        set { UserDefaults.standard.set(newValue, forKey: "pocketStoppedTurn") }
    }

    private struct Shown {
        let id: String
        let attributes: PocketCardAttributes
        let card: PocketCard
    }

    /// The cards on the Lock Screen now; iOS keeps them across launches.
    private var shown: [Shown] {
        Activity<PocketCardAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .map { Shown(id: $0.id, attributes: $0.attributes, card: $0.content.state) }
    }

    func isFollowing(_ kind: PocketCard.Kind) -> Bool { shown.contains { $0.attributes.kind == kind } }

    static var isAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// At launch, and after a card came or went.
    func sync() {
        let follows = isFollowing(.claude)
        WakeListener.shared.followSteps(follows)
        if WidgetVault.followsClaude != follows { WidgetVault.followsClaude = follows }
    }

    // MARK: Starting

    @discardableResult
    func followClaude() async -> Bool {
        guard let mac = await latest(), let session = PocketCard.session(mac.state),
              let card = PocketCard.claude(mac.state, sessionID: session.id, stopped: stopped, heardAt: mac.heardAt, hides: hides) else { return false }
        return await start(card, PocketCardAttributes(kind: .claude, sessionID: session.id))
    }

    @discardableResult
    func followTimer() async -> Bool {
        guard let mac = await latest(),
              let card = PocketCard.timer(mac.state, total: nil, heardAt: mac.heardAt, now: Date()) else { return false }
        return await start(card, PocketCardAttributes(kind: .timer))
    }

    private func start(_ card: PocketCard, _ attributes: PocketCardAttributes) async -> Bool {
        for old in shown where old.attributes.kind == attributes.kind { await Self.end(old.id) }
        let started = (try? Activity.request(attributes: attributes, content: Self.content(card))) != nil
        sync()
        return started
    }

    func unfollow(_ kind: PocketCard.Kind) async {
        for card in shown where card.attributes.kind == kind { await Self.end(card.id) }
        sync()
    }

    private var hides: Bool { PocketNotices.shared.settings.hidesDetails }

    private func latest() async -> PocketWatchSnapshot? {
        guard let pairing = PairingStore.load() else { return nil }
        return await WidgetVault.current(pairing).mac
    }

    // MARK: Keeping up

    func heard(_ state: PocketMacState, heardAt: Date) async {
        for each in shown {
            let next: PocketCard?
            switch each.attributes.kind {
            case .claude:
                next = PocketCard.claude(state, sessionID: each.attributes.sessionID ?? "", stopped: stopped, heardAt: heardAt, hides: hides)
            case .timer:
                next = PocketCard.timer(state, total: each.card.total, heardAt: heardAt, now: Date())
            }
            guard let next else { await Self.end(each.id); continue }
            // The same card again only pushes back when it goes quiet.
            var same = next
            same.heardAt = each.card.heardAt
            same.left = each.card.left
            if same == each.card, heardAt.timeIntervalSince(each.card.heardAt) < 5 * 60 { continue }
            await Self.update(each.id, Self.content(next))
        }
        sync()
    }

    // MARK: Its buttons

    func press(_ button: CardButton, about: String) async {
        switch button {
        case .deny:
            await answer(about, allow: false)
        case .stop:
            let mac = WidgetVault.load()?.mac
            if let mac, let session = mac.state.claude?.sessions.first(where: { $0.id == about }) {
                stopped = PocketCard.turn(session)
                await heard(mac.state, heardAt: mac.heardAt)
            }
            if await send(.claudeStop(sessionID: about)) == false {
                stopped = nil
                if let mac { await heard(mac.state, heardAt: mac.heardAt) }
            }
        case .checkAgain:
            await send(.refresh, anyway: true)
        case .pause: await send(.pauseTimer(true))
        case .resume: await send(.pauseTimer(false))
        case .endTimer:
            if await send(.timer(minutes: nil, label: nil)) { await unfollow(.timer) }
        }
    }

    /// Allow or Deny, from the card or a notification.
    @discardableResult
    func answer(_ questionID: String, allow: Bool) async -> Bool {
        let asking = shown.first { $0.card.questionID == questionID }
        if let asking {
            // Said at once: the Mac takes a few seconds to show it moved on.
            var card = asking.card
            card.face = .stopping
            card.status = "Sending"
            card.title = allow ? "Allowed" : "Denied"
            card.questionID = nil
            await Self.update(asking.id, Self.content(card))
        }
        let sent = await send(.answer(questionID: questionID, allow: allow))
        if !sent, let asking { await Self.update(asking.id, Self.content(asking.card)) }
        return sent
    }

    @discardableResult
    private func send(_ command: PocketCommand, anyway: Bool = false) async -> Bool {
        do {
            try await WidgetCommand.send(command, anyway: anyway)
        } catch {
            PocketNotices.shared.didNotArrive()
            return false
        }
        if let mac = WidgetVault.load()?.mac { await PocketHeard.tell(mac.state, heardAt: mac.heardAt) }
        return true
    }

    // MARK: iOS

    nonisolated private static func content(_ card: PocketCard) -> ActivityContent<PocketCard> {
        ActivityContent(state: card, staleDate: card.staleAt)
    }

    nonisolated private static func update(_ id: String, _ content: ActivityContent<PocketCard>) async {
        await Activity<PocketCardAttributes>.activities.first { $0.id == id }?.update(content)
    }

    nonisolated private static func end(_ id: String) async {
        await Activity<PocketCardAttributes>.activities.first { $0.id == id }?.end(nil, dismissalPolicy: .immediate)
    }
}

/// Every place the Mac is heard (the open app, a Bluetooth wake, a
/// background refresh) tells the same two: the notifications and the card.
@MainActor
enum PocketHeard {
    static func tell(_ state: PocketMacState, heardAt: Date) async {
        guard !PocketDemo.isOn else { return }
        PocketNotices.shared.heard(state, heardAt: heardAt)
        await PocketFollow.shared.heard(state, heardAt: heardAt)
    }
}
