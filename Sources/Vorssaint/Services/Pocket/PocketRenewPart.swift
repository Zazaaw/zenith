// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Combine
import Foundation

/// Zenith fork: Renew from the phone. Shares how long each sideloaded app
/// has left and how far a renewal is, and starts one. The phone names apps;
/// what runs is only the script their own install noted on this Mac
/// (`PocketRenewer`), and only one at a time.
final class PocketRenewPart: PocketPart {
    private var context: PocketPartContext?
    private var sinks = Set<AnyCancellable>()
    private var shared: PocketRenew?

    func start(_ context: PocketPartContext) {
        self.context = context
        shared = PocketRenewer.shared.shared()
        // objectWillChange comes before the change; the main queue's next turn reads it after.
        PocketRenewer.shared.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.look() }.store(in: &sinks)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.look() }.store(in: &sinks)
    }

    func stop() {
        sinks.removeAll()
        context = nil
    }

    func fill(_ state: inout PocketMacState) { state.renew = shared }

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        guard case .renew(let apps) = command else { return false }
        if let busy = PocketRenewer.shared.renewing.flatMap(PocketRenewer.shared.record) {
            context?.reply(id, false, "Your Mac is already renewing \(busy.name).")
        } else if PocketRenewer.shared.renew(apps) {
            context?.reply(id, true, nil)
        } else {
            context?.reply(id, false, "Your Mac has no install notes for that app.")
        }
        look()
        return true
    }

    private func look() {
        let next = PocketRenewer.shared.shared()
        guard next != shared else { return }
        shared = next
        context?.changed()
    }
}
