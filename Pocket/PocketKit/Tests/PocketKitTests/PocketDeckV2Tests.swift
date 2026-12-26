// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

/// Deck v2: Key Logic, multi-actions, dials and per-app profiles.
@Suite struct PocketDeckV2Tests {
    private func decoded(_ json: String) throws -> PocketDeck {
        try JSONDecoder().decode(PocketDeck.self, from: Data(json.utf8))
    }

    @Test func olderDecksReadAsBefore() throws {
        let deck = try decoded(#"{"keys":[{"id":"a","title":"A","icon":{"symbol":{"_0":"star"}},"tint":"blue","action":{"keepAwake":{}}}],"icons":{},"pictureSets":[]}"#)
        #expect(deck.profiles.isEmpty)
        #expect(deck.keys.first?.hold == nil && deck.keys.first?.doubleTap == nil)
        // A deck without profiles or Key Logic encodes as it did, so its hash holds.
        let plain = PocketDeck(keys: [PocketDeckKey(id: "a", title: "A", icon: .symbol("star"), action: .keepAwake)])
        let text = String(decoding: plain.canonicalData(), as: UTF8.self)
        #expect(!text.contains("profiles") && !text.contains("hold") && !text.contains("doubleTap"))
    }

    @Test func keyLogicPicksTheAction() {
        let key = PocketDeckKey(id: "k", title: "", icon: .symbol("star"), action: .remote(.playPause),
                                hold: .remote(.next), doubleTap: .remote(.previous))
        #expect(key.action(for: .tap) == .remote(.playPause))
        #expect(key.action(for: .hold) == .remote(.next))
        #expect(key.action(for: .doubleTap) == .remote(.previous))
        let plain = PocketDeckKey(id: "p", title: "", icon: .symbol("star"), action: .keepAwake)
        #expect(plain.action(for: .hold) == .keepAwake && plain.action(for: .doubleTap) == .keepAwake)
        #expect(PocketDeckPresentation.logicMarks(key).count == 2 && PocketDeckPresentation.logicMarks(plain).isEmpty)
    }

    @Test func profilesHoldTheirOwnKeys() throws {
        let figma = PocketDeckProfile(id: "f", bundleID: "com.figma.Desktop", name: "Figma",
                                      keys: [PocketDeckKey(id: "frame", title: "Frame", icon: .symbol("square"), action: .keepAwake)])
        let deck = PocketDeck(keys: [], profiles: [figma])
        #expect(deck.key("frame")?.title == "Frame")
        #expect(deck.profile(for: "com.figma.Desktop")?.name == "Figma")
        #expect(deck.profile(for: "com.apple.Safari") == nil && deck.profile(for: nil) == nil)
        #expect(deck.allKeys.map(\.id) == ["frame"])
        let back = try JSONDecoder().decode(PocketDeck.self, from: deck.canonicalData())
        #expect(back == deck)
    }

    @Test func newerActionsStayReadable() throws {
        // A dial a newer Zenith adds reads as a key this build can't press, and a hold it can't read as none.
        let deck = try decoded(#"{"keys":[{"id":"d","title":"","icon":{"symbol":{"_0":"dial.low"}},"tint":"blue","action":{"dial":{"_0":"timeline"}},"hold":{"teleport":{}}}]}"#)
        #expect(deck.keys.first?.action == .unsupported)
        #expect(deck.keys.first?.hold == nil)
        let multi = PocketDeckAction.multi([.remote(.playPause), .pause(milliseconds: 300), .keepAwake])
        let data = try JSONEncoder().encode(multi)
        #expect(try JSONDecoder().decode(PocketDeckAction.self, from: data) == multi)
    }

    @Test func stepsAndFaces() {
        #expect(PocketDeckAction.keepAwake.isStep && PocketDeckAction.pause(milliseconds: 200).isStep)
        #expect(!PocketDeckAction.folder([]).isStep && !PocketDeckAction.multi([]).isStep && !PocketDeckAction.dial(.volume).isStep)
        let multi = PocketDeckKey(id: "m", title: "", icon: .symbol("list.bullet"),
                                  action: .multi([.keepAwake, .pause(milliseconds: 200), .muteMic]))
        #expect(PocketDeckPresentation.face(multi, state: nil, now: Date()).detail == "2 steps")
        let dial = PocketDeckKey(id: "v", title: "", icon: .symbol("speaker"), action: .dial(.volume))
        #expect(PocketDeckPresentation.face(dial, state: nil, now: Date()).title == "Volume")
    }
}
