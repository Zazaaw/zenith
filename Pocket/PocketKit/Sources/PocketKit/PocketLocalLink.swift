// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if !os(watchOS)
import Foundation
import Network

// The local link on a socket: the Mac listens and advertises itself over
// Bonjour (`PocketLocalServer`), the phone browses for its own Mac and
// connects (`PocketLocalClient`). Peer-to-peer Wi-Fi is allowed, so the two
// can meet the way AirDrop does even off a shared network. Both ends run
// `PocketLocalConnection`, which does the handshake and seals every frame
// (PocketLocalSeal.swift). Everything runs on the queue the owner passes in,
// and every callback arrives there.

/// One sealed connection, either end: a socket straight to the other, or
/// (`far`) a WebSocket to the internet relay both ends dial (PocketFar.swift).
public final class PocketLocalConnection: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case handshaking
        case ready
        case closed(String?)
    }

    public let queue: DispatchQueue
    private let connection: NWConnection
    private let pairing: PocketPairing
    private let me: PocketSender
    private var reader = PocketLocalFrameReader()
    private var session: PocketLocalSession?
    private var myNonce = PocketLocalHandshake.makeNonce()
    private var closed = false
    /// Through the internet relay: slower, and it may be paid by the megabyte.
    public let far: Bool
    /// The relay said the other end is there too.
    private(set) var isMet = false
    /// The last time anything arrived.
    private(set) var heardAt = Date()
    /// Sends not yet written to the socket, so a slow network drops video
    /// frames instead of queueing seconds of them.
    public private(set) var pendingSends = 0

    public var onState: (@Sendable (State) -> Void)?
    public var onControl: (@Sendable (Data) -> Void)?
    public var onVideo: (@Sendable (Data) -> Void)?
    public var onAudio: (@Sendable (Data) -> Void)?

    init(connection: NWConnection, pairing: PocketPairing, me: PocketSender, queue: DispatchQueue, far: Bool = false) {
        self.connection = connection
        self.pairing = pairing
        self.me = me
        self.queue = queue
        self.far = far
    }

    deinit {
        // A connection nobody holds any more must not linger half open.
        connection.cancel()
    }

    /// The other end, as text for logs ("192.168.1.4:51000").
    public var peer: String { "\(connection.endpoint)" }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in self?.stateChanged(state) }
        connection.start(queue: queue)
    }

    private func stateChanged(_ state: NWConnection.State) {
        switch state {
        case .ready:
            heardAt = Date()
            onState?(.handshaking)
            // Over the relay the other end may not be there yet: it says when.
            if far { return receiveMessage() }
            // The phone speaks first; the Mac answers only a good hello.
            if me == .phone { sendHello() }
            receive()
        case .failed(let error):
            close("\(error)")
        case .cancelled:
            close(nil)
        default:
            break
        }
    }

    private func sendHello() {
        guard let body = try? PocketLocalHandshake.hello(myNonce, from: me, pairing: pairing) else { return close("hello") }
        write(PocketLocalFrames.frame(.hello, body), drop: false)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                self.heardAt = Date()
                do {
                    for frame in try self.reader.push(data) { try self.handle(frame.channel, frame.body) }
                } catch {
                    return self.close("\(error)")
                }
            }
            if complete || error != nil { return self.close(error.map { "\($0)" }) }
            self.receive()
        }
    }

    /// The relay's messages: its own words ("here", "gone") as text, the
    /// other end's frames as binary.
    private func receiveMessage() {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, !self.closed else { return }
            if let error { return self.close("\(error)") }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            self.heardAt = Date()
            switch metadata?.opcode {
            case .text:
                switch data.map({ String(decoding: $0, as: UTF8.self) }) {
                case "here" where !self.isMet:
                    self.isMet = true
                    if self.me == .phone { self.sendHello() }
                case "gone":
                    return self.close("gone")
                default:
                    break
                }
            case .binary:
                do {
                    for frame in try self.reader.push(data ?? Data()) { try self.handle(frame.channel, frame.body) }
                } catch {
                    return self.close("\(error)")
                }
            case .ping, .pong:
                break
            default:
                return self.close("relay closed")
            }
            guard !self.closed else { return }
            self.receiveMessage()
        }
    }

    private func handle(_ channel: PocketLocalChannel, _ body: Data) throws {
        guard var session else {
            guard channel == .hello else { throw PocketLocalError.unexpectedChannel }
            let other: PocketSender = me == .mac ? .phone : .mac
            let theirs = try PocketLocalHandshake.open(body, from: other, pairing: pairing)
            if me == .mac { sendHello() }
            let phone = me == .phone ? myNonce : theirs, mac = me == .mac ? myNonce : theirs
            self.session = PocketLocalHandshake.session(pairing: pairing, phoneNonce: phone, macNonce: mac, me: me)
            myNonce = Data()
            onState?(.ready)
            return
        }
        let plain = try session.open(body, on: channel)
        self.session = session
        switch channel {
        case .control: onControl?(plain)
        case .video: onVideo?(plain)
        case .audio: onAudio?(plain)
        case .hello: throw PocketLocalError.unexpectedChannel
        }
    }

    public var isReady: Bool { session != nil && !closed }

    /// Seals and sends; `drop` lets a video frame go when the socket is
    /// behind (more than `backlog` sends waiting). Returns false when dropped.
    @discardableResult
    public func send(_ body: Data, on channel: PocketLocalChannel, dropIfBehind backlog: Int? = nil) -> Bool {
        guard !closed, var session else { return false }
        if let backlog, pendingSends > backlog { return false }
        guard let frame = try? session.seal(body, on: channel) else { return false }
        self.session = session
        write(frame, drop: backlog != nil)
        return true
    }

    public func send<T: Encodable>(control value: T) {
        guard let data = try? PocketLocalCoding.encode(value) else { return }
        send(data, on: .control)
    }

    private func write(_ frame: Data, drop: Bool) {
        pendingSends += 1
        let context = far ? NWConnection.ContentContext(identifier: "frame", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
                          : .defaultMessage
        connection.send(content: frame, contentContext: context, isComplete: far, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.pendingSends -= 1
            if let error { self.close("\(error)") }
        })
    }

    public func close(_ reason: String? = nil) {
        guard !closed else { return }
        closed = true
        session = nil
        connection.cancel()
        onState?(.closed(reason))
        onState = nil; onControl = nil; onVideo = nil; onAudio = nil
    }

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        parameters.serviceClass = .interactiveVideo
        return parameters
    }

    /// To the internet relay: a WebSocket with its access code.
    static func farParameters(code: String, secure: Bool) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 10
        let parameters = NWParameters(tls: secure ? NWProtocolTLS.Options() : nil, tcp: tcp)
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        socket.maximumMessageSize = PocketLocalFrames.maximumBody + 64
        socket.setAdditionalHeaders([("Authorization", "Bearer " + code)])
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        parameters.serviceClass = .interactiveVideo
        return parameters
    }
}

