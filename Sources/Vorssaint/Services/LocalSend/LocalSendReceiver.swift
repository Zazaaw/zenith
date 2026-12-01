// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Darwin
import Foundation
import Security

// Zenith fork: LocalSend's receiving side, the routes of the protocol's
// upload API: register (a device introducing itself), info, prepare-upload
// (which waits for the person to accept or decline: never on its own),
// upload (each file streamed to disk under a name nothing else has) and
// cancel. One transfer at a time; a second sender gets 409 until it ends.
// Everything runs on the server's queue; `ask` is answered from anywhere.
// No AppKit, so the tests run it against LocalSendSender on the loopback.

/// A transfer someone wants to make, as the person is asked about it.
struct LocalSendIncoming: Equatable {
    let id: String
    let sender: LocalSendDeviceInfo
    let host: String
    /// In the sender's order of names.
    let files: [LocalSendFileInfo]
}

/// How a transfer ended.
struct LocalSendReceiveResult: Equatable {
    let id: String
    let sender: String
    /// What was saved, in the order it arrived.
    let saved: [URL]
    let expected: Int
    let folder: URL
    /// The sender stopped it, or it went quiet.
    let stopped: Bool
}

final class LocalSendReceiver {
    struct Configuration {
        var info: LocalSendDeviceInfo
        var pin: String?
        var folder: URL
    }

    /// The longest a request waits for Accept before it is declined.
    static let askTimeout: TimeInterval = 120
    /// An accepted transfer that sends nothing for this long ends.
    static let quietTimeout: TimeInterval = 120
    static let registerLimit = 64 * 1024

    let queue: DispatchQueue
    /// Read and written on `queue`.
    var configuration: Configuration
    /// Asks the person; `decide` may be called from any thread, once.
    var ask: ((LocalSendIncoming, @escaping (Bool) -> Void) -> Void)?
    /// A request still being asked about went away (the sender left,
    /// cancelled or it waited too long).
    var withdrawn: ((String) -> Void)?
    /// A device introduced itself.
    var onPeer: ((LocalSendDeviceInfo, String) -> Void)?
    var onFinished: ((LocalSendReceiveResult) -> Void)?
    /// A file is about to be written here.
    var onFileStarted: ((URL) -> Void)?
    /// Publishes each file's progress for Finder and the island's Downloads.
    var publishesProgress = false

    private var session: Session?
    private var gate = LocalSendPinGate()

    init(queue: DispatchQueue, configuration: Configuration) {
        self.queue = queue
        self.configuration = configuration
    }

    /// The router for LocalSendServer.
    func route(_ head: LocalSendHTTPHead, _ peer: LocalSendPeerAddress) -> LocalSendBodyPlan {
        guard let route = LocalSendProtocol.Route(path: head.path) else { return .respond(.status(404)) }
        switch (route, head.method) {
        case (.info, "GET"), (.info, "POST"):
            return .respond(.json(ownInfo()))
        case (.register, "POST"):
            return .collect(limit: Self.registerLimit) { [weak self] body, exchange in
                guard let self else { return }
                guard let info = LocalSendMessages.decode(LocalSendDeviceInfo.self, from: body), info.isValid else {
                    return exchange.respond(.status(400))
                }
                self.onPeer?(info, peer.host)
                exchange.respond(.json(self.ownInfo()))
            }
        case (.prepareUpload, "POST"):
            return prepareUpload(head, peer)
        case (.upload, "POST"):
            return upload(head, peer)
        case (.cancel, "POST"):
            cancel(head, peer)
            return .respond(.status(200))
        default:
            return .respond(.status(405))
        }
    }

    /// Ends whatever is going on, as when LocalSend turns off.
    func stopAll() {
        guard let session else { return }
        end(session, stopped: true)
    }

    private func ownInfo() -> Data {
        var info = configuration.info
        info.announce = nil
        return LocalSendMessages.encode(info)
    }

    // MARK: prepare-upload

