// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Network
import Security

// Zenith fork: LocalSend's HTTP over Network.framework, both ways. The
// server answers on one port (53317, any free one in the tests) with TLS from
// the device identity, reads each request's head and hands it to a router,
// which answers at once, collects a JSON body or streams an upload to disk.
// The client makes one connection per request, pins the device's certificate
// to the fingerprint it announced and presents this Mac's own when asked.
// Nothing polls: each connection reads when bytes arrive. Every callback runs
// on the queue the owner passes in.

/// Where a request came from.
struct LocalSendPeerAddress: Equatable {
    var host: String
    var port: Int

    /// IPv4 written plainly, IPv6 without its zone.
    static func host(of endpoint: NWEndpoint) -> LocalSendPeerAddress? {
        guard case let .hostPort(host, port) = endpoint else { return nil }
        let text: String
        switch host {
        case .ipv4(let address): text = "\(address)"
        case .ipv6(let address): text = "\(address)"
        case .name(let name, _): text = name
        @unknown default: text = "\(host)"
        }
        return LocalSendPeerAddress(host: normalized(text), port: Int(port.rawValue))
    }

    static func normalized(_ host: String) -> String {
        var host = host
        if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
        if host.lowercased().hasPrefix("::ffff:"), host.dropFirst(7).split(separator: ".").count == 4 {
            host = String(host.dropFirst(7))
        }
        return host
    }
}

/// A request waiting for its answer, such as prepare-upload while the
/// person decides. `onAbandon` runs if the sender goes away first.
final class LocalSendExchange {
    fileprivate var responder: ((LocalSendHTTPResponse) -> Void)?
    var onAbandon: (() -> Void)?

    func respond(_ response: LocalSendHTTPResponse) {
        let responder = self.responder
        self.responder = nil
        onAbandon = nil
        responder?(response)
    }

    var isOpen: Bool { responder != nil }
}

/// Takes an upload's bytes as they arrive.
protocol LocalSendBodySink: AnyObject {
    /// A piece of the body; a response ends the request early (and the connection).
    func receive(_ data: Data) -> LocalSendHTTPResponse?
    /// The whole body arrived.
    func finish() -> LocalSendHTTPResponse
    /// The connection went away before the body ended.
    func abandon()
}

/// What the server does with a request once its head is read.
enum LocalSendBodyPlan {
    case respond(LocalSendHTTPResponse)
    /// Reads a body of at most `limit` bytes, then hands it over with the
    /// exchange to answer, now or later.
    case collect(limit: Int, (Data, LocalSendExchange) -> Void)
    case stream(LocalSendBodySink)
}

enum LocalSendTLS {
    /// TLS for the server, from the device identity; plain TCP without one.
    static func serverParameters(identity: SecIdentity?) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        guard let identity, let secIdentity = sec_identity_create(identity) else { return NWParameters(tls: nil, tcp: tcp) }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, secIdentity)
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        return NWParameters(tls: tls, tcp: tcp)
    }

    /// TLS for the client: any self-signed certificate whose fingerprint is
    /// the one the device announced (any at all when it announced none),
    /// presenting this Mac's identity when the device asks for one.
    static func clientParameters(scheme: LocalSendScheme, identity: SecIdentity?, fingerprint: String?,
                                 queue: DispatchQueue) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 8
        guard scheme == .https else { return NWParameters(tls: nil, tcp: tcp) }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_add_tls_application_protocol(options, "http/1.1")
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        if let identity, let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, secIdentity)
        }
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate], let leaf = chain.first else {
                return complete(false)
            }
            let actual = LocalSendFingerprint.of(certificate: SecCertificateCopyData(leaf) as Data)
            complete(fingerprint.map { LocalSendFingerprint.matches($0, actual) } ?? true)
        }, queue)
        return NWParameters(tls: tls, tcp: tcp)
    }
}

// MARK: - Server

final class LocalSendServer {
    typealias Router = (LocalSendHTTPHead, LocalSendPeerAddress) -> LocalSendBodyPlan

    /// At most this many connections at once; more are turned away.
    static let maximumConnections = 32

