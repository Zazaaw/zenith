// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Darwin
import Foundation
import Network
import SystemConfiguration

/// Zenith fork: Wi-Fi for Zenith Pocket. Every 15 minutes it times the way
/// out with macOS's own ping and traceroute. On a network the person marked
/// as theirs it also downloads at most 10 MB once an hour, and asks what's
/// next to it to say hello. On any other network, and on a phone's hotspot,
/// it does neither. Used on the main thread.
final class PocketWifiPart: PocketPart {
    typealias Rules = PocketWifiSupport

    private struct Memory: Codable {
        var salt = UUID().uuidString
        var known: [Rules.Known] = []
        /// The phone's hash on each network, told by the phone itself.
        var phones: [String: String] = [:]
    }

    private var context: PocketPartContext?
    private var memory = Memory()
    private var enabled = false
    private var here: String?
    private var expensive = false
    private var online = true
    private var looking = false
    private var again = false
    private var lookedAt: Date?
    private var generation = 0
    private var phoneAddress: String?
    private var timer: Timer?
    private var monitor: NWPathMonitor?
    private var observer: NSObjectProtocol?
    private var sentHash: String?
    private var sending: String?
    private let io = DispatchQueue(label: "id.satuvisual.zenith.pocket.wifi", qos: .utility)

    private static var storeURL: URL? { PrivateFileStore.containerURL?.appendingPathComponent("PocketWifi.json") }

