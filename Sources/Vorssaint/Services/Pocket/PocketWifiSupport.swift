// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

/// Zenith fork: Wi-Fi on plain values: what macOS's own network tools
/// printed, a week of looks made into hours, and who joined. Nothing here
/// reaches the network.
enum PocketWifiSupport {
    /// Bool, default true.
    static let enabledKey = "zenithPocketWifi"
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: enabledKey) as? Bool ?? true }

    static let interval: TimeInterval = 15 * 60
    static let firstDelay: TimeInterval = 30
    /// The phone's page opening looks again only when the last look is older.
    static let lookAgainAfter: TimeInterval = 60
    /// One small download an hour, only on a network that's theirs.
    static let speedInterval: TimeInterval = 58 * 60
    static let speedBytes = 10_000_000
    static let speedSeconds: TimeInterval = 4
    static let keepFor: TimeInterval = 7 * 86_400
    /// A thing nobody named is forgotten after this long away.
    static let forgetAfter: TimeInterval = 14 * 86_400
    static let maximumNetworks = 12
    static let maximumDevices = 60
    static let probe = "1.1.1.1"

    // MARK: Memory

    struct Sample: Codable, Equatable {
        var at: Date
        var router: Int?
        var provider: Int?
        var internet: Int?
        var mbps: Double?
    }
    struct Known: Codable, Equatable {
        var id: String
        var name: String?
        var mine = false
        var since: Date
        var samples: [Sample] = []
        var devices: [PocketWifi.Device] = []
        /// When its things were first listed, so the first list isn't all "new".
        var listedAt: Date?
        /// macOS showed nobody at all: Zenith isn't allowed on the local network.
        var hidden: Bool?
    }

    // MARK: What the tools print

    struct Way: Equatable { var gateway: String; var interface: String; var mac: String }

    /// macOS's own record of the network it's on. The router's hardware
    /// address in it tells one 192.168.1.1 from another.
    static func way(global: [String: Any]?, service: [String: Any]?) -> Way? {
        guard let gateway = service?["Router"] as? String ?? global?["Router"] as? String, address(gateway) != nil,
              let interface = service?["InterfaceName"] as? String ?? global?["PrimaryInterface"] as? String,
              let mac = (service?["ARPResolvedHardwareAddress"] as? String).flatMap(normal) else { return nil }
        return Way(gateway: gateway, interface: interface, mac: mac)
    }

    static func address(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        return parts.count == 4 && text.split(separator: ".").count == 4 ? parts : nil
    }

    /// `traceroute -n`: the middle answer of each stop, nil where none came.
    static func stops(from text: String) -> [Int?] {
        var stops: [Int?] = []
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard let first = words.first, let number = Int(first), number == stops.count + 1 else { continue }
            let times = words.indices.dropFirst().filter { words[$0] == "ms" }.compactMap { Double(words[$0 - 1]) }.sorted()
            stops.append(times.isEmpty ? nil : Int(times[times.count / 2].rounded()))
        }
        return stops
    }

    /// `ping`: the middle answer.
    static func ping(from text: String) -> Int? {
        let times = text.split(separator: "\n").compactMap { line -> Double? in
            guard let range = line.range(of: "time=") else { return nil }
            return Double(line[range.upperBound...].prefix { $0.isNumber || $0 == "." })
        }.sorted()
        return times.isEmpty ? nil : Int(times[times.count / 2].rounded())
    }

    struct Neighbor: Equatable { var ip: String; var mac: String; var host: String? }

    /// `arp -a`: everything that answered, with its name when the router gave one.
    static func neighbors(from text: String) -> [Neighbor] {
        var seen = Set<String>()
        return text.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ").map(String.init)
            guard words.count >= 4, words[2] == "at", let mac = normal(words[3]), !["ff:ff:ff:ff:ff:ff", "00:00:00:00:00:00"].contains(mac) else { return nil }
            let ip = words[1].trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            guard let bytes = address(ip), bytes[0] < 224, bytes[3] != 255, seen.insert(mac).inserted else { return nil }
            return Neighbor(ip: ip, mac: mac, host: words[0] == "?" ? nil : words[0])
        }
    }

    /// macOS leaves out leading zeros: "8:0:20" is "08:00:20".
    static func normal(_ mac: String) -> String? {
        let parts = mac.lowercased().split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6, parts.allSatisfy({ (1...2).contains($0.count) && UInt8($0, radix: 16) != nil }) else { return nil }
        return parts.map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":")
    }

    /// A name for a hardware address that says nothing about it anywhere else.
    static func id(_ mac: String, salt: String) -> String {
        SHA256.hash(data: Data((salt + mac).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Every address next to this one, at most a /24: what is asked to say hello.
    static func around(_ ip: String) -> [String] {
        guard let bytes = address(ip) else { return [] }
        return (1...254).filter { $0 != Int(bytes[3]) }.map { "\(bytes[0]).\(bytes[1]).\(bytes[2]).\($0)" }
    }

    // MARK: Things

    static func kind(host: String?) -> PocketWifi.Device.Kind {
        let name = (host ?? "").lowercased()
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        if has("ipad", "tablet", "-tab-") { return .tablet }
        if has("watch") { return .watch }
        if has("iphone", "android", "galaxy", "redmi", "xiaomi", "poco", "oppo", "vivo", "realme", "infinix", "phone") { return .phone }
        if has("tv", "chromecast", "roku") { return .tv }
        if has("printer", "epson", "canon", "brother", "deskjet") { return .printer }
        if has("homepod", "speaker", "echo", "sonos") { return .speaker }
        if has("mac", "laptop", "desktop", "notebook", "-pc", "thinkpad", "ideapad", "vivobook", "rog") { return .laptop }
        return .unknown
    }

    /// "Rinas-iPhone.local" is "Rinas iPhone".
    static func name(host: String?, mac: String) -> String {
        if let host {
            let words = (host.split(separator: ".").first.map(String.init) ?? host).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
            if !words.isEmpty, words.contains(where: \.isLetter) { return String(words.prefix(40)) }
        }
        // Phones make up an address for each network: the second bit says so.
        let made = UInt8(mac.prefix(2), radix: 16).map { $0 & 0b10 != 0 } ?? false
        return made ? "A phone, probably" : "Something without a name"
    }

    /// The list after a look around. Names the person gave stay.
    static func merged(_ old: [PocketWifi.Device], found: [(id: String, name: String, kind: PocketWifi.Device.Kind, mine: Bool)], listedAt: Date?, now: Date) -> [PocketWifi.Device] {
        var list = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for thing in found {
            var device = list[thing.id] ?? PocketWifi.Device(id: thing.id, name: thing.name, kind: thing.kind, first: now, seen: now)
            device.seen = now
            if !device.named {
                // A name the router told once is better than none now.
                if thing.kind != .unknown || device.kind == .unknown { device.name = thing.name; device.kind = thing.kind }
                if thing.mine { device.mine = true }
            }
            list[thing.id] = device
        }
        return list.values
            .filter { $0.named || $0.mine || now.timeIntervalSince($0.seen) < forgetAfter }
            .map { device in
                var device = device
                device.fresh = !device.named && !device.mine && listedAt.map { device.first > $0.addingTimeInterval(3600) } ?? false && now.timeIntervalSince(device.first) < 3 * 86_400
                return device
            }
            .sorted { ($0.fresh ? 0 : 1, $0.mine ? 0 : 1, -$0.seen.timeIntervalSince1970.rounded(), $0.id) < ($1.fresh ? 0 : 1, $1.mine ? 0 : 1, -$1.seen.timeIntervalSince1970.rounded(), $1.id) }
            .prefix(maximumDevices).map { $0 }
    }

    // MARK: What the phone gets

    static func pruned(_ known: [Known], now: Date) -> [Known] {
        known.map { network in
            var network = network
            network.samples.removeAll { now.timeIntervalSince($0.at) > keepFor }
            return network
        }
        // A network nobody named that hasn't been used for a week is nothing to keep.
        .filter { $0.name != nil || !$0.samples.isEmpty }
        .sorted { ($0.samples.last?.at ?? $0.since) > ($1.samples.last?.at ?? $1.since) }
        .prefix(maximumNetworks).map { $0 }
    }

    static func shared(_ known: [Known], here: String?, hotspot: Bool, offline: Bool, calendar: Calendar = .current) -> PocketWifi {
        let networks = known.filter { $0.name != nil || $0.id == here }.map { network -> PocketWifi.Network in
            let last = network.samples.last, tested = network.samples.last { $0.mbps != nil }
            var hours: [PocketWifi.Hour] = []
            for (hour, all) in Dictionary(grouping: network.samples, by: { calendar.component(.hour, from: $0.at) }) {
                let speeds = all.compactMap(\.mbps), way = all.compactMap { sample in sample.provider.map { max(0, $0 - (sample.router ?? 0)) } }
                guard !speeds.isEmpty else { continue }
                hours.append(.init(hour: hour, mbps: (speeds.reduce(0, +) / Double(speeds.count) * 10).rounded() / 10, provider: way.isEmpty ? nil : way.reduce(0, +) / way.count))
            }
            return PocketWifi.Network(id: network.id, name: network.name, mine: network.mine, look: last.map { .init(at: $0.at, router: $0.router, provider: $0.provider, internet: $0.internet) },
                                      mbps: tested?.mbps, testedAt: tested?.at, hours: hours.sorted { $0.hour < $1.hour },
                                      days: Set(network.samples.filter { $0.mbps != nil }.map { calendar.startOfDay(for: $0.at) }).count,
                                      devices: network.mine ? network.devices : [], hidden: network.mine && network.hidden == true)
        }
        return PocketWifi(networks: networks, here: here, hotspot: hotspot, offline: offline)
    }

    /// A name typed on the phone, on one line.
    static func clean(_ name: String) -> String? {
        let line = name.components(separatedBy: .controlCharacters).joined(separator: " ").split(separator: " ").joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(40))
    }
}
