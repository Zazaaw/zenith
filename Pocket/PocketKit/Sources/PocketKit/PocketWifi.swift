// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

// Zenith fork: Wi-Fi. The Mac times the way out: to the router, past the
// provider, and the internet. On a network the person said is theirs it also
// tests the speed once an hour and lists what's connected; on any other,
// nobody else's things are looked at.

public struct PocketWifi: Codable, Hashable, Sendable {
    /// One look at the way out, in milliseconds there and back; nil: no answer.
    public struct Look: Codable, Hashable, Sendable {
        public var at: Date
        public var router: Int?
        public var provider: Int?
        public var internet: Int?
        public init(at: Date, router: Int? = nil, provider: Int? = nil, internet: Int? = nil) {
            self.at = at; self.router = router; self.provider = provider; self.internet = internet
        }
    }

    /// One hour of the day, over the days kept.
    public struct Hour: Codable, Hashable, Sendable {
        public var hour: Int
        public var mbps: Double
        /// Past the router, in that hour.
        public var provider: Int?
        public init(hour: Int, mbps: Double, provider: Int? = nil) { self.hour = hour; self.mbps = mbps; self.provider = provider }
    }

    public struct Device: Codable, Hashable, Sendable, Identifiable {
        public enum Kind: String, Codable, Sendable { case laptop, phone, tablet, watch, tv, printer, speaker, unknown }
        /// Not its address: a hash only this Mac can make.
        public var id: String
        public var name: String
        public var kind: Kind
        public var named = false
        public var mine = false
        public var first: Date
        public var seen: Date
        /// Joined after the Mac knew this network, and nobody named it yet.
        public var fresh = false
        public init(id: String, name: String, kind: Kind, named: Bool = false, mine: Bool = false, first: Date, seen: Date, fresh: Bool = false) {
            self.id = id; self.name = name; self.kind = kind; self.named = named; self.mine = mine; self.first = first; self.seen = seen; self.fresh = fresh
        }
    }

    public struct Network: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        /// "The kos"; nil until the person says what it is.
        public var name: String?
        /// Theirs to test and to look around in.
        public var mine = false
        public var look: Look?
        /// The last speed the Mac measured here, and when.
        public var mbps: Double?
        public var testedAt: Date?
        public var hours: [Hour] = []
        /// Days the hours were measured on.
        public var days = 0
        public var devices: [Device] = []
        /// macOS keeps the list from Zenith until Local Network is allowed.
        public var hidden = false
        public init(id: String, name: String? = nil, mine: Bool = false, look: Look? = nil, mbps: Double? = nil, testedAt: Date? = nil,
                    hours: [Hour] = [], days: Int = 0, devices: [Device] = [], hidden: Bool = false) {
            self.id = id; self.name = name; self.mine = mine; self.look = look; self.mbps = mbps; self.testedAt = testedAt
            self.hours = hours; self.days = days; self.devices = devices; self.hidden = hidden
        }

        /// What this line does when nothing is in the way: the speed three in four hours stay under.
        public var usual: Double? {
            guard hours.count >= 4 else { return nil }
            let sorted = hours.map(\.mbps).sorted()
            return sorted[min(sorted.count - 1, sorted.count * 3 / 4)]
        }

        public func isSlow(_ hour: Hour) -> Bool { usual.map { hour.mbps < $0 * 0.55 } ?? false }

        /// The longest run of slow hours, past midnight too.
        public var slow: [Hour] {
            let bad = Dictionary(uniqueKeysWithValues: hours.filter(isSlow).map { ($0.hour, $0) })
            var best: [Hour] = []
            for start in bad.keys where bad[(start + 23) % 24] == nil {
                let run = (0..<24).map { (start + $0) % 24 }.prefix { bad[$0] != nil }.compactMap { bad[$0] }
                if (run.count, run.map(\.mbps).max().map { -$0 } ?? 0) > (best.count, best.map(\.mbps).max().map { -$0 } ?? 0) { best = run }
            }
            return best
        }
    }

    public var networks: [Network]
    /// The network the Mac is on.
    public var here: String?
    /// The Mac is on a phone's hotspot, where nothing is tested.
    public var hotspot = false
    /// The Mac isn't on any network.
    public var offline = false
    public init(networks: [Network] = [], here: String? = nil, hotspot: Bool = false, offline: Bool = false) {
        self.networks = networks; self.here = here; self.hotspot = hotspot; self.offline = offline
    }

    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: (try? encoder.encode(self)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
}

