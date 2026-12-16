// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

private let relay = PocketRelayConfig(url: URL(string: "https://x.supabase.co")!, anonKey: "a.b.c")

@Suite struct FarConfigTests {
    @Test func readsAnAddressAsTyped() throws {
        let code = String(repeating: "k", count: 24)
        for typed in ["relay.me.workers.dev", " https://relay.me.workers.dev/ ", "wss://Relay.me.workers.dev/v1/x?y=1"] {
            let config = try #require(PocketFarConfig(address: typed, code: " \(code)\n"))
            #expect(config.url.absoluteString == "https://relay.me.workers.dev")
            #expect(config.code == code)
        }
        #expect(PocketFarConfig(address: "http://relay.me.workers.dev", code: code) == nil, "never in the clear")
        #expect(PocketFarConfig(address: "https://me:pass@relay.me.workers.dev", code: code) == nil)
        #expect(PocketFarConfig(address: "relay", code: code) == nil)
        #expect(PocketFarConfig(address: "", code: code) == nil)
        #expect(PocketFarConfig(address: "relay.me.workers.dev", code: "short") == nil)
        #expect(PocketFarConfig(address: "relay.me.workers.dev", code: code + "\r\nX: y") == nil, "no second header")
    }

    @Test func eachEndDialsItsOwnSideOfOneRoom() throws {
        let config = try #require(PocketFarConfig(address: "relay.me.workers.dev", code: String(repeating: "k", count: 24)))
        let pairing = PocketPairing.make(relay: relay, macName: "Mac")
        let room = pairing.farRoom
        #expect(room.count == 64)
        #expect(room != PocketPairing.make(relay: relay, macName: "Mac").farRoom)
        #expect(config.endpoint(room: room, as: .mac)?.absoluteString == "wss://relay.me.workers.dev/v1/\(room)/mac")
        #expect(config.endpoint(room: room, as: .phone)?.absoluteString == "wss://relay.me.workers.dev/v1/\(room)/phone")
    }

    @Test func theOfferCarriesItAndAnOlderOneReads() throws {
        let config = try #require(PocketFarConfig(address: "relay.me.workers.dev", code: String(repeating: "k", count: 24)))
        let offer = PocketRemoteOffer(buttons: true, trackpad: true, screen: true, far: config)
        #expect(try JSONDecoder().decode(PocketRemoteOffer.self, from: JSONEncoder().encode(offer)) == offer)
        let old = Data(#"{"buttons":true,"trackpad":true,"screen":false}"#.utf8)
        #expect(try JSONDecoder().decode(PocketRemoteOffer.self, from: old).far == nil)
    }
}

@Suite struct FarPacerTests {
    /// Plays `seconds` at 15 fps on a line of `bps` with `rtt` behind it.
    /// Returns the pacer, the worst age a frame arrived at, and how many went.
    private func play(_ pacer: inout PocketFarPacer, seconds: Double, rtt: Double, bps: (Double) -> Double)
        -> (worst: Double, sent: Int) {
        let start = 0.0
        var lineFree = start
        var arrivals: [(time: UInt64, at: Double, sentAt: Double)] = []
        var worst = 0.0, sent = 0
        var now = start
        while now < start + seconds {
            while let next = arrivals.first, next.at <= now {
                arrivals.removeFirst()
                _ = pacer.seen(next.time, at: next.at)
                if next.sentAt > start + seconds / 2 { worst = max(worst, next.at - next.sentAt) }
            }
            if pacer.maySend(at: now) {
                let time = UInt64(now * 1_000_000)
                pacer.sent(time, at: now)
                lineFree = max(lineFree, now) + Double(pacer.bitRate) / 15 / bps(now)
                arrivals.append((time, lineFree + rtt, now))
                sent += 1
            }
            now += 1.0 / 15
        }
        return (worst, sent)
    }

    @Test func aGoodLineGetsTheCeilingAndEveryFrame() {
        var pacer = PocketFarPacer()
        let run = play(&pacer, seconds: 30, rtt: 0.15) { _ in 5_000_000 }
        #expect(pacer.bitRate == PocketFarPacer.ceiling)
        #expect(run.sent > 440)
        #expect(run.worst < 0.25)
    }

    @Test func aSlowLineStaysRecent() {
        var pacer = PocketFarPacer()
        let run = play(&pacer, seconds: 40, rtt: 0.2) { _ in 250_000 }
        #expect(pacer.bitRate < 400_000)
        #expect(run.worst < 1, "no seconds of old picture queued up")
        #expect(run.sent > 200)
    }

