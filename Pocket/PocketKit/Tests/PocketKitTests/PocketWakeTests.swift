// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketWakeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let relay = PocketRelayConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "a.b.c")

    private func session(_ state: PocketClaude.Session.State, steps: [PocketClaude.Step] = []) -> PocketMacState {
        var mac = PocketMacState(macName: "Mac")
        mac.claude = PocketClaude(sessions: [.init(id: "s", project: "zenith", state: state, turnStartedAt: now, steps: steps)])
        return mac
    }

    @Test func eachPairingHasItsOwnUUIDs() {
        let a = PocketPairing.make(relay: relay, macName: "Mac"), b = PocketPairing.make(relay: relay, macName: "Mac")
        let ids = [a.wakeServiceID, a.wakeCharacteristicID, a.followsCharacteristicID, b.wakeServiceID]
        #expect(Set(ids).count == 4)
        #expect(a.wakeServiceID == PocketPairing(relay: relay, pairID: a.pairID, key: b.key, macName: "Other").wakeServiceID)
        #expect(Array(a.wakeServiceID.uuidString)[14] == "8")
    }

    @Test func claudeChangingStateWakes() {
        let keys = PocketWake.keys(session(.working))
        #expect(keys != PocketWake.keys(session(.asking)))
        #expect(keys != PocketWake.keys(session(.waiting)))
        let step = PocketClaude.Step(id: "1", tool: "Bash", phase: .running, startedAt: now)
        // A step alone moves only the Live Activity.
        #expect(keys == PocketWake.keys(session(.working, steps: [step])))
        #expect(PocketWake.steps(session(.working)) != PocketWake.steps(session(.working, steps: [step])))
        #expect(PocketWake.steps(session(.waiting, steps: [step])).isEmpty)
    }

    @Test func smallChangesDoNot() {
        var a = PocketMacState(macName: "Mac", battery: .init(percent: 80, charging: false), coding: .init(seconds: 60))
        let keys = PocketWake.keys(a)
        a.battery?.percent = 61
        a.coding?.seconds = 1200
        a.nowPlaying = .init(title: "Song", artist: "Someone", playing: true)
        #expect(PocketWake.keys(a) == keys)
    }

    @Test func sitesTimersAndLowBatteriesDo() {
        var mac = PocketMacState(macName: "Mac", battery: .init(percent: 20, charging: false))
        let base = PocketWake.keys(mac)
        #expect(base.contains("low mac"))
        mac.battery?.charging = true
        #expect(!PocketWake.keys(mac).contains("low mac"))
        mac.sites = PocketSites(sites: [.init(url: "https://a.b", name: "a", status: .down), .init(url: "https://c.d", name: "c", status: .up)])
        #expect(PocketWake.keys(mac).contains("down https://a.b") && !PocketWake.keys(mac).contains("down https://c.d"))
        mac.tools = PocketTools(timer: .init(label: "Tea", endsAt: now))
        let running = PocketWake.keys(mac)
        mac.tools?.timer = .init(label: "Tea", remaining: 60, paused: true)
        #expect(running != PocketWake.keys(mac))
        mac.accessories = [.init(id: "x", name: "AirPods", kind: "airpods", percent: 12, charging: false),
                           .init(id: "y", name: "Mouse", kind: "mouse", percent: nil, charging: false)]
        #expect(PocketWake.keys(mac).contains("low x") && !PocketWake.keys(mac).contains("low y"))
    }

    @Test func theSignalIsOnlyACounter() {
        #expect(Array(PocketWake.payload(258)) == [0, 0, 1, 2])
    }

    @Test func thePhoneAsksForAnotherSignalWhenItCouldNotRead() {
        #expect(PocketWake.Asks(PocketWake.Asks([.steps, .again]).data) == [.steps, .again])
        // What a Pocket from before says still reads the same.
        #expect(PocketWake.Asks(Data([1])) == .steps && PocketWake.Asks(Data([0])) == [] && PocketWake.Asks(nil) == [])
        let waits = (1...4).compactMap(PocketWake.wait(afterMisses:))
        #expect(waits.count == 4 && waits == waits.sorted())
        #expect(PocketWake.wait(afterMisses: 5) == nil && PocketWake.wait(afterMisses: 0) == nil)
    }
}
