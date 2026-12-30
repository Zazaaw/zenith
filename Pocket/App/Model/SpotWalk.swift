// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import ARKit
import Foundation
import Network
import Observation
import os
import PocketKit

/// Best spot: the way walked, seen from above, and how well the router
/// answers at each step. iOS keeps the signal's strength from apps like this
/// one, so the router is asked twelve times a second instead.
@MainActor
@Observable
final class SpotWalk {
    enum Trouble: Equatable { case wifi, quiet, camera }
    /// In metres from where the walk began; up is the way it faced then.
    struct Step: Equatable { var x: Double, y: Double, score: Int }

    private(set) var score: Int?
    private(set) var here = CGPoint.zero
    private(set) var trail: [Step] = []
    private(set) var best: Step?
    private(set) var trouble: Trouble?
    /// The camera follows the way walked.
    private(set) var follows = false

    @ObservationIgnored private var ear: RouterEar?
    @ObservationIgnored private var feet: Feet?
    @ObservationIgnored private var work: Task<Void, Never>?

    var isStopped: Bool { work == nil }

    func start() {
        stop()
        score = nil; here = .zero; trail = []; best = nil; trouble = nil; follows = false
        #if DEBUG
        if PocketDemo.isOn { rehearse(); work = Task {}; return }
        #endif
        work = Task {
            let router = await WifiAddress.router()
            guard !Task.isCancelled else { return }
            guard let router else { trouble = .wifi; return }
            let ear = RouterEar(router)
            guard ear.start() else { trouble = .quiet; return }
            self.ear = ear
            let sees = ARWorldTrackingConfiguration.isSupported ? await AVCaptureDevice.requestAccess(for: .video) : false
            guard !Task.isCancelled else { return }
            if sees { let feet = Feet(); feet.start(); self.feet = feet } else { trouble = .camera }
            var silent = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                let answers = ear.answers
                guard answers.count >= 6 else { continue }
                silent = answers.contains { $0 != nil } ? 0 : silent + 1
                // Never a word: Local Network is off, or this router doesn't answer.
                if silent > 15, score == nil || score == 0, best == nil { trouble = .quiet; continue }
                if trouble == .quiet { trouble = nil }
                if silent > 0, best == nil { continue }
                if let feet {
                    let place = feet.place
                    if place != nil { follows = true }
                    settle(PocketWifiPresentation.score(answers), at: place ?? here)
                } else { settle(PocketWifiPresentation.score(answers), at: here) }
            }
        }
    }

    func stop() {
        work?.cancel(); work = nil
        ear?.stop(); ear = nil
        feet?.stop(); feet = nil
    }

    private func settle(_ value: Int, at place: CGPoint) {
        // Half of what it was: a number that jumps can't be read while walking.
        let next = score.map { ($0 + value + 1) / 2 } ?? value
        score = next; here = place
        let step = Step(x: place.x, y: place.y, score: next)
        if trail.last.map({ hypot($0.x - step.x, $0.y - step.y) > 0.3 }) ?? true { trail.append(step); if trail.count > 600 { trail.removeFirst() } }
        if best.map({ next > $0.score + 2 }) ?? true { best = step; if trail.count > 1 { Haptics.select() } }
    }

    #if DEBUG
    /// A made-up walk around a room.
    private func rehearse() {
        follows = true
        let stops: [CGPoint] = [.init(x: 0, y: 0), .init(x: -1.4, y: -0.6), .init(x: -1.6, y: -2.6), .init(x: 0.2, y: -3.2), .init(x: 1.9, y: -2.8), .init(x: 2.2, y: -1.0), .init(x: 1.3, y: 0.7)]
        for (from, to) in zip(stops, stops.dropFirst()) {
            for step in 0..<6 {
                let t = Double(step) / 6, spot = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                settle(max(14, Int(96 - hypot(spot.x - 1.9, spot.y + 2.6) * 17)), at: spot)
            }
        }
    }
    #endif
}

/// Where the iPhone is in the room. Nothing it sees is kept or shown.
private final class Feet: NSObject, ARSessionDelegate, Sendable {
    private let last = OSAllocatedUnfairLock<CGPoint?>(initialState: nil)
    nonisolated(unsafe) private let session = ARSession()
    private let queue = DispatchQueue(label: "pocket.wifi.feet")

    /// Nil until it has found its feet.
    var place: CGPoint? { last.withLock { $0 } }