public struct PocketWifiBox: Codable, Hashable, Sendable {
    public var hash: String
    public var wifi: PocketWifi
    public init(_ wifi: PocketWifi) { hash = wifi.hash; self.wifi = wifi }
}

extension PocketPairing {
    public var wifiBoxID: String { derive("box/wifi") }
}

public enum PocketWifiPresentation {
    /// Where it jams, from the Mac outwards.
    public enum Verdict: Equatable, Sendable { case unknown, out, router, provider, internet, fine }

    public static func verdict(_ network: PocketWifi.Network) -> Verdict {
        guard let look = network.look else { return .unknown }
        guard let internet = look.internet else { return .out }
        // Most of it before the router answers: the air between, not the line.
        if let router = look.router, router > 40, router * 2 > internet { return .router }
        if let provider = look.provider, provider - (look.router ?? 0) > 60 { return .provider }
        // Speed says it too, when it was measured within the hour or so.
        if let mbps = network.mbps, let usual = network.usual, let tested = network.testedAt, mbps < usual * 0.5, look.at.timeIntervalSince(tested) < 5400 { return .provider }
        if internet - (look.provider ?? look.router ?? 0) > 120 { return .internet }
        return .fine
    }

    static func moment(_ date: Date, _ calendar: Calendar) -> String {
        let hour = calendar.component(.hour, from: date)
        return hour >= 18 || hour < 4 ? "tonight" : "right now"
    }

    public static func hero(_ wifi: PocketWifi?, _ network: PocketWifi.Network?, now: Date, calendar: Calendar = .current) -> (String, String) {
        guard let wifi else { return ("Your Mac hasn't looked yet.", "It checks the way out every 15 minutes.") }
        guard let network else {
            if wifi.hotspot { return ("Your Mac is on a hotspot.", "Nothing is tested there, it would cost you data.") }
            return wifi.offline ? ("Your Mac isn't online.", "It looks again when it is.") : ("Your Mac hasn't looked yet.", "It checks the way out every 15 minutes.")
        }
        let when = network.look.map { moment($0.at, calendar) } ?? "", line = network.mine ? "provider" : "line"
        // Somewhere the Mac isn't now, it's what it was.
        let past = wifi.here != network.id
        switch verdict(network) {
        case .unknown: return ("Your Mac hasn't looked yet.", "It checks the way out every 15 minutes.")
        case .out: return (past ? "The internet was out." : "The internet is out.", network.look?.router == nil ? "The router doesn't answer either." : "Your router answers, so it's the \(line).")
        case .router: return (past ? "The Wi-Fi was weak." : "The Wi-Fi is weak \(when).", "The line behind the router is fine.")
        case .provider: return (past ? "The \(line) was slow." : "The \(line) is slow \(when).", network.look?.router == nil ? "It jams after the router." : network.mine ? "Your router is fine." : "The router is fine.")
        case .internet: return (past ? "The internet was slow." : "The internet is slow \(when).", "It's further away than your \(line).")
        case .fine: return (past ? "The line was quick." : network.mine ? "Your line is quick." : "The line is quick.", "Nothing to fix here.")
        }
    }

    public enum Stop: Int, CaseIterable, Sendable { case mac, router, provider, internet }

    /// Where the page points first.
    public static func trouble(_ network: PocketWifi.Network) -> Stop {
        switch verdict(network) { case .router: .router; case .internet: .internet; case .out: network.look?.router == nil ? .router : .provider; default: .provider }
    }

    public static func name(_ stop: Stop, mine: Bool) -> String {
        switch stop { case .mac: "This Mac"; case .router: "Router"; case .provider: mine ? "Provider" : "The line"; case .internet: "Internet" }
    }

