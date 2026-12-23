// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the island's word before Pocket on the paired iPhone stops
/// opening (a free Apple ID's 7 days), and once it has. The date arrives
/// with the phone's battery report (PocketService); this keeps it, shows it
/// to Settings, and waits for the next notice with one timer, set again
/// when a new date arrives and whenever PocketService syncs (a preference,
/// the Mac waking). It runs only while Pocket is on and paired, never in
/// tests, the selftest or the catalog (`ZenithQuiet`). Used on the main thread.
final class PocketExpiryReminder {
    static let shared = PocketExpiryReminder()

    private let store = PocketStore.shared
    private var loaded = false
    private var record: PocketExpiryRecord?
    private var running = false
    private var timer: Timer?

    private init() {}

    private var text: ZenithPocketExpiryStrings { ZenithStrings.pocketExpiry(L10n.shared.language) }

    /// From PocketService's sync: whether a phone is paired. Asleep it keeps
    /// waiting; the sync on wake sets the timer again.
    func sync(paired: Bool) {
        load()
        running = paired && PocketService.isEnabled && !ZenithQuiet.isOn
        update(now: Date())
    }

    /// A report from the phone, read at `readAt`, with its expiry or none.
    func received(_ expiresAt: Date?, phone: String?, readAt: Date) {
        load()
        let next = PocketExpiryRules.merged(record, reported: expiresAt, phone: phone, readAt: readAt, now: Date())
        guard next != record else { return }
        keep(next)
        update(now: Date())
    }

    /// Unpaired: the date was that phone's.
    func forget() {
        load()
        guard record != nil else { return }
        keep(nil)
        update(now: Date())
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        record = PocketExpiryRules.load()
        if store.expiry != record { store.expiry = record }
    }

    private func keep(_ next: PocketExpiryRecord?) {
        record = next
        PocketExpiryRules.save(next)
        if store.expiry != next { store.expiry = next }
    }

    /// The notice due now, then the timer for the next one.
    private func update(now: Date) {
        timer?.invalidate()
        timer = nil
        guard running, PocketExpiryRules.remindersOn(), var record else { return }
        if let due = PocketExpirySchedule.due(record, now: now) {
            record = PocketExpirySchedule.marking(due, in: record)
            keep(record)
            let words = PocketExpiryText.notice(due, record: record, now: now, text: text)
            // Zenith fork: with Pocket's install note, the notice offers to renew it (PocketRenewer).
            let renew = PocketRenewer.shared.record(PocketRenewer.pocketBundle) != nil ? PocketRenewer.pocketBundle : nil
            ZenithNoticeCenter.shared.pocketExpiry(title: words.title, subtitle: words.subtitle, expired: due == .expired,
                                                   renew: renew)
        }
        guard let next = PocketExpirySchedule.nextWake(record, now: now) else { return }
        let timer = Timer(fire: max(next, now.addingTimeInterval(1)), interval: 0, repeats: false) { [weak self] _ in
            self?.update(now: Date())
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

#if VORSSAINT_DEVELOPMENT
// Zenith fork: sample state for the island catalog (IslandCatalog). Nothing
// else calls this, and the release build does not have it.
extension PocketExpiryReminder {
    /// A fixed date, as if the phone had sent it. Nothing is saved and no
    /// timer runs (the catalog runs quiet).
    func catalogPose(_ next: PocketExpiryRecord?) {
        loaded = true
        record = next
        store.expiry = next
    }
}
#endif