    private func prepareUpload(_ head: LocalSendHTTPHead, _ peer: LocalSendPeerAddress) -> LocalSendBodyPlan {
        switch gate.check(pin: configuration.pin, given: head.query["pin"], host: peer.host,
                          now: ProcessInfo.processInfo.systemUptime) {
        case .allowed: break
        case .required, .wrong: return .respond(.status(401))
        case .locked: return .respond(.status(429))
        }
        if session != nil { return .respond(.status(409)) }
        return .collect(limit: LocalSendMessages.maximumJSONBytes) { [weak self] body, exchange in
            guard let self else { return }
            guard let request = LocalSendMessages.decode(LocalSendPrepareUpload.self, from: body)
                    .flatMap(LocalSendMessages.validated) else { return exchange.respond(.status(400)) }
            guard self.session == nil else { return exchange.respond(.status(409)) }
            let files = request.files.values.sorted {
                $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
            let session = Session(id: Self.token(), host: peer.host, sender: request.info, files: files,
                                  folder: self.configuration.folder)
            session.asking = exchange
            self.session = session
            self.onPeer?(request.info, peer.host)
            exchange.onAbandon = { [weak self, weak session] in
                guard let self, let session, self.session === session, session.asking != nil else { return }
                session.asking = nil
                self.session = nil
                session.timeout?.cancel()
                self.withdrawn?(session.id)
            }
            self.schedule(session, after: Self.askTimeout)
            let incoming = LocalSendIncoming(id: session.id, sender: request.info, host: peer.host, files: files)
            guard let ask = self.ask else { return self.decide(session, accept: false) }
            ask(incoming) { [weak self, weak session] accept in
                self?.queue.async {
                    guard let self, let session else { return }
                    self.decide(session, accept: accept)
                }
            }
        }
    }

    private func decide(_ session: Session, accept: Bool) {
        guard self.session === session, let exchange = session.asking else { return }
        session.asking = nil
        guard accept else {
            self.session = nil
            session.timeout?.cancel()
            exchange.respond(.status(403))
            return
        }
        var tokens: [String: String] = [:]
        for file in session.files { tokens[file.id] = Self.token() }
        session.tokens = tokens
        session.accepted = true
        schedule(session, after: Self.quietTimeout)
        exchange.respond(.json(LocalSendMessages.encode(LocalSendPrepareUploadReply(sessionId: session.id,
                                                                                    files: tokens))))
    }

    // MARK: upload

    private func upload(_ head: LocalSendHTTPHead, _ peer: LocalSendPeerAddress) -> LocalSendBodyPlan {
        guard let sessionID = head.query["sessionId"], let fileID = head.query["fileId"],
              let token = head.query["token"] else { return .respond(.status(400)) }
        guard let session, session.accepted, session.id == sessionID else { return .respond(.status(403)) }
        guard session.host == peer.host, session.tokens[fileID] == token,
              let file = session.files.first(where: { $0.id == fileID }) else { return .respond(.status(403)) }
        guard session.saved[fileID] == nil, session.uploads[fileID] == nil else { return .respond(.status(409)) }
        if let length = head.contentLength, length > file.size { return .respond(.status(400)) }
        guard let destination = session.destination(for: file) else { return .respond(.status(500)) }
        let upload = FileUpload(file: file, url: destination.url, handle: destination.handle,
                                publishes: publishesProgress) { [weak self, weak session] upload, outcome in
            guard let self, let session, self.session === session else { return }
            switch outcome {
            case .active: return self.schedule(session, after: Self.quietTimeout)
            case .saved: session.saved[fileID] = upload.url
            case .failed: session.failed.insert(fileID)
            }
            session.uploads[fileID] = nil
            self.schedule(session, after: Self.quietTimeout)
            if session.isComplete { self.end(session, stopped: false) }
        }
        session.uploads[fileID] = upload
        onFileStarted?(destination.url)
        schedule(session, after: Self.quietTimeout)
        return .stream(upload)
    }

    // MARK: cancel and ending

    private func cancel(_ head: LocalSendHTTPHead, _ peer: LocalSendPeerAddress) {
        guard let session, session.host == peer.host else { return }
        if let id = head.query["sessionId"], id != session.id { return }
        if let exchange = session.asking {
            session.asking = nil
            self.session = nil
            session.timeout?.cancel()
            exchange.respond(.status(403))
            withdrawn?(session.id)
            return
        }
        end(session, stopped: true)
    }

    private func schedule(_ session: Session, after delay: TimeInterval) {
        session.timeout?.cancel()
        let work = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            if let exchange = session.asking {
                session.asking = nil
                self.session = nil
                exchange.respond(.status(403))
                self.withdrawn?(session.id)
            } else {
                self.end(session, stopped: true)
            }
        }
        session.timeout = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func end(_ session: Session, stopped: Bool) {
        guard self.session === session else { return }
        self.session = nil
        session.timeout?.cancel()
        if let exchange = session.asking {
            session.asking = nil
            exchange.respond(.status(403))
            withdrawn?(session.id)
            return
        }
        for upload in session.uploads.values { upload.discard() }
        session.uploads.removeAll()
        let saved = session.files.compactMap { session.saved[$0.id] }
        onFinished?(LocalSendReceiveResult(id: session.id, sender: session.sender.alias, saved: saved,
                                           expected: session.files.count, folder: session.folder,
                                           stopped: stopped || saved.count < session.files.count))
    }

    static func token() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Session

private final class Session {
    let id: String
    let host: String
    let sender: LocalSendDeviceInfo
    let files: [LocalSendFileInfo]
    let folder: URL
    var asking: LocalSendExchange?
    var accepted = false
    var tokens: [String: String] = [:]
    var uploads: [String: FileUpload] = [:]
    var saved: [String: URL] = [:]
    var failed: Set<String> = []
    var timeout: DispatchWorkItem?
    /// A sent folder's name and the one it got here, so all its files land together.
    private var roots: [String: String] = [:]

    init(id: String, host: String, sender: LocalSendDeviceInfo, files: [LocalSendFileInfo], folder: URL) {
        self.id = id
        self.host = host
        self.sender = sender
        self.files = files
        self.folder = folder
    }

    var isComplete: Bool { uploads.isEmpty && saved.count + failed.count >= files.count }

    /// A file created for `file` under a name nothing has: folders the
    /// sender named keep their shape, and nothing is ever overwritten.
    func destination(for file: LocalSendFileInfo) -> (url: URL, handle: FileHandle)? {
        var components = LocalSendNaming.components(of: file.fileName)
        guard let name = components.popLast() else { return nil }
        var directory = folder
        if let root = components.first {
            let mapped = roots[root] ?? LocalSendNaming.unique(root) { candidate in
                FileManager.default.fileExists(atPath: self.folder.appendingPathComponent(candidate).path)
            }
            roots[root] = mapped
            directory = components.dropFirst().reduce(folder.appendingPathComponent(mapped, isDirectory: true)) {
                $0.appendingPathComponent($1, isDirectory: true)
            }
            guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else {
                return nil
            }
        }
        var refused = Set<String>()
        for _ in 0..<64 {
            let chosen = LocalSendNaming.unique(name) { candidate in
                refused.contains(candidate)
                    || FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path)
            }
            let url = directory.appendingPathComponent(chosen, isDirectory: false)
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor >= 0 { return (url, FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)) }
            refused.insert(chosen)
        }
        return nil
    }
}

