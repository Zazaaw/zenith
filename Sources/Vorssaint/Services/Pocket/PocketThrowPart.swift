// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Throw, from Zenith Pocket. The phone says when a finger
/// comes down on what it's about to throw and the notch opens into the
/// black hole (`PocketBlackHole`); what's thrown then comes as Send to Mac
/// does and `PocketDropPart` lands it through the hole. Nothing to share.
final class PocketThrowPart: PocketPart {
    private var context: PocketPartContext?

    func start(_ context: PocketPartContext) { self.context = context }

    func stop() {
        context = nil
        MainActor.assumeIsolated { PocketBlackHole.shared.close() }
    }

    func fill(_ state: inout PocketMacState) {}

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        guard case .throwHold(let holding) = command else { return false }
        MainActor.assumeIsolated {
            if holding { PocketBlackHole.shared.open() } else { PocketBlackHole.shared.close() }
        }
        context?.reply(id, true, nil)
        return true
    }
}