    let queue: DispatchQueue
    private let router: Router
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: LocalSendServerConnection] = [:]

    init(queue: DispatchQueue, router: @escaping Router) {
        self.queue = queue
        self.router = router
    }

    /// Listens on `port` (0 for any) of every interface, or only of `host`.
    /// `ready` reports the port, or the error, once.
    func start(port: UInt16, host: String? = nil, identity: SecIdentity?,
               ready: @escaping (Result<UInt16, Error>) -> Void) {
        queue.async { [self] in
            stopNow()
            let parameters = LocalSendTLS.serverParameters(identity: identity)
            let listener: NWListener
            do {
                if let host {
                    parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host),
                                                                 port: NWEndpoint.Port(rawValue: port) ?? .any)
                    listener = try NWListener(using: parameters)
                } else {
                    listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
                }
            } catch {
                ready(.failure(error))
                return
            }
            var reported = false
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    guard !reported else { return }
                    reported = true
                    ready(.success(listener?.port?.rawValue ?? port))
                case .failed(let error):
                    if !reported {
                        reported = true
                        ready(.failure(error))
                    }
                    self?.stopNow()
                case .waiting(let error):
                    // A port in use leaves the listener waiting; say so once.
                    if !reported {
                        reported = true
                        ready(.failure(error))
                        self?.stopNow()
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            self.listener = listener
            listener.start(queue: queue)
        }
    }

    func stop() { queue.async { [self] in stopNow() } }

    private func stopNow() {
        listener?.newConnectionHandler = nil
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        let open = connections.values
        connections.removeAll()
        open.forEach { $0.close() }
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < Self.maximumConnections else {
            connection.cancel()
            return
        }
        let handler = LocalSendServerConnection(connection: connection, queue: queue, router: router)
        let id = ObjectIdentifier(handler)
        handler.onClose = { [weak self] in self?.connections[id] = nil }
        connections[id] = handler
        handler.start()
    }
}

/// One client connection: requests one after another (keep-alive).
private final class LocalSendServerConnection {
    private enum State {
        case head
        case collecting(LocalSendBodyReader, Data, Int, (Data, LocalSendExchange) -> Void, keepAlive: Bool)
        case streaming(LocalSendBodyReader, LocalSendBodySink, keepAlive: Bool)
        /// The body is in; the answer is being decided.
        case waiting(LocalSendExchange)
        case closed
    }

    /// A connection that sends nothing for this long is closed (not while
    /// a request waits for its answer).
    static let idleTimeout: TimeInterval = 120

    let connection: NWConnection
    let queue: DispatchQueue
    let router: LocalSendServer.Router
    var onClose: (() -> Void)?
    private var state = State.head
    private var buffer = Data()
    private var peer = LocalSendPeerAddress(host: "", port: 0)
    private var idle: DispatchWorkItem?

    init(connection: NWConnection, queue: DispatchQueue, router: @escaping LocalSendServer.Router) {
        self.connection = connection
        self.queue = queue
        self.router = router
    }

