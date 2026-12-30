// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Network
import Observation
import os
import PocketKit

/// How fast this iPhone is online, against Cloudflare's public test: a few
/// seconds down, a few up, and never more than its share of the data.
@MainActor
@Observable
final class WifiSpeedTest {
    enum Phase: Equatable { case idle, down, up, done, failed }
    struct Result: Equatable { var down: Double; var up: Double; var answers: Int?; var mobile: Bool }

    private(set) var phase = Phase.idle
    /// Megabits a second right now, and the way down so far.
    private(set) var now = 0.0
    private(set) var points: [Double] = []
    private(set) var result: Result?
    @ObservationIgnored private var work: Task<Void, Never>?

    var isRunning: Bool { phase == .down || phase == .up }

    /// Bytes at most, both ways. Mobile data costs money.
    private struct Limits {
        let down: Int, up: Int
        static let wifi = Limits(down: 60_000_000, up: 20_000_000), mobile = Limits(down: 8_000_000, up: 2_000_000)
    }

    func start() {
        guard !isRunning else { return }
        phase = .down; now = 0; points = []; result = nil
        work = Task { await run() }
    }

    func stop() {
        work?.cancel(); work = nil
        if isRunning { phase = .idle; points = []; now = 0 }
    }

    private func run() async {
        #if DEBUG
        if PocketDemo.isOn { await rehearse(); return }
        #endif
        guard let path = await WifiAddress.path(), path.status == .satisfied else { if !Task.isCancelled { phase = .failed }; return }
        let mobile = !path.usesInterfaceType(.wifi) || path.isExpensive, limits = mobile ? Limits.mobile : .wifi
        let answers = await Self.answers()
        guard !Task.isCancelled else { return }
        guard answers != nil, let down = await flow(up: false, bytes: limits.down, seconds: 7) else { if !Task.isCancelled { phase = .failed }; return }
        guard !Task.isCancelled else { return }
        phase = .up; now = 0
        guard let up = await flow(up: true, bytes: limits.up, seconds: 5) else { if !Task.isCancelled { phase = .failed }; return }
        guard !Task.isCancelled else { return }
        result = Result(down: down, up: up, answers: answers, mobile: mobile)
        now = down
        phase = .done
        Haptics.success()
    }

    /// One way, four streams at once; nil when nothing came through.
    private func flow(up: Bool, bytes: Int, seconds: Double) async -> Double? {
        let traffic = WifiTraffic(up: up, bytes: bytes)
        traffic.start()
        defer { traffic.stop() }
        let clock = ContinuousClock(), start = clock.now
        var marks: [(at: Double, bytes: Int)] = [(0, 0)]
        while true {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return nil }
            let at = (clock.now - start) / .seconds(1), count = traffic.count
            marks.append((at, count))
            // The last half second, so the line moves without jumping.
            let from = marks.last { $0.at <= at - 0.5 } ?? marks[0]
            now = Double(count - from.bytes) * 8 / 1_000_000 / max(0.08, at - from.at)
            if !up { points.append(now) }
            if at >= seconds || traffic.isDone { break }
        }
        guard let last = marks.last, last.bytes > 0 else { return nil }
        // Getting up to speed isn't the speed.
        let first = marks.first { $0.at >= min(1.2, last.at * 0.3) } ?? marks[0]
        guard last.at > first.at, last.bytes > first.bytes else { return Double(last.bytes) * 8 / 1_000_000 / last.at }
        return Double(last.bytes - first.bytes) * 8 / 1_000_000 / (last.at - first.at)
    }

    /// The middle of five tiny questions, in milliseconds; the first only opens the line.
    private static func answers() async -> Int? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: "https://speed.cloudflare.com/__down?bytes=0") else { return nil }
        let clock = ContinuousClock()
        var times: [Double] = []
        for turn in 0..<6 {
            let start = clock.now
            guard let (_, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { if turn == 0 { return nil }; continue }
            if turn > 0 { times.append((clock.now - start) / .milliseconds(1)) }
        }
        return times.isEmpty ? nil : max(1, Int(times.sorted()[times.count / 2].rounded()))
    }

    #if DEBUG
    private func rehearse() async {
        for step in 0..<60 {
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            let i = Double(step)
            now = max(0, 42.6 * (1 - exp(-i / 9)) + sin(i * 1.9) * 2.4 * exp(-i / 60))
            points.append(now)
        }
        phase = .up
        for step in 1...12 { try? await Task.sleep(for: .milliseconds(50)); now = 11.8 * Double(step) / 12 }
        guard !Task.isCancelled else { return }
        result = Result(down: 42.6, up: 11.8, answers: 18, mobile: false); now = 42.6; phase = .done
    }
    #endif
}

/// The bytes themselves. They're counted and thrown away; what goes up is zeros.
private final class WifiTraffic: NSObject, URLSessionDataDelegate, Sendable {
    private struct State { var count = 0, left: Int, running = 0, stopped = false }
    private let state: OSAllocatedUnfairLock<State>
    private let up: Bool, piece: Int
    private let session = OSAllocatedUnfairLock<URLSession?>(initialState: nil)

    init(up: Bool, bytes: Int) {
        self.up = up
        // Two rounds of four streams.
        piece = bytes / 8
        state = OSAllocatedUnfairLock(initialState: State(left: bytes))
    }

    var count: Int { state.withLock { $0.count } }
    var isDone: Bool { state.withLock { $0.running == 0 } }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session.withLock { $0 = URLSession(configuration: configuration, delegate: self, delegateQueue: nil) }
        for _ in 0..<4 { next() }
    }

    func stop() {
        state.withLock { $0.stopped = true }
        session.withLock { $0?.invalidateAndCancel(); $0 = nil }
    }

    private func next() {
        let size = state.withLock { state -> Int in
            guard !state.stopped, state.left > 0 else { return 0 }
            let size = min(piece, state.left)
            state.left -= size; state.running += 1
            return size
        }
        guard size > 0, let session = session.withLock({ $0 }), let url = URL(string: "https://speed.cloudflare.com/" + (up ? "__up" : "__down?bytes=\(size)")) else { return }
        var request = URLRequest(url: url)
        if up {
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            session.uploadTask(with: request, from: Data(count: size)).resume()
        } else { session.dataTask(with: request).resume() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !up, (dataTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        state.withLock { $0.count += data.count }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        state.withLock { $0.count += Int(bytesSent) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if error == nil, (task.response as? HTTPURLResponse)?.statusCode == 200 { next() }
        state.withLock { $0.running -= 1 }
    }
}