    func start() {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        session.delegateQueue = queue
        session.delegate = self
        session.run(configuration)
    }

    func stop() { session.pause() }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard case .normal = frame.camera.trackingState else { return }
        let spot = frame.camera.transform.columns.3
        last.withLock { $0 = CGPoint(x: Double(spot.x), y: Double(spot.z)) }
    }
}

/// Asks the router "are you there?" twelve times a second and times each answer.
private final class RouterEar: Sendable {
    private struct State { var socket: Int32 = -1, next: UInt16 = 0, sent: [UInt16: DispatchTime] = [:], heard: [(UInt16, Double?)] = [] }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let sources = OSAllocatedUnfairLock<[any DispatchSourceProtocol]>(uncheckedState: [])
    private let queue = DispatchQueue(label: "pocket.wifi.ear", qos: .userInitiated)
    private let router: IPv4Address
    private let mark = UInt16.random(in: 1...UInt16.max)
    private static let patience = 0.4, kept = 14

    init(_ router: IPv4Address) { self.router = router }

    /// The last second's answers in milliseconds, oldest first; nil: none came.
    var answers: [Double?] { state.withLock { $0.heard.sorted { Int16(bitPattern: $0.0 &- $1.0) < 0 }.map(\.1) } }

    func start() -> Bool {
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard socket >= 0 else { return false }
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        state.withLock { $0.socket = socket }
        let reader = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
        reader.setEventHandler { [weak self] in self?.read(socket) }
        reader.setCancelHandler { close(socket) }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(83), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.ask(socket) }
        sources.withLockUnchecked { $0 = [reader, timer] }
        reader.resume(); timer.resume()
        return true
    }

    func stop() { sources.withLockUnchecked { $0.forEach { $0.cancel() }; $0 = [] } }

    private func ask(_ socket: Int32) {
        let now = DispatchTime.now()
        let number = state.withLock { state -> UInt16 in
            for (number, at) in state.sent where Self.gap(at, now) > Self.patience { state.sent[number] = nil; Self.keep(&state, number, nil) }
            let number = state.next
            state.next &+= 1
            state.sent[number] = now
            return number
        }
        var packet: [UInt8] = [8, 0, 0, 0, UInt8(mark >> 8), UInt8(mark & 255), UInt8(number >> 8), UInt8(number & 255)] + [UInt8](repeating: 0x5A, count: 24)
        let sum = Self.sum(packet)
        packet[2] = UInt8(sum >> 8); packet[3] = UInt8(sum & 255)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        router.rawValue.withUnsafeBytes { address.sin_addr.s_addr = $0.loadUnaligned(as: UInt32.self) }
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(socket, packet, packet.count, 0, $0, size) } }
    }

    private func read(_ socket: Int32) {
        var buffer = [UInt8](repeating: 0, count: 256)
        while true {
            let size = recv(socket, &buffer, buffer.count, 0)
            guard size > 0 else { return }
            let now = DispatchTime.now()
            // The answer comes with its envelope (the IP header) still on.
            let start = buffer[0] >> 4 == 4 ? Int(buffer[0] & 15) * 4 : 0
            guard size >= start + 8, buffer[start] == 0, UInt16(buffer[start + 4]) << 8 | UInt16(buffer[start + 5]) == mark else { continue }
            let number = UInt16(buffer[start + 6]) << 8 | UInt16(buffer[start + 7])
            state.withLock { state in
                guard let at = state.sent.removeValue(forKey: number) else { return }
                Self.keep(&state, number, Self.gap(at, now) * 1000)
            }
        }
    }

    private static func keep(_ state: inout State, _ number: UInt16, _ answer: Double?) {
        state.heard.append((number, answer))
        if state.heard.count > kept { state.heard.removeFirst() }
    }

    private static func gap(_ from: DispatchTime, _ to: DispatchTime) -> Double { Double(to.uptimeNanoseconds &- from.uptimeNanoseconds) / 1_000_000_000 }

    private static func sum(_ bytes: [UInt8]) -> UInt16 {
        var total: UInt32 = 0
        for index in stride(from: 0, to: bytes.count, by: 2) { total += UInt32(bytes[index]) << 8 | UInt32(index + 1 < bytes.count ? bytes[index + 1] : 0) }
        while total >> 16 != 0 { total = total & 0xFFFF + total >> 16 }
        return ~UInt16(total)
    }
}
