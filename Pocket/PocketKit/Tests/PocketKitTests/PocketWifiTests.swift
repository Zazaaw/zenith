// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite("Wi-Fi")
struct PocketWifiTests {
    typealias Words = PocketWifiPresentation
    let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }()
    var night: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 21, minute: 40))! }
    func network(_ look: PocketWifi.Look?, mine: Bool = true) -> PocketWifi.Network { .init(id: "a", name: "The kos", mine: mine, look: look) }
    func hours(slow: [Int]) -> [PocketWifi.Hour] { (6...23).map { .init(hour: $0, mbps: slow.contains($0) ? 12 : 45, provider: slow.contains($0) ? 168 : 12) } }

    @Test("Names places, counts who is here, lays out the day")
    func page() {
        #expect(Words.place(network(nil)) == "At the kos")
        #expect(Words.place(.init(id: "a", name: "Mum's house")) == "At Mum's house")
        #expect(Words.place(.init(id: "a")) == "This network")
        let here = PocketWifi.Device(id: "1", name: "TV", kind: .tv, first: night, seen: night), gone = PocketWifi.Device(id: "2", name: "TV", kind: .tv, first: night, seen: night.addingTimeInterval(-7200))
        #expect(Words.connected([here, gone], now: night) == "1 thing connected")
        #expect(Words.connected([gone], now: night) == "Nothing connected now")
        #expect(Words.span([.init(hour: 22, mbps: 1), .init(hour: 1, mbps: 1), .init(hour: 20, mbps: 1)]) == [20, 21, 22, 23, 0, 1])
        #expect(Words.span([]).isEmpty)
    }

    @Test("Says where it jams")
    func verdicts() {
        #expect(Words.verdict(network(nil)) == .unknown)
        #expect(Words.verdict(network(.init(at: night, router: 4, provider: 172, internet: 180))) == .provider)
        #expect(Words.verdict(network(.init(at: night, router: 90, provider: 98, internet: 110))) == .router)
        #expect(Words.verdict(network(.init(at: night, router: 4, provider: 12, internet: 240))) == .internet)
        #expect(Words.verdict(network(.init(at: night, router: 4, provider: 12, internet: 20))) == .fine)
        #expect(Words.verdict(network(.init(at: night, router: 4))) == .out)
        // A router that never answers isn't a problem by itself.
        #expect(Words.verdict(network(.init(at: night, provider: 12, internet: 20))) == .fine)
        // Quick answers, but far less gets through than usual.
        var tight = network(.init(at: night, router: 4, provider: 12, internet: 20))
        tight.hours = hours(slow: []); tight.mbps = 11; tight.testedAt = night.addingTimeInterval(-600)
        #expect(Words.verdict(tight) == .provider)
        #expect(Words.words(.provider, tight).1 == "11.0 Mbps now, usually 45.0.")
        tight.testedAt = night.addingTimeInterval(-3 * 3600)
        #expect(Words.verdict(tight) == .fine)
    }

    @Test("The sentence on top")
    func hero() {
        let slow = network(.init(at: night, router: 4, provider: 172, internet: 180))
        #expect(Words.hero(.init(networks: [slow], here: "a"), slow, now: night, calendar: calendar) == ("The provider is slow tonight.", "Your router is fine."))
        #expect(Words.hero(.init(networks: [slow], here: "b"), slow, now: night, calendar: calendar).0 == "The provider was slow.")
        let office = network(.init(at: night, router: 7, provider: 12, internet: 20), mine: false)
        #expect(Words.hero(.init(networks: [office], here: "a"), office, now: night, calendar: calendar) == ("The line is quick.", "Nothing to fix here."))
        #expect(Words.hero(.init(hotspot: true), nil, now: night).0 == "Your Mac is on a hotspot.")
        #expect(Words.words(.provider, slow) == ("It jams right before here", "168 ms to get in. It should be about 10."))
    }

    @Test("Slow hours are found, past midnight too")
    func slow() {
        var a = network(nil); a.hours = hours(slow: [19, 20, 21])
        #expect(a.slow.map(\.hour) == [19, 20, 21] && Words.heading(a) == "Slowest after dinner")
        a.hours = (0...23).map { .init(hour: $0, mbps: [23, 0, 1].contains($0) ? 5 : 40) }
        #expect(a.slow.map(\.hour) == [23, 0, 1] && Words.heading(a) == "Slowest late at night")
        a.hours = hours(slow: [])
        #expect(a.slow.isEmpty && Words.heading(a) == "Steady all day")
        a.hours = [.init(hour: 9, mbps: 40)]
        #expect(Words.heading(a) == "Still getting to know it")
    }

    @Test("The complaint says only what was measured")
    func complaint() {
        var a = network(.init(at: night, router: 4, provider: 172, internet: 180)); a.hours = hours(slow: [19, 20, 21]); a.days = 7
        #expect(Words.complaint(a, plan: 50) == "Halo, internet saya melambat setiap malam jam 19.00 sampai 22.00. Rata-rata 12 Mbps dari paket 50 Mbps, dari catatan 7 hari terakhir. Router sudah saya cek, jawabannya 4 ms. Yang lambat jalur setelah router, 168 ms. Mohon dicek ya.")
        #expect(Words.complaint(a, plan: nil)?.contains(", padahal di jam lain 45 Mbps") == true)
        a.hours = hours(slow: [])
        #expect(Words.complaint(a, plan: 50) == nil)
    }

    @Test("Who's on it")
    func devices() {
        var device = PocketWifi.Device(id: "x", name: "iPhone", kind: .phone, mine: true, first: night.addingTimeInterval(-86_400 * 9), seen: night.addingTimeInterval(-60))
        #expect(Words.seen(device, now: night, calendar: calendar) == "You, now")
        device.mine = false; device.seen = night.addingTimeInterval(-3 * 3600)
        #expect(Words.seen(device, now: night, calendar: calendar) == "3 hours ago")
        device.fresh = true; device.first = night.addingTimeInterval(-3600 * 2)
        #expect(Words.seen(device, now: night, calendar: calendar) == "First seen today, 19.40")
    }

    @Test("A spot is worth its answers")
    func spot() {
        #expect(Words.score([]) == 0 && Words.score([nil, nil]) == 0)
        let near = Words.score(Array(repeating: 4, count: 20)), far = Words.score((0..<20).map { $0 % 4 == 0 ? nil : 20 + Double($0) })
        #expect(near == 100 && far < 40 && Words.feel(near) == "Great")
        #expect(Words.speed(42.61) == "42.6" && Words.speed(244.4) == "244")
    }

    @Test("Messages survive the trip, and an older state still reads")
    func wire() throws {
        for command in [PocketCommand.wifiLook(phone: "192.168.1.9"), .nameNetwork(id: "a", name: "The kos", mine: true), .nameDevice(networkID: "a", id: "x", name: "TV", mine: false)] {
            #expect(try JSONDecoder().decode(PocketCommand.self, from: JSONEncoder().encode(command)) == command)
        }
        let box = PocketWifiBox(.init(networks: [network(.init(at: night, router: 4))], here: "a"))
        #expect(try JSONDecoder().decode(PocketWifiBox.self, from: JSONEncoder().encode(box)) == box)
    }
}