// MARK: Mac

/// Listens for the paired phone and advertises the pairing's service name.
/// One phone at a time: a new connection replaces the old one.
public final class PocketLocalServer: @unchecked Sendable {
    private let pairing: PocketPairing
    private let queue: DispatchQueue
    private var listener: NWListener?
    private var current: PocketLocalConnection?
    /// Connections still saying hello. Held here, or nothing would: the
    /// socket's own handlers only hold them weakly.
    private var pending: [ObjectIdentifier: PocketLocalConnection] = [:]

    /// A phone finished the handshake.
    public var onConnection: (@Sendable (PocketLocalConnection) -> Void)?
    /// The listener could not run (port, permission), as a line for Settings.
    public var onProblem: (@Sendable (String?) -> Void)?

    public init(pairing: PocketPairing, queue: DispatchQueue) {
        self.pairing = pairing
        self.queue = queue
    }

    public func start() {
        queue.async { [self] in
            guard listener == nil else { return }
            do {
                let listener = try NWListener(using: PocketLocalConnection.parameters())
                listener.service = NWListener.Service(name: pairing.localServiceName, type: PocketPairing.localServiceType)
                listener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready: self?.onProblem?(nil)
                    case .failed(let error): self?.onProblem?("\(error)"); self?.restart()
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                listener.start(queue: queue)
                self.listener = listener
            } catch {
                onProblem?("\(error)")
            }
        }
    }

