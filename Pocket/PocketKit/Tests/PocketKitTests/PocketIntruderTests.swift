// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

/// The wrong-password note travels in the Mac's state and an older state
/// without it still reads; its box has a name of its own.
@Suite struct PocketIntruderNoteTests {
    @Test func theNoteTravelsAndOldStatesStillRead() throws {
        var state = PocketMacState(macName: "MacBook")
        state.intruder = PocketIntruder(at: Date(timeIntervalSince1970: 1_800_000_000), attempts: 2, photoHash: "abc")
        let data = try JSONEncoder().encode(state)
        let back = try JSONDecoder().decode(PocketMacState.self, from: data)
        #expect(back.intruder == state.intruder)

        let old = try JSONEncoder().encode(PocketMacState(macName: "MacBook"))
        var json = try #require(JSONSerialization.jsonObject(with: old) as? [String: Any])
        json.removeValue(forKey: "intruder")
        let trimmed = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(PocketMacState.self, from: trimmed).intruder == nil)
    }

    @Test func thePhotoHasItsOwnBox() {
        let pairing = PocketPairing.make(relay: PocketRelayConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "k"),
                                         macName: "MacBook")
        let others = [pairing.macBoxID, pairing.phoneBoxID, pairing.wallpaperBoxID, pairing.artworkBoxID]
        #expect(!others.contains(pairing.intruderBoxID))
    }
}
