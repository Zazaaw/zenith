// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
#if !os(watchOS)
import Network
#endif

// Pocket Remote away from the Mac's network: the local link's own handshake
// and sealed frames (PocketLocalSeal.swift), carried by the person's internet
// relay (`Pocket/Relay`, a Cloudflare Worker) instead of a socket between the
// two. The relay pairs the two ends of a room and passes their messages on;
// it can't open any of them. `PocketFarLink` keeps one end dialed in,
// `PocketFarPacer` keeps the picture recent on a slow connection.

// MARK: The relay

/// The relay's address and the access code its owner gave it. The Mac holds
/// it and hands it to the phone inside its sealed state.
public struct PocketFarConfig: Codable, Hashable, Sendable {
    /// "https://zenith-pocket-relay.example.workers.dev", no path.
    public var url: URL
    public var code: String

    public init(url: URL, code: String) {
        self.url = url; self.code = code
    }

    /// The relay as a person types it: the scheme may be missing, a path or
    /// a slash at the end is dropped. nil unless it's a secure address with a code.
    public init?(address: String, code: String) {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "wss", let host = parts.host, host.contains("."),
              parts.user == nil, parts.password == nil else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host.lowercased()
        clean.port = parts.port
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = clean.url, Self.accepts(code) else { return nil }
        self.init(url: url, code: code)
    }

    /// Goes into a header as it is: visible ASCII, long enough not to be guessed.
    static func accepts(_ code: String) -> Bool {
        (16...256).contains(code.utf8.count) && code.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }

    /// Where one end of `room` dials.
    func endpoint(room: String, as role: PocketSender) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss" // http only in the tests
        parts.path = "/v1/\(room)/\(role == .mac ? "mac" : "phone")"
        return parts.url
    }
}

public extension PocketPairing {
    /// The pairing's room on the relay: a hash, so the relay can't tell whose it is.
    var farRoom: String { derive("far/room") }
}

#if !os(watchOS)
// MARK: One end

/// One end of the room, dialed again for as long as it's wanted: the phone
/// while Remote is open, the Mac for a while after the phone asks for it.
public final class PocketFarLink: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case idle
        /// Reaching the relay.
        case dialing
        /// On the relay; the other end isn't there yet.
        case waiting
        case ready
    }

    private let config: PocketFarConfig
    private let pairing: PocketPairing
    private let me: PocketSender
    private let queue: DispatchQueue
    /// How long to wait for the other end before giving up; nil never does.
    private let patience: TimeInterval?
    private var connection: PocketLocalConnection?
    private var wanted = false
    private var deadline = Date.distantFuture
    private var failures = 0
    private var redial: DispatchWorkItem?
    private var watchdog: DispatchSourceTimer?

    public private(set) var state = State.idle
    public var onState: (@Sendable (State) -> Void)?
    /// The other end answered the handshake. On the queue, before any frame after it.
    public var onConnection: (@Sendable (PocketLocalConnection) -> Void)?

    /// A ready link that heard nothing this long is dead: the phone pings
    /// every few seconds and the Mac answers.
    static let silence: TimeInterval = 20
    /// Reaching the relay, or the handshake once both are there.
    static let dialTimeout: TimeInterval = 12

    public init(config: PocketFarConfig, pairing: PocketPairing, me: PocketSender, queue: DispatchQueue,
                patience: TimeInterval? = nil) {
        self.config = config; self.pairing = pairing; self.me = me; self.queue = queue; self.patience = patience
    }

    /// Dials, or waits longer when already dialed.
    public func open() {
        queue.async { [self] in
            deadline = patience.map { Date().addingTimeInterval($0) } ?? .distantFuture
            guard !wanted else { return }
            wanted = true
            failures = 0
            startWatchdog()
            dial()
        }
    }

    public func close() {
        queue.async { [self] in end() }
    }

    private func end() {
        guard wanted else { return }
        wanted = false
        redial?.cancel(); redial = nil
        watchdog?.cancel(); watchdog = nil
        let old = connection
        connection = nil
        old?.close("stopped")
        move(to: .idle)
    }

    private func move(to next: State) {
        guard next != state else { return }
        state = next
        onState?(next)
    }

    private func dial() {
        guard wanted, connection == nil else { return }
        guard let url = config.endpoint(room: pairing.farRoom, as: me) else { return end() }
        move(to: .dialing)
        let raw = NWConnection(to: .url(url), using: PocketLocalConnection.farParameters(code: config.code, secure: url.scheme == "wss"))
        let connection = PocketLocalConnection(connection: raw, pairing: pairing, me: me, queue: queue, far: true)
        self.connection = connection
        connection.onState = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .handshaking:
                self.move(to: .waiting)
            case .ready:
                self.failures = 0
                self.move(to: .ready)
                self.onConnection?(connection)
            case .closed:
                self.connection = nil
                if self.state == .ready, let patience = self.patience {
                    self.deadline = Date().addingTimeInterval(patience)
                }
                self.again()
            }
        }
        connection.start()
    }

    /// Soon at first (the other end just left, or changed networks), then
    /// further apart while the relay can't be reached.
    private func again() {
        guard wanted else { return }
        let delay = Self.delay(after: failures)
        failures += 1
        move(to: .dialing)
        let work = DispatchWorkItem { [weak self] in self?.dial() }
        redial = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    static func delay(after failures: Int) -> TimeInterval {
        min(8, 0.3 * pow(2, Double(max(0, failures))))
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.check(now: Date()) }
        timer.resume()
        watchdog = timer
    }

    private func check(now: Date) {
        if state != .ready, now >= deadline { return end() }
        guard let connection else { return }
        let quiet = now.timeIntervalSince(connection.heardAt)
        switch state {
        case .ready where quiet > Self.silence:
            connection.close("silent")
        case .dialing where quiet > Self.dialTimeout,
             .waiting where connection.isMet && quiet > Self.dialTimeout:
            connection.close("timed out")
        default:
            break
        }
    }
}
#endif