    func start() {
        peer = LocalSendPeerAddress.host(of: connection.endpoint) ?? peer
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: queue)
        armIdle()
        read()
    }

    func close() {
        if case .closed = state { return }
        let previous = state
        state = .closed
        idle?.cancel()
        idle = nil
        switch previous {
        case .streaming(_, let sink, _): sink.abandon()
        case .waiting(let exchange):
            exchange.responder = nil
            let abandon = exchange.onAbandon
            exchange.onAbandon = nil
            abandon?()
        default: break
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose?()
        onClose = nil
    }

    private func armIdle() {
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if case .waiting = self.state { return }
            self.close()
        }
        idle = work
        queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: work)
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if case .closed = self.state { return }
            if let data, !data.isEmpty {
                self.armIdle()
                self.handle(data)
            }
            if case .closed = self.state { return }
            if isComplete || error != nil {
                // A sender that leaves while its request waits for an
                // answer is noticed here, so the question goes too.
                self.close()
                return
            }
            self.read()
        }
    }

    private func handle(_ incoming: Data) {
        switch state {
        case .head:
            buffer.append(incoming)
            parseHead()
        case .collecting, .streaming:
            feed(incoming)
        case .waiting:
            // A next request may arrive before this one is answered; it
            // waits its turn, within reason.
            buffer.append(incoming)
            if buffer.count > LocalSendHTTPParser.maximumHeadBytes * 4 { close() }
        case .closed:
            break
        }
    }

    private func parseHead() {
        guard case .head = state else { return }
        guard let end = LocalSendHTTPParser.headEnd(in: buffer) else {
            if buffer.count > LocalSendHTTPParser.maximumHeadBytes { send(.status(400), keepAlive: false) }
            return
        }
        let headBytes = buffer.prefix(end)
        let rest = Data(buffer.dropFirst(end))
        buffer.removeAll()
        guard let head = LocalSendHTTPParser.request(Data(headBytes)) else {
            send(.status(400), keepAlive: false)
            return
        }
        if head.expectsContinue {
            connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        }
        let keepAlive = !head.wantsClose
        let reader = LocalSendBodyReader(head.framing)
        switch router(head, peer) {
        case .respond(let response):
            if head.framing == .none {
                send(response, keepAlive: keepAlive, leftover: rest)
            } else {
                // The body is not wanted: answer and close rather than read it.
                send(response, keepAlive: false)
            }
        case .collect(let limit, let handler):
            state = .collecting(reader, Data(), limit, handler, keepAlive: keepAlive)
            feed(rest)
        case .stream(let sink):
            state = .streaming(reader, sink, keepAlive: keepAlive)
            feed(rest)
        }
    }

    private func feed(_ data: Data) {
        switch state {
        case .collecting(var reader, var body, let limit, let handler, let keepAlive):
            let step = reader.feed(data)
            guard !step.failed else { return send(.status(400), keepAlive: false) }
            body.append(step.body)
            guard body.count <= limit else { return send(.status(413), keepAlive: false) }
            guard step.finished else {
                state = .collecting(reader, body, limit, handler, keepAlive: keepAlive)
                return
            }
            let exchange = LocalSendExchange()
            let leftover = step.leftover
            exchange.responder = { [weak self] response in
                self?.queue.async {
                    guard let self, case .waiting = self.state else { return }
                    let pending = self.buffer
                    self.buffer.removeAll()
                    self.send(response, keepAlive: keepAlive, leftover: leftover + pending)
                }
            }
            state = .waiting(exchange)
            handler(body, exchange)
        case .streaming(var reader, let sink, let keepAlive):
            let step = reader.feed(data)
            guard !step.failed else {
                sink.abandon()
                state = .head
                return send(.status(400), keepAlive: false)
            }
            if !step.body.isEmpty, let early = sink.receive(step.body) {
                state = .head
                return send(early, keepAlive: false)
            }
            guard step.finished else {
                state = .streaming(reader, sink, keepAlive: keepAlive)
                return
            }
            state = .head
            send(sink.finish(), keepAlive: keepAlive, leftover: step.leftover)
        default:
            break
        }
    }

    /// Writes a response; with keep-alive the next request is read from
    /// `leftover` on, otherwise the connection closes once it is out.
    private func send(_ response: LocalSendHTTPResponse, keepAlive: Bool, leftover: Data = Data()) {
        if case .closed = state { return }
        let bytes = response.serialized(keepAlive: keepAlive)
        if keepAlive {
            state = .head
            connection.send(content: bytes, completion: .contentProcessed { _ in })
            buffer = leftover
            if !buffer.isEmpty { parseHead() }
        } else {
            connection.send(content: bytes, completion: .contentProcessed { [weak self] _ in
                self?.queue.async { self?.close() }
            })
            state = .waiting(LocalSendExchange()) // nothing more is read
        }
    }
}

// MARK: - Client

enum LocalSendClientError: Error, Equatable {
    case unreachable
    case timedOut
    case cancelled
    case badResponse
    case file
}

/// Where a request goes: a device's address and how it speaks.
struct LocalSendTarget: Equatable {
    var host: String
    var port: Int
    var scheme: LocalSendScheme
    /// The fingerprint its certificate must have, when it announced one.
    var fingerprint: String?

    init(host: String, port: Int, scheme: LocalSendScheme, fingerprint: String?) {
        self.host = host
        self.port = port
        self.scheme = scheme
        self.fingerprint = fingerprint
    }

    init(_ device: LocalSendDevice) {
        self.init(host: device.host, port: device.port, scheme: device.scheme, fingerprint: device.fingerprint)
    }
}

/// One request on its own connection. `cancel()` ends it with `.cancelled`.
final class LocalSendClientCall {
    enum Body {
        case none
        case data(Data, contentType: String)
        case file(URL, length: Int64)
    }

    typealias Completion = (Result<(status: Int, body: Data), LocalSendClientError>) -> Void

    /// The most a response body may hold.
    static let maximumResponseBytes = 8 * 1024 * 1024
    static let chunkSize = 256 * 1024

    private let target: LocalSendTarget
    private let method: String
    private let pathAndQuery: String
    private let body: Body
    private let queue: DispatchQueue
    private let timeout: TimeInterval
    private let progress: ((Int64) -> Void)?
    private var completion: Completion?
    private var connection: NWConnection?
    private var buffer = Data()
    private var status: LocalSendHTTPStatusHead?
    private var reader: LocalSendBodyReader?
    private var responseBody = Data()
    private var file: FileHandle?
    private var sent: Int64 = 0
    private var timer: DispatchWorkItem?

    /// `timeout` counts from the last sign of life: a byte sent or received.
    init(target: LocalSendTarget, method: String, path: String, query: [(String, String)] = [], body: Body = .none,
         queue: DispatchQueue, timeout: TimeInterval = 15, progress: ((Int64) -> Void)? = nil) {
        self.target = target
        self.method = method
        self.pathAndQuery = query.isEmpty ? path : path + "?" + LocalSendHTTPParser.queryString(query)
        self.body = body
        self.queue = queue
        self.timeout = timeout
        self.progress = progress
    }