    /// The bold words and the plain ones about one stop on the way.
    public static func words(_ stop: Stop, _ network: PocketWifi.Network) -> (String, String) {
        guard let look = network.look else { return ("Not looked at yet", "Your Mac checks every 15 minutes.") }
        let verdict = verdict(network)
        func ms(_ value: Int) -> String { value < 1 ? "under 1 ms" : "\(value) ms" }
        switch stop {
        case .mac:
            return ("Your Mac is fine", look.router.map { "It reaches the router in \(ms($0))." } ?? "It's on the network.")
        case .router:
            guard let router = look.router else { return verdict == .out ? ("The router doesn't answer", "Turn it off, wait ten seconds, and on again.") : ("The router keeps to itself", "It doesn't answer, but everything gets through.") }
            return verdict == .router ? ("It jams right here", "\(ms(router)) just to the router. Move closer to it.") : ("The router is fine", "Everything leaves it right away.")
        case .provider:
            if verdict == .out { return ("Nothing gets past here", "The router works. The rest doesn't answer.") }
            guard let provider = look.provider else { return ("It doesn't say", "This stop never answers, which is normal.") }
            let extra = max(0, provider - (look.router ?? 0))
            if verdict == .provider {
                return extra > 60 ? ("It jams right before here", "\(ms(extra)) to get in. It should be about 10.")
                    : ("It lets less through", network.mbps.map { "\(speed($0)) Mbps now, usually \(speed(network.usual ?? $0))." } ?? "Slower than usual.")
            }
            return ("Quick all the way", "In and out in \(ms(extra)).")
        case .internet:
            guard let internet = look.internet else { return ("Out of reach", "Nothing answers from here.") }
            return verdict == .internet ? ("The far end is slow", "\(ms(internet)) there and back.") : ("The internet is fine", "\(ms(internet)) there and back.")
        }
    }

    /// 42.6 below a hundred, 244 above.
    public static func speed(_ mbps: Double) -> String { mbps >= 99.95 ? String(Int(mbps.rounded())) : String(format: "%.1f", mbps) }

    /// What a speed is good for.
    public static func meaning(down: Double, answers: Int?) -> String {
        let good = down >= 80 ? "Fast enough for anything you do here."
            : down >= 30 ? "Enough for a video call and a film at the same time."
            : down >= 12 ? "Enough for a film or a call, one at a time."
            : down >= 4 ? "Enough to scroll and to call, not for a sharp film."
            : "Barely enough for messages."
        return good + (answers.map { $0 > 120 } == true ? " Answers take long, so calls may stutter." : "")
    }

    /// The heading over the hours.
    public static func heading(_ network: PocketWifi.Network) -> String {
        guard network.usual != nil else { return "Still getting to know it" }
        guard let worst = network.slow.min(by: { $0.mbps < $1.mbps }) else { return "Steady all day" }
        switch worst.hour {
        case 18...22: return "Slowest after dinner"
        case 23, 0...4: return "Slowest late at night"
        case 5...10: return "Slowest in the morning"
        case 11...14: return "Slowest around lunch"
        default: return "Slowest in the afternoon"
        }
    }

    /// "At the kos", "At Mum's house"
    public static func place(_ network: PocketWifi.Network) -> String {
        guard let name = network.name else { return "This network" }
        return "At " + (name.hasPrefix("The ") ? "the " + name.dropFirst(4) : name)
    }

    /// "6 things connected": those seen on the last looks.
    public static func connected(_ devices: [PocketWifi.Device], now: Date) -> String {
        let count = devices.count { now.timeIntervalSince($0.seen) < 45 * 60 }
        return count == 0 ? "Nothing connected now" : count == 1 ? "1 thing connected" : "\(count) things connected"
    }

    /// The day from its first measured hour to its last, starting at five in the morning.
    public static func span(_ hours: [PocketWifi.Hour]) -> [Int] {
        let places = hours.map { ($0.hour + 19) % 24 }
        guard let first = places.min(), let last = places.max() else { return [] }
        return (first...last).map { ($0 + 5) % 24 }
    }

