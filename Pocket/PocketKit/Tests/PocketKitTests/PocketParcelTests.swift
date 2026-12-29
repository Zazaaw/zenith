// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketParcelTests {
    private let relay = PocketRelayConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "a.b.c")

    private func together(_ parts: [Data]) -> Data? {
        var assembler = PocketParcel.Assembler()
        return parts.reduce(nil) { _, part in assembler.add(part) }
    }

    @Test func aStateSurvivesTheTrip() throws {
        let pairing = PocketPairing.make(relay: relay, macName: "Mac"), sealer = PocketSealer(pairing: pairing)
        var mac = PocketMacState(macName: "Mac")
        mac.claude = PocketClaude(sessions: (0..<20).map { .init(id: "s\($0)", project: "zenith", state: .working) })
        let envelope = PocketEnvelope(from: .mac, body: mac)
        let sealed = try sealer.pack(envelope, purpose: "box")
        #expect(sealed.count < (try sealer.seal(envelope, purpose: "box")).utf8.count / 2)
        let parts = PocketParcel.parts(sealed, counter: 7, size: 64)
        #expect(parts.count > 1 && parts.allSatisfy { $0.count <= 64 })
        let back = try sealer.unpack(#require(together(parts)), as: PocketMacState.self, purpose: "box")
        #expect(back.body == mac && back.from == .mac)
        #expect(throws: PocketSealError.self) { try sealer.unpack(sealed, as: PocketMacState.self, purpose: "other") }
        let stranger = PocketSealer(pairing: .make(relay: relay, macName: "Mac"))
        #expect(throws: PocketSealError.self) { try stranger.unpack(sealed, as: PocketMacState.self, purpose: "box") }
    }

    @Test func everySizeComesBackWhole() {
        for length in [1, 55, 56, 57, 112, 1000] {
            let data = Data((0..<length).map { UInt8($0 % 251) })
            #expect(together(PocketParcel.parts(data, counter: 1, size: 64)) == data)
        }
        #expect(PocketParcel.parts(Data(), counter: 1, size: 64).isEmpty)
        #expect(PocketParcel.parts(Data([1]), counter: 1, size: 8).isEmpty)
    }

    @Test func aBrokenParcelIsDroppedAndTheNextOneIsNot() {
        let data = Data(repeating: 9, count: 200)
        let one = PocketParcel.parts(data, counter: 1, size: 64), two = PocketParcel.parts(data, counter: 2, size: 64)
        var assembler = PocketParcel.Assembler()
        #expect(together([one[0], one[2], one[3]]) == nil)
        #expect(together([one[0], two[1], one[2], one[3]]) == nil)
        #expect(together([one[1]]) == nil && together([Data([1, 2])]) == nil)
        for part in [one[0], one[1]] { #expect(assembler.add(part) == nil) }
        #expect(two.reduce(nil) { _, part in assembler.add(part) } == data)
    }
}
