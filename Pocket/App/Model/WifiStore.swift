// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Network
import Observation
import PocketKit

/// Wi-Fi as the Mac last told it, kept on disk so the page shows at once.
@MainActor
@Observable
final class WifiStore {
    static let shared = WifiStore()

    private(set) var wifi: PocketWifi?
    private(set) var hash: String?
    /// The network the page shows; nil: where the Mac is.
    var picked: String?
    /// What the person pays for, in Mbps, for the message to the provider. Stays on this iPhone.
    var plan: Int? { didSet { UserDefaults.standard.set(plan, forKey: Self.planKey) } }
    @ObservationIgnored private var askedAt = Date.distantPast

    private static let planKey = "pocket.wifi.plan"
    private static var url: URL { URL.applicationSupportDirectory.appending(path: "wifi.json") }

    private init() {
        guard !PocketDemo.isOn else { return }
        plan = UserDefaults.standard.object(forKey: Self.planKey) as? Int
        if let data = try? Data(contentsOf: Self.url), let box = try? JSONDecoder().decode(PocketWifiBox.self, from: data) { wifi = box.wifi; hash = box.hash }
    }

    var network: PocketWifi.Network? {
        guard let wifi else { return nil }
        return wifi.networks.first { $0.id == (picked ?? wifi.here) }
    }

    /// Where the Mac is comes first, then those with a name.
    var choices: [PocketWifi.Network] {
        guard let wifi else { return [] }
        return wifi.networks.filter { $0.id == wifi.here } + wifi.networks.filter { $0.id != wifi.here && $0.name != nil }.prefix(3)
    }

    func take(_ box: PocketWifiBox) {
        wifi = box.wifi; hash = box.hash
        if let picked, !box.wifi.networks.contains(where: { $0.id == picked }) { self.picked = nil }
        guard !PocketDemo.isOn, let data = try? JSONEncoder().encode(box) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func forget() {
        wifi = nil; hash = nil; picked = nil; plan = nil
        try? FileManager.default.removeItem(at: Self.url)
    }

    // MARK: Shown at once, until the Mac says it too

    func name(network id: String, _ name: String, mine: Bool) {
        guard let index = wifi?.networks.firstIndex(where: { $0.id == id }) else { return }
        wifi?.networks[index].name = name
        wifi?.networks[index].mine = mine
        if !mine { wifi?.networks[index].devices = [] }
    }

    func name(device id: String, in network: String, _ name: String, mine: Bool) {
        guard let index = wifi?.networks.firstIndex(where: { $0.id == network }), let thing = wifi?.networks[index].devices.firstIndex(where: { $0.id == id }) else { return }
        wifi?.networks[index].devices[thing].name = name
        wifi?.networks[index].devices[thing].mine = mine
        wifi?.networks[index].devices[thing].named = true
        wifi?.networks[index].devices[thing].fresh = false
    }

    /// The Mac said no: its own version comes back with the next state.
    func refused() { hash = nil }

    /// Asks the Mac to look, at most once a minute.
    func look(_ model: PocketModel) {
        guard !PocketDemo.isOn, model.canControl(), Date().timeIntervalSince(askedAt) > 60 else { return }
        askedAt = Date()
        model.send(.wifiLook(phone: WifiAddress.own))
    }
}

/// This iPhone on the network it's on. Nothing here leaves for the internet.
enum WifiAddress {
    /// Its own address on Wi-Fi, so the Mac can tell which of the things is this iPhone.
    static var own: String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next {
            defer { next = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), String(cString: entry.pointee.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return nil
    }

    /// How this iPhone is online right now.
    static func path() async -> NWPath? {
        for await path in NWPathMonitor() { return path }
        return nil
    }

    /// The router's address, when it's on Wi-Fi.
    static func router() async -> IPv4Address? {
        guard let path = await path(), path.status == .satisfied, path.usesInterfaceType(.wifi) else { return nil }
        for case .hostPort(.ipv4(let address), _) in path.gateways { return address }
        return nil
    }
}