// MARK: Pacing

/// How much picture the connection takes. The phone says which frames have
/// arrived (`PocketLocalRequest.seen`); frames that take longer than usual
/// mean they are queueing somewhere between, so the Mac holds the next one
/// and lowers the bit rate, and raises it again while they arrive on time.
/// Held frames are never sent late: the next one sent is the newest.
public struct PocketFarPacer: Sendable {
    public static let floor = 120_000
    /// At most some 400 MB an hour.
    public static let ceiling = 900_000
    static let start = 500_000
    /// Frames on the way at once, whatever their age.
    static let most = 12
    /// Later than the quickest frame by this much (seconds) is queueing.
    static let late = 0.3
    static let early = 0.12

    public private(set) var bitRate = PocketFarPacer.start
    private var flying: [(time: UInt64, sentAt: TimeInterval)] = []
    /// The quickest a frame arrived lately.
    private var quickest: TimeInterval?
    private var changedAt: TimeInterval = -.infinity

    public init() {}

    /// What `other` learned of the connection, waiting for no frame.
    public init(resuming other: PocketFarPacer) {
        self = other
        flying.removeAll()
    }

    /// Whether the next frame may go at `now` (seconds, any steady clock).
    public func maySend(at now: TimeInterval) -> Bool {
        guard let oldest = flying.first else { return true }
        return flying.count < Self.most && now - oldest.sentAt < (quickest ?? 0.5) + Self.late
    }

    public mutating func sent(_ time: UInt64, at now: TimeInterval) {
        flying.append((time, now))
    }

    /// A frame that never left (the encoder dropped it).
    public mutating func forget(_ time: UInt64) {
        flying.removeAll { $0.time == time }
    }

    /// The phone has everything up to `time`. True when the bit rate changed.
    public mutating func seen(_ time: UInt64, at now: TimeInterval) -> Bool {
        guard let last = flying.last(where: { $0.time <= time }) else { return false }
        flying.removeAll { $0.time <= time }
        let took = max(0, now - last.sentAt)
        // The floor creeps up, so a slower route becomes the usual one.
        let quickest = min(took, (self.quickest ?? took) * 1.01)
        self.quickest = quickest
        let before = bitRate
        if took > quickest + Self.late, now - changedAt > 0.6 {
            bitRate = max(Self.floor, bitRate * 7 / 10)
        } else if took < quickest + Self.early, now - changedAt > 2 {
            bitRate = min(Self.ceiling, bitRate * 6 / 5)
        }
        guard bitRate != before else { return false }
        changedAt = now
        return true
    }
}