    func start(identity: SecIdentity?, completion: @escaping Completion) {
        queue.async { [self] in
            self.completion = completion
            guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: target.port)) else { return finish(.failure(.unreachable)) }
            let parameters = LocalSendTLS.clientParameters(scheme: target.scheme, identity: identity,
                                                           fingerprint: target.fingerprint, queue: queue)
            let connection = NWConnection(host: NWEndpoint.Host(target.host), port: port, using: parameters)
            self.connection = connection
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.sendRequest()
                case .waiting, .failed: self.finish(.failure(.unreachable))
                case .cancelled: self.finish(.failure(.cancelled))
                default: break
                }
            }
            armTimer()
            connection.start(queue: queue)
        }
    }

    func cancel() { queue.async { [self] in finish(.failure(.cancelled)) } }

    private func armTimer() {
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure(.timedOut)) }
        timer = work
        queue.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func finish(_ result: Result<(status: Int, body: Data), LocalSendClientError>) {
        guard let completion else { return }
        self.completion = nil
        timer?.cancel()
        timer = nil
        try? file?.close()
        file = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        completion(result)
    }

    private func sendRequest() {
        guard let connection else { return }
        let head: Data
        switch body {
        case .none:
            head = LocalSendHTTPResponse.requestHead(method: method, target: pathAndQuery, host: target.host,
                                                     port: target.port, contentLength: method == "GET" ? nil : 0)
            connection.send(content: head, completion: .contentProcessed { _ in })
        case let .data(data, contentType):
            head = LocalSendHTTPResponse.requestHead(method: method, target: pathAndQuery, host: target.host,
                                                     port: target.port, contentLength: Int64(data.count),
                                                     contentType: contentType)
            connection.send(content: head + data, completion: .contentProcessed { _ in })
        case let .file(url, length):
            guard let handle = try? FileHandle(forReadingFrom: url) else { return finish(.failure(.file)) }
            file = handle
            head = LocalSendHTTPResponse.requestHead(method: method, target: pathAndQuery, host: target.host,
                                                     port: target.port, contentLength: length,
                                                     contentType: "application/octet-stream")
            connection.send(content: head, completion: .contentProcessed { [weak self] error in
                guard let self, error == nil else { return }
                self.sendChunk(length: length)
            })
        }
        read()
    }

    /// The file in pieces, each after the last has gone out.
    private func sendChunk(length: Int64) {
        guard completion != nil, status == nil, let connection, let file else { return }
        guard sent < length else { return }
        let want = Int(min(Int64(Self.chunkSize), length - sent))
        guard let chunk = try? file.read(upToCount: want), !chunk.isEmpty else { return finish(.failure(.file)) }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self, self.completion != nil else { return }
            guard error == nil else { return self.finish(.failure(.unreachable)) }
            self.sent += Int64(chunk.count)
            self.armTimer()
            self.progress?(self.sent)
            self.sendChunk(length: length)
        })
    }

    private func read() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, self.completion != nil else { return }
            if let data, !data.isEmpty {
                self.armTimer()
                self.handle(data)
            }
            guard self.completion != nil else { return }
            if isComplete || error != nil {
                if var reader = self.reader, reader.closed(), let status = self.status {
                    return self.finish(.success((status.status, self.responseBody)))
                }
                return self.finish(.failure(self.status == nil && error != nil ? .unreachable : .badResponse))
            }
            self.read()
        }
    }

    private func handle(_ data: Data) {
        if status == nil {
            buffer.append(data)
            while status == nil {
                guard let end = LocalSendHTTPParser.headEnd(in: buffer) else {
                    if buffer.count > LocalSendHTTPParser.maximumHeadBytes { finish(.failure(.badResponse)) }
                    return
                }
                guard let head = LocalSendHTTPParser.response(Data(buffer.prefix(end))) else {
                    return finish(.failure(.badResponse))
                }
                buffer = Data(buffer.dropFirst(end))
                if (100..<200).contains(head.status) { continue } // 100 Continue: the real answer follows
                status = head
                reader = LocalSendBodyReader(head.framing)
            }
            let rest = buffer
            buffer.removeAll()
            consume(rest)
        } else {
            consume(data)
        }
    }

    private func consume(_ data: Data) {
        guard var reader, let status else { return }
        let step = reader.feed(data)
        self.reader = reader
        guard !step.failed else { return finish(.failure(.badResponse)) }
        responseBody.append(step.body)
        guard responseBody.count <= Self.maximumResponseBytes else { return finish(.failure(.badResponse)) }
        if step.finished || reader.isFinished { finish(.success((status.status, responseBody))) }
    }
}