    @Test func itComesBackWhenTheLineDoes() {
        var pacer = PocketFarPacer()
        _ = play(&pacer, seconds: 20, rtt: 0.2) { _ in 200_000 }
        #expect(pacer.bitRate < 350_000)
        pacer = PocketFarPacer()
        let run = play(&pacer, seconds: 80, rtt: 0.2) { $0 < 20 ? 200_000 : 5_000_000 }
        #expect(pacer.bitRate > 700_000)
        #expect(run.worst < 0.4)
    }

    @Test func nothingIsSentIntoSilence() {
        var pacer = PocketFarPacer()
        var sent = 0
        for i in 0..<150 {
            let now = Double(i) / 15
            if pacer.maySend(at: now) { pacer.sent(UInt64(i), at: now); sent += 1 }
        }
        #expect(sent <= PocketFarPacer.most)
        _ = pacer.seen(UInt64(sent), at: 10)
        #expect(pacer.maySend(at: 10))
        pacer.sent(500, at: 10)
        pacer.forget(500)
        #expect(pacer.maySend(at: 20), "a frame the encoder dropped isn't waited for")
    }

    @Test func dialingAgainSlowsDown() {
        #expect(PocketFarLink.delay(after: 0) < 0.5)
        #expect(PocketFarLink.delay(after: 3) > 2)
        #expect(PocketFarLink.delay(after: 40) == 8)
    }
}

/// Both ends through a real relay, when one is named:
///   POCKET_FAR_URL=… POCKET_FAR_CODE=… swift test --filter FarLink
@Suite(.enabled(if: ProcessInfo.processInfo.environment["POCKET_FAR_URL"] != nil)) struct FarLinkTests {
    final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

    private func until(_ seconds: Double = 15, _ done: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 20) where !done() { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func meetTalkPartAndMeetAgain() async throws {
        let environment = ProcessInfo.processInfo.environment
        let config = PocketFarConfig(url: URL(string: environment["POCKET_FAR_URL"]!)!, code: environment["POCKET_FAR_CODE"]!)
        let pairing = PocketPairing.make(relay: relay, macName: "Mac")
        let queue = DispatchQueue(label: "test.far")
        let mac = PocketFarLink(config: config, pairing: pairing, me: .mac, queue: queue, patience: 30)
        let phone = PocketFarLink(config: config, pairing: pairing, me: .phone, queue: queue)
        let macSide = Box<PocketLocalConnection?>(nil), phoneSide = Box<PocketLocalConnection?>(nil)
        let heard = Box<[Data]>([]), video = Box<[Data]>([]), meetings = Box(0)
        mac.onConnection = { connection in
            macSide.value = connection
            connection.onControl = { data in
                heard.value.append(data)
                connection.send(Data(repeating: 7, count: 300_000), on: .video)
            }
        }
        phone.onConnection = { connection in
            meetings.value += 1
            phoneSide.value = connection
            connection.onVideo = { video.value.append($0) }
            connection.send(Data("hi \(meetings.value)".utf8), on: .control)
        }
        phone.open(); mac.open()
        try await until { queue.sync { video.value.count == 1 } }
        #expect(queue.sync { heard.value } == [Data("hi 1".utf8)])
        #expect(queue.sync { video.value.first?.count } == 300_000)

        // The phone drops (a network change): both find each other again.
        queue.sync { phoneSide.value?.close("network changed") }
        try await until { queue.sync { video.value.count == 2 } }
        #expect(queue.sync { heard.value.last } == Data("hi 2".utf8))
        phone.close()
        try await until(5) { queue.sync { mac.state != .ready } }
        #expect(queue.sync { mac.state } != .ready, "the Mac hears the phone left")
        mac.close()
    }

    @Test func aStrangerInTheRoomGetsNothing() async throws {
        let environment = ProcessInfo.processInfo.environment
        let config = PocketFarConfig(url: URL(string: environment["POCKET_FAR_URL"]!)!, code: environment["POCKET_FAR_CODE"]!)
        let pairing = PocketPairing.make(relay: relay, macName: "Mac")
        // The same room, another key.
        var stranger = pairing
        stranger.key = PocketPairing.make(relay: relay, macName: "Mac").key
        let queue = DispatchQueue(label: "test.far.stranger")
        let mac = PocketFarLink(config: config, pairing: pairing, me: .mac, queue: queue, patience: 30)
        let phone = PocketFarLink(config: config, pairing: stranger, me: .phone, queue: queue)
        let met = Box(false)
        mac.onConnection = { _ in met.value = true }
        phone.onConnection = { _ in met.value = true }
        mac.open(); phone.open()
        try await Task.sleep(for: .seconds(5))
        #expect(queue.sync { met.value } == false)
        mac.close(); phone.close()
    }
}
