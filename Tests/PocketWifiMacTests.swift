// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Wi-Fi's rules on fixtures: what macOS's network tools print,
/// a week made into hours, and who joined. Nothing here reaches the network.
enum PocketWifiMacTests {
    typealias Rules = PocketWifiSupport
    static func run(_ suite: TestSuite) {
        suite.run("pocket-wifi-tools") { tools(suite) }
        suite.run("pocket-wifi-things") { things(suite) }
        suite.run("pocket-wifi-week") { week(suite) }
    }

    private static func tools(_ suite: TestSuite) {
        let service: [String: Any] = ["Router": "192.168.1.1", "InterfaceName": "en0", "ARPResolvedHardwareAddress": "a0:b:c:d:e:f"]
        suite.expect(Rules.way(global: ["PrimaryService": "x"], service: service) == .init(gateway: "192.168.1.1", interface: "en0", mac: "a0:0b:0c:0d:0e:0f"), "the way out")
        suite.expect(Rules.way(global: nil, service: nil) == nil, "no way out")
        suite.expect(Rules.way(global: nil, service: ["Router": "192.168.1.1", "InterfaceName": "utun4"]) == nil, "a tunnel isn't a router")
        let stops = Rules.stops(from: "traceroute to 1.1.1.1 (1.1.1.1), 4 hops max, 40 byte packets\n 1  192.168.1.1  7.759 ms  4.170 ms  5.301 ms\n 2  * * *\n 3  10.0.0.1  168.2 ms *  171.9 ms\n 4  1.1.1.1  172.0 ms\n")
        suite.expect(stops == [5, nil, 172, 172], "stops: \(stops)")
        suite.expect(Rules.ping(from: "64 bytes from 1.1.1.1: icmp_seq=0 ttl=56 time=5.741 ms\n64 bytes from 1.1.1.1: icmp_seq=1 ttl=56 time=6.203 ms\nRequest timeout for icmp_seq 2\n64 bytes from 1.1.1.1: icmp_seq=3 ttl=56 time=90 ms\n") == 6, "the middle answer")
        suite.expect(Rules.ping(from: "100.0% packet loss") == nil, "no answer")
        let near = Rules.neighbors(from: "rinas-iphone.lan (192.168.1.7) at a:bb:c:dd:e:ff on en0 ifscope [ethernet]\n? (192.168.1.8) at (incomplete) on en0 ifscope [ethernet]\n? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0\n? (224.0.0.251) at 1:0:5e:0:0:fb on en0\n? (192.168.1.9) at 10:22:33:44:55:66 on en0\n")
        suite.expect(near == [.init(ip: "192.168.1.7", mac: "0a:bb:0c:dd:0e:ff", host: "rinas-iphone.lan"), .init(ip: "192.168.1.9", mac: "10:22:33:44:55:66", host: nil)], "neighbors: \(near)")
        suite.expect(Rules.around("10.0.0.4").count == 253 && !Rules.around("10.0.0.4").contains("10.0.0.4") && Rules.around("x").isEmpty, "a /24 without itself")
        suite.expect(Rules.id("a", salt: "1") != Rules.id("a", salt: "2") && Rules.id("a", salt: "1").count == 16, "an address leaves only as a salted hash")
    }

    private static func things(_ suite: TestSuite) {
        suite.expect(Rules.name(host: "Rinas-iPhone.local", mac: "0a:bb:0c:dd:0e:ff") == "Rinas iPhone" && Rules.kind(host: "Rinas-iPhone.local") == .phone, "a name from the router")
        suite.expect(Rules.name(host: nil, mac: "0a:bb:0c:dd:0e:ff") == "A phone, probably" && Rules.name(host: nil, mac: "10:22:33:44:55:66") == "Something without a name", "no name")
        suite.expect(Rules.kind(host: "LG-TV") == .tv && Rules.kind(host: "DESKTOP-9A") == .laptop && Rules.kind(host: nil) == .unknown, "kinds")
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        var list = Rules.merged([], found: [("a", "This Mac", .laptop, true), ("b", "LG TV", .tv, false)], listedAt: nil, now: start)
        suite.expect(list.map(\.id) == ["a", "b"] && !list.contains(where: \.fresh), "the first list has nothing new in it")
        list = Rules.merged(list, found: [("c", "A phone, probably", .unknown, false)], listedAt: start, now: start.addingTimeInterval(86_400))
        suite.expect(list.first?.id == "c" && list.first?.fresh == true && list.count == 3, "someone new comes first: \(list.map(\.id))")
        list[0].named = true; list[0].name = "Rina"
        list = Rules.merged(list, found: [("c", "A phone, probably", .unknown, false)], listedAt: start, now: start.addingTimeInterval(16 * 86_400))
        suite.expect(list.first { $0.id == "c" }?.name == "Rina" && list.first { $0.id == "c" }?.fresh == false, "a given name stays")
        suite.expect(!list.contains { $0.id == "b" } && list.contains { $0.id == "a" }, "a stranger gone two weeks is forgotten, mine isn't")
        suite.expect(Rules.clean("  My\nTV ") == "My TV" && Rules.clean(" \n") == nil, "one line")
    }

    private static func week(_ suite: TestSuite) {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        var home = Rules.Known(id: "h", name: "The kos", mine: true, since: noon)
        home.samples = [.init(at: noon.addingTimeInterval(-8 * 86_400), internet: 9, mbps: 99),
                        .init(at: noon.addingTimeInterval(-86_400), router: 4, provider: 14, internet: 20, mbps: 40),
                        .init(at: noon, router: 4, provider: 24, internet: 30, mbps: 50),
                        .init(at: noon.addingTimeInterval(900), router: 5, provider: 12, internet: 20)]
        let cafe = Rules.Known(id: "c", since: noon, samples: [.init(at: noon, internet: 20)])
        let kept = Rules.pruned([cafe, home], now: noon.addingTimeInterval(1000))
        suite.expect(kept.map(\.id) == ["h", "c"] && kept[0].samples.count == 3, "a week is kept")
        let shared = Rules.shared(kept, here: "h", hotspot: false, offline: false, calendar: calendar)
        suite.expect(shared.networks.map(\.id) == ["h"], "a café nobody named isn't told")
        suite.expect(shared.networks[0].hours == [.init(hour: 12, mbps: 45, provider: 12)] && shared.networks[0].days == 2, "hours: \(shared.networks[0].hours)")
        suite.expect(shared.networks[0].mbps == 50 && shared.networks[0].look?.internet == 20, "the last of each")
        suite.expect(Rules.pruned([cafe], now: noon.addingTimeInterval(9 * 86_400)).isEmpty, "and is forgotten in a week")
        home.mine = false; home.devices = [.init(id: "x", name: "x", kind: .tv, first: noon, seen: noon)]
        suite.expect(Rules.shared([home], here: "h", hotspot: false, offline: false).networks[0].devices.isEmpty, "nobody's things on a network that isn't theirs")
    }
}