// MARK: - One file

private final class FileUpload: LocalSendBodySink {
    enum Outcome { case active, saved, failed }

    let file: LocalSendFileInfo
    let url: URL
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var hasher = SHA256()
    private let progress: Progress?
    private let report: (FileUpload, Outcome) -> Void
    private var ended = false

    init(file: LocalSendFileInfo, url: URL, handle: FileHandle, publishes: Bool,
         report: @escaping (FileUpload, Outcome) -> Void) {
        self.file = file
        self.url = url
        self.handle = handle
        self.report = report
        if publishes {
            // Finder and the island's Downloads show it filling up.
            let progress = Progress(totalUnitCount: max(1, file.size))
            progress.kind = .file
            progress.fileOperationKind = .receiving
            progress.fileURL = url
            progress.isCancellable = false
            progress.publish()
            self.progress = progress
        } else {
            progress = nil
        }
    }

    func receive(_ data: Data) -> LocalSendHTTPResponse? {
        guard !ended, let handle else { return .status(500) }
        guard written + Int64(data.count) <= file.size else {
            fail()
            return .status(400)
        }
        do {
            try handle.write(contentsOf: data)
        } catch {
            fail()
            return .status(500)
        }
        written += Int64(data.count)
        if file.sha256 != nil { hasher.update(data: data) }
        progress?.completedUnitCount = written
        report(self, .active)
        return nil
    }

    func finish() -> LocalSendHTTPResponse {
        guard !ended else { return .status(500) }
        guard written == file.size else {
            fail()
            return .status(400)
        }
        if let expected = file.sha256, !expected.isEmpty {
            let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard expected.caseInsensitiveCompare(actual) == .orderedSame else {
                fail()
                return .status(422)
            }
        }
        try? handle?.close()
        handle = nil
        if let modified = file.metadata?.modified.flatMap(LocalSendDates.parse) {
            try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        ended = true
        progress?.completedUnitCount = max(1, file.size)
        progress?.unpublish()
        report(self, .saved)
        return .status(200)
    }

    func abandon() {
        guard !ended else { return }
        fail()
    }

    /// Stopped from outside (a cancel, LocalSend turning off).
    func discard() {
        guard !ended else { return }
        ended = true
        cleanUp()
    }

    private func fail() {
        guard !ended else { return }
        ended = true
        cleanUp()
        report(self, .failed)
    }

    private func cleanUp() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: url)
        progress?.cancel()
        progress?.unpublish()
    }
}

/// The protocol's dates (ISO 8601, with or without fractions).
enum LocalSendDates {
    static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    static func format(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
