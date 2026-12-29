// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import PocketKit

/// Renewing the apps signed for 7 days, asked from here and done by Zenith.
extension PocketModel {
    /// A renewal asked for that the Mac hasn't started (or answered) yet.
    struct RenewAsk: Equatable {
        let id = UUID()
        let apps: [String]
        var unanswered = false
    }

    func renew(_ apps: [PocketRenew.App]) {
        let ids = PocketRenewPresentation.inTurn(apps).map(\.id)
        guard !ids.isEmpty else { return }
        renewAsk = RenewAsk(apps: ids)
        guard PocketDemo.isOn || canControl() else {
            Haptics.warning()
            renewAsk?.unanswered = true
            return
        }
        send(.renew(apps: ids))
    }

    /// The Mac's word on it: its next state tells the rest, so a yes only
    /// waits for that.
    func renewAnswered(_ result: PocketCommandResult) {
        guard result.ok else { renewAsk = nil; return }
        let asked = renewAsk?.id
        Task {
            try? await Task.sleep(for: .seconds(8))
            if renewAsk?.id == asked { renewAsk = nil }
        }
    }
}