    private func restart() {
        listener?.cancel()
        listener = nil
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in self?.start() }
    }

    private func accept(_ raw: NWConnection) {
        let connection = PocketLocalConnection(connection: raw, pairing: pairing, me: .mac, queue: queue)
        let id = ObjectIdentifier(connection)
        pending[id] = connection
        connection.onState = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .handshaking:
                break
            case .ready:
                self.pending[id] = nil
                if let old = self.current, old !== connection { old.close("replaced") }
                self.current = connection
                self.onConnection?(connection)
            case .closed:
                self.pending[id] = nil
                if self.current === connection { self.current = nil }
            }
        }
        // A connection that never says a good hello goes after a few seconds.
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, let waiting = self.pending[id] else { return }
            self.pending[id] = nil
            waiting.close("no hello")
        }
        connection.start()
    }

    /// The port it listens on once ready (for tests; the phone uses Bonjour).
    var port: UInt16? { listener?.port?.rawValue }

    public func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            current?.close("stopped")
            current = nil
            pending.values.forEach { $0.close("stopped") }
            pending = [:]
        }
    }
}

// MARK: Phone

/// Finds the paired Mac on the network and keeps one connection to it,
/// trying again while it is wanted.
public final class PocketLocalClient: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        /// Looking for the Mac.
        case searching
        case connecting
        case ready
    }

    private let pairing: PocketPairing
    private let queue: DispatchQueue
    private var browser: NWBrowser?
    private var connection: PocketLocalConnection?
    private var wanted = false
    private var endpoint: NWEndpoint?

    public var onState: (@Sendable (State) -> Void)?
    public var onConnection: (@Sendable (PocketLocalConnection) -> Void)?

    public init(pairing: PocketPairing, queue: DispatchQueue) {
        self.pairing = pairing
        self.queue = queue
    }

    public func start() {
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            browse()
        }
    }

    public func stop() {
        queue.async { [self] in
            wanted = false
            browser?.cancel(); browser = nil
            connection?.close("stopped"); connection = nil
            endpoint = nil
        }
    }

    private func browse() {
        guard wanted, browser == nil else { return }
        onState?(.searching)
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: PocketPairing.localServiceType, domain: nil), using: parameters)
        let name = pairing.localServiceName
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let mine = results.first {
                if case .service(let found, _, _, _) = $0.endpoint { return found == name }
                return false
            }
            self.endpoint = mine?.endpoint
            if let endpoint = mine?.endpoint, self.connection == nil { self.connect(endpoint) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.rebrowse() }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func rebrowse() {
        browser?.cancel(); browser = nil
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.browse() }
    }

    private func connect(_ endpoint: NWEndpoint) {
        guard wanted else { return }
        onState?(.connecting)
        let raw = NWConnection(to: endpoint, using: PocketLocalConnection.parameters())
        let connection = PocketLocalConnection(connection: raw, pairing: pairing, me: .phone, queue: queue)
        self.connection = connection
        connection.onState = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .handshaking: break
            case .ready:
                self.onState?(.ready)
                self.onConnection?(connection)
            case .closed:
                self.connection = nil
                guard self.wanted else { return }
                self.onState?(.searching)
                // Again soon, to the Mac as last seen (it may have moved).
                self.queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.wanted, self.connection == nil else { return }
                    if let endpoint = self.endpoint { self.connect(endpoint) } else { self.rebrowse() }
                }
            }
        }
        // A Mac that doesn't answer the hello in time is tried again.
        queue.asyncAfter(deadline: .now() + 6) { [weak connection] in
            if let connection, !connection.isReady { connection.close("timed out") }
        }
        connection.start()
    }
}
#endif