    public static func clock(_ hour: Int) -> String { String(format: "%02d.00", (hour % 24 + 24) % 24) }

    /// Ready to send to an Indonesian provider, from what was measured and
    /// nothing else. Nil when there's nothing to complain about.
    public static func complaint(_ network: PocketWifi.Network, plan: Int?) -> String? {
        let slow = network.slow
        guard let first = slow.first, let last = slow.last, network.days > 0 else { return nil }
        let average = slow.map(\.mbps).reduce(0, +) / Double(slow.count)
        let time = first.hour >= 18 || first.hour < 4 ? "setiap malam " : first.hour < 11 ? "setiap pagi " : "setiap hari "
        var text = "Halo, internet saya melambat \(time)jam \(clock(first.hour)) sampai \(clock(last.hour + 1)). Rata-rata \(Int(average.rounded())) Mbps"
        text += plan.map { " dari paket \($0) Mbps" } ?? network.usual.map { ", padahal di jam lain \(Int($0.rounded())) Mbps" } ?? ""
        text += network.days == 1 ? ", dari catatan 1 hari." : ", dari catatan \(network.days) hari terakhir."
        if let router = network.look?.router, router <= 40 { text += " Router sudah saya cek, jawabannya \(max(1, router)) ms." }
        let way = slow.compactMap(\.provider)
        if !way.isEmpty { let mean = way.reduce(0, +) / way.count; if mean > 40 { text += " Yang lambat jalur setelah router, \(mean) ms." } }
        return text + " Mohon dicek ya."
    }

    /// "You, now", "20 minutes ago"
    public static func seen(_ device: PocketWifi.Device, now: Date, calendar: Calendar = .current) -> String {
        if device.fresh {
            let time = String(format: "%02d.%02d", calendar.component(.hour, from: device.first), calendar.component(.minute, from: device.first))
            return "First seen \(PocketMeetingsPresentation.day(device.first, now: now, calendar: calendar).lowercased()), \(time)"
        }
        let minutes = Int(now.timeIntervalSince(device.seen) / 60)
        let when = minutes < 45 ? "now" : minutes < 90 ? "an hour ago" : minutes < 24 * 60 ? "\(Int((Double(minutes) / 60).rounded())) hours ago" : minutes < 48 * 60 ? "yesterday" : "\(minutes / 1440) days ago"
        return device.mine ? "You, " + when : when.prefix(1).uppercased() + when.dropFirst()
    }

    public static func caption(_ wifi: PocketWifi?) -> String {
        guard let wifi, let network = wifi.networks.first(where: { $0.id == wifi.here }) else { return wifi?.hotspot == true ? "On a hotspot" : "Why it's slow, and where" }
        if network.devices.contains(where: \.fresh) { return "Something new joined" }
        switch verdict(network) {
        case .unknown: return "Why it's slow, and where"
        case .out: return "The internet is out"
        case .router: return "Weak Wi-Fi"
        case .provider: return network.mine ? "The provider is slow" : "The line is slow"
        case .internet: return "The internet is slow"
        case .fine: return "All good"
        }
    }

    // MARK: Best spot

    /// How well the router is heard from here, 0 to 100, from its last answers
    /// in milliseconds (nil: lost). Near it they're quick and even.
    public static func score(_ answers: [Double?]) -> Int {
        guard !answers.isEmpty else { return 0 }
        let got = answers.compactMap { $0 }.sorted()
        guard !got.isEmpty else { return 0 }
        let middle = got[got.count / 2], late = got[min(got.count - 1, got.count * 9 / 10)], lost = Double(answers.count - got.count) / Double(answers.count)
        let points = 100 - max(0, middle - 4) * 1.6 - max(0, late - middle - 3) * 0.7 - lost * 160
        return Int(min(100, max(0, points)).rounded())
    }

    public static func feel(_ score: Int) -> String { score > 74 ? "Great" : score > 52 ? "Good" : score > 30 ? "Weak" : "Too weak" }
}