    func start(_ context: PocketPartContext) {
        self.context = context
        enabled = Rules.isEnabled()
        if let url = Self.storeURL, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Memory.self, from: data) { memory = saved }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.preferencesChanged()
        }
        if enabled { begin() }
    }

    func stop() {
        generation += 1
        pause()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        context = nil
        looking = false; again = false; sentHash = nil; sending = nil
    }

    private func begin() {
        let monitor = NWPathMonitor(), part = PocketWeak(self)
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied, expensive = path.isExpensive || path.isConstrained
            DispatchQueue.main.async { part.value?.moved(online: online, expensive: expensive) }
        }
        monitor.start(queue: io)
        self.monitor = monitor
        publish()
        schedule(after: Rules.firstDelay)
    }

    private func pause() {
        timer?.invalidate(); timer = nil
        monitor?.cancel(); monitor = nil
    }

    func fill(_ state: inout PocketMacState) { state.wifiHash = enabled ? sentHash : nil }

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        switch command {
        case .wifiLook(let phone):
            guard enabled else { context?.reply(id, false, "Wi-Fi checks are off in Zenith's settings."); return true }
            if let phone, Rules.address(phone) != nil { phoneAddress = phone }
            if lookedAt.map({ Date().timeIntervalSince($0) > Rules.lookAgainAfter }) ?? true { look() }
            context?.reply(id, true, nil)
        case .nameNetwork(let network, let name, let mine):
            guard let index = memory.known.firstIndex(where: { $0.id == network }), let name = Rules.clean(name) else { context?.reply(id, false, "Zenith doesn't know that network."); return true }
            memory.known[index].name = name
            memory.known[index].mine = mine
            // Not theirs after all: what was seen there goes too.
            if !mine { memory.known[index].devices = []; memory.known[index].listedAt = nil }
            save(); publish()
            context?.reply(id, true, nil)
            if mine, network == here { look() }
        case .nameDevice(let network, let device, let name, let mine):
            guard let index = memory.known.firstIndex(where: { $0.id == network }), let name = Rules.clean(name),
                  let thing = memory.known[index].devices.firstIndex(where: { $0.id == device }) else { context?.reply(id, false, "It isn't in the list anymore."); return true }
            memory.known[index].devices[thing].name = name
            memory.known[index].devices[thing].mine = mine
            memory.known[index].devices[thing].named = true
            memory.known[index].devices[thing].fresh = false
            save(); publish()
            context?.reply(id, true, nil)
        default: return false
        }
        return true
    }

    private func preferencesChanged() {
        let next = Rules.isEnabled()
        guard next != enabled else { return }
        enabled = next
        if next { begin() } else { pause() }
        context?.changed()
    }

    /// Another network, or none: the page should say so soon.
    private func moved(online: Bool, expensive: Bool) {
        guard enabled, online != self.online || expensive != self.expensive || online else { return }
        self.online = online; self.expensive = expensive
        if online { schedule(after: 5) } else { here = nil; publish() }
    }

    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.look() }
        timer.tolerance = max(1, delay * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Looking

    private struct Seen {
        var network: String?
        var sample: Rules.Sample?
        var things: [(id: String, name: String, kind: PocketWifi.Device.Kind, mine: Bool)]?
        var phone: String?
        var hidden = false
    }

    private func look() {
        guard context != nil, enabled else { return }
        guard !looking else { again = true; return }
        looking = true
        let generation = self.generation, salt = memory.salt, known = memory.known, expensive = self.expensive, phone = phoneAddress, phones = memory.phones, queue = io, part = PocketWeak(self)
        Task {
            var seen = await withCheckedContinuation { done in queue.async { done.resume(returning: Self.seen(salt: salt, known: known, expensive: expensive, phone: phone, phones: phones)) } }
            if let id = seen.network, !expensive, seen.sample?.internet != nil, let network = known.first(where: { $0.id == id }), network.mine,
               network.samples.last(where: { $0.mbps != nil }).map({ Date().timeIntervalSince($0.at) > Rules.speedInterval }) ?? true {
                seen.sample?.mbps = await PocketWifiSpeed.measure(bytes: Rules.speedBytes, seconds: Rules.speedSeconds)
            }
            let result = seen
            DispatchQueue.main.async {
                guard let self = part.value, self.generation == generation else { return }
                self.looking = false
                self.lookedAt = Date()
                self.settle(result)
                self.schedule(after: self.again ? 1 : Rules.interval)
                self.again = false
            }
        }
    }

    private func settle(_ seen: Seen) {
        let now = Date()
        here = expensive ? nil : seen.network
        if let id = here, let sample = seen.sample {
            if !memory.known.contains(where: { $0.id == id }) { memory.known.append(.init(id: id, since: now)) }
            if let index = memory.known.firstIndex(where: { $0.id == id }) {
                memory.known[index].samples.append(sample)
                if let phone = seen.phone { memory.phones[id] = phone }
                if let things = seen.things, memory.known[index].mine {
                    memory.known[index].devices = Rules.merged(memory.known[index].devices, found: things, listedAt: memory.known[index].listedAt, now: now)
                    memory.known[index].hidden = seen.hidden
                    if memory.known[index].listedAt == nil, !seen.hidden { memory.known[index].listedAt = now }
                }
            }
        }
        memory.known = Rules.pruned(memory.known, now: now)
        save(); publish()
    }

    private func save() {
        guard let url = Self.storeURL, let data = try? JSONEncoder().encode(memory) else { return }
        _ = PrivateFileStore.write(data, to: url)
    }

    /// Into the box when it differs from what's there; the state names it after.
    private func publish() {
        guard let context, enabled else { return }
        let box = PocketWifiBox(Rules.shared(memory.known, here: here, hotspot: online && expensive, offline: !online))
        guard box.hash != sentHash, box.hash != sending else { return }
        sending = box.hash
        let link = context.link, id = context.pairing.wifiBoxID, part = PocketWeak(self)
        Task {
            let ok = (try? await link.putBox(id, box)) != nil
            DispatchQueue.main.async {
                guard let self = part.value, self.sending == box.hash else { return }
                self.sending = nil
                guard ok else { return }
                self.sentHash = box.hash
                self.context?.changed()
            }
        }
    }

    // MARK: On its own queue

    private static func tool(_ path: String, _ arguments: [String], timeout: TimeInterval) -> String {
        PocketKickoffPart.run(path, arguments, in: nil, timeout: timeout).map { String(decoding: $0.output, as: UTF8.self) } ?? ""
    }

    private static func seen(salt: String, known: [Rules.Known], expensive: Bool, phone: String?, phones: [String: String]) -> Seen {
        guard !expensive, let way = way() else { return Seen() }
        let id = Rules.id(way.mac, salt: salt)
        let router = Rules.ping(from: tool("/sbin/ping", ["-n", "-c", "5", "-i", "0.2", "-t", "4", way.gateway], timeout: 6))
        let stops = Rules.stops(from: tool("/usr/sbin/traceroute", ["-n", "-q", "3", "-m", "4", "-w", "1", Rules.probe], timeout: 14))
        let internet = Rules.ping(from: tool("/sbin/ping", ["-n", "-c", "5", "-i", "0.3", "-t", "5", Rules.probe], timeout: 7))
        var seen = Seen(network: id)
        seen.sample = Rules.Sample(at: Date(), router: router ?? stops.first ?? nil, provider: stops.dropFirst().compactMap { $0 }.first, internet: internet)
        guard known.first(where: { $0.id == id })?.mine == true else { return seen }
        let own = ownAddress(way.interface)
        if let own { greet(Rules.around(own)); Thread.sleep(forTimeInterval: 2.5) }
        let all = Rules.neighbors(from: tool("/usr/sbin/arp", ["-a", "-i", way.interface], timeout: 25)), neighbors = all.filter { $0.ip != way.gateway && $0.ip != own }
        // Not even the router: macOS keeps the list from Zenith.
        seen.hidden = all.isEmpty
        seen.phone = phone.flatMap { address in neighbors.first { $0.ip == address } }.map { Rules.id($0.mac, salt: salt) }
        let phoneID = seen.phone ?? phones[id]
        var things = neighbors.map { neighbor -> (id: String, name: String, kind: PocketWifi.Device.Kind, mine: Bool) in
            let id = Rules.id(neighbor.mac, salt: salt)
            if id == phoneID { return (id, "iPhone", .phone, true) }
            return (id, Rules.name(host: neighbor.host, mac: neighbor.mac), Rules.kind(host: neighbor.host), false)
        }
        things.append((Rules.id("this mac", salt: salt), "This Mac", .laptop, true))
        seen.things = things
        return seen
    }

    private static func way() -> Rules.Way? {
        guard let store = SCDynamicStoreCreate(nil, "Zenith" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let service = global["PrimaryService"] as? String else { return nil }
        return Rules.way(global: global, service: SCDynamicStoreCopyValue(store, "State:/Network/Service/\(service)/IPv4" as CFString) as? [String: Any])
    }

    private static func ownAddress(_ interface: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next {
            defer { next = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), String(cString: entry.pointee.ifa_name) == interface else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return nil
    }

    /// One empty packet to each: it makes macOS ask who has that address, and
    /// whoever is there answers that, whatever it does with the packet.
    private static func greet(_ addresses: [String]) {
        let handle = socket(AF_INET, SOCK_DGRAM, 0)
        guard handle >= 0 else { return }
        defer { close(handle) }
        for (index, text) in addresses.enumerated() {
            var target = sockaddr_in()
            target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            target.sin_family = sa_family_t(AF_INET)
            target.sin_port = in_port_t(9).bigEndian
            guard inet_pton(AF_INET, text, &target.sin_addr) == 1 else { continue }
            withUnsafePointer(to: &target) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = sendto(handle, nil, 0, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            // A few at a time, so none is dropped on the way out.
            if index % 32 == 31 { usleep(60_000) }
        }
    }
}

/// One small download from Cloudflare's speed test, stopped by size or time.
/// What it says is the pace after the first moment, when a line is still
/// getting up to speed.
final class PocketWifiSpeed: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var done: CheckedContinuation<Double?, Never>?
    private var bytes = 0
    private var began: Date?
    private var warm: (at: Date, bytes: Int)?

    static func measure(bytes: Int, seconds: TimeInterval) async -> Double? {
        guard let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytes)") else { return nil }
        let meter = PocketWifiSpeed(), queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: .ephemeral, delegate: meter, delegateQueue: queue)
        return await withCheckedContinuation { done in
            queue.addOperation {
                meter.done = done
                let task = session.dataTask(with: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
                task.resume()
                session.finishTasksAndInvalidate()
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds + 2) { queue.addOperation { task.cancel(); meter.finish() } }
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler((response as? HTTPURLResponse)?.statusCode == 200 ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let now = Date()
        if began == nil { began = now }
        bytes += data.count
        if warm == nil, bytes > 1_500_000 || now.timeIntervalSince(began ?? now) > 0.8 { warm = (now, bytes) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { finish() }

    private func finish() {
        guard let done else { return }
        self.done = nil
        let now = Date()
        // Too quick to have a warm part worth timing: all of it, then.
        let from: (at: Date, bytes: Int)? = warm.flatMap { now.timeIntervalSince($0.at) > 0.15 && bytes - $0.bytes > 500_000 ? $0 : nil } ?? began.map { ($0, 0) }
        guard let from, bytes > 100_000, now.timeIntervalSince(from.at) > 0.02 else { done.resume(returning: nil); return }
        done.resume(returning: (Double(bytes - from.bytes) * 8 / now.timeIntervalSince(from.at) / 100_000).rounded() / 10)
    }
}
