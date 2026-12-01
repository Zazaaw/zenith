// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Security
import UniformTypeIdentifiers

// Zenith fork: LocalSend's sending side. A job offers the files to one device
// (prepare-upload, answered once the person there accepts), then uploads
// each one in turn, reporting bytes as they go; Cancel closes the waiting
// request or tells the device the session is over. No AppKit, so the tests
// run it against LocalSendReceiver on the loopback.

/// A file to send and how the device is told about it. Folders are sent as
/// their files, named "Folder/inside/file.jpg" as the LocalSend app does.
struct LocalSendOutgoingFile: Equatable {
    let url: URL
    let info: LocalSendFileInfo

    /// The files in `urls`, folders walked (hidden files left out), at most
    /// `LocalSendMessages.maximumFiles`. Unreadable items are skipped.
    static func collect(_ urls: [URL]) -> [LocalSendOutgoingFile] {
        var files: [LocalSendOutgoingFile] = []
        let manager = FileManager.default
        for url in urls where url.isFileURL {
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if !isDirectory.boolValue {
                if let file = make(url, name: url.lastPathComponent) { files.append(file) }
                continue
            }
            let root = url.lastPathComponent
            let keys: [URLResourceKey] = [.isRegularFileKey]
            guard let walker = manager.enumerator(at: url, includingPropertiesForKeys: keys,
                                                  options: [.skipsHiddenFiles]) else { continue }
            let base = url.resolvingSymlinksInPath().standardizedFileURL.path
            for case let item as URL in walker {
                guard files.count < LocalSendMessages.maximumFiles else { break }
                guard (try? item.resourceValues(forKeys: Set(keys)))?.isRegularFile == true else { continue }
                let path = item.resolvingSymlinksInPath().standardizedFileURL.path
                guard path.hasPrefix(base + "/") else { continue }
                if let file = make(item, name: root + "/" + path.dropFirst(base.count + 1)) { files.append(file) }
            }
        }
        return Array(files.prefix(LocalSendMessages.maximumFiles))
    }

    private static func make(_ url: URL, name: String) -> LocalSendOutgoingFile? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey,
                                                             .contentAccessDateKey, .isReadableKey]),
              values.isReadable != false, let size = values.fileSize else { return nil }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let metadata = LocalSendFileInfo.Metadata(modified: values.contentModificationDate.map(LocalSendDates.format),
                                                  accessed: values.contentAccessDate.map(LocalSendDates.format))
        return LocalSendOutgoingFile(url: url, info: LocalSendFileInfo(id: LocalSendReceiver.token(), fileName: name,
                                                                       size: Int64(size), fileType: type,
                                                                       metadata: metadata))
    }
}

final class LocalSendSendJob {
    enum State: Equatable {
        /// prepare-upload is out: the person on the other device decides.
        case waiting
        /// The device asks for a PIN; `wrong` after one that did not match.
        case needsPIN(wrong: Bool)
        case sending(sent: Int64, total: Int64)
        case done
        case declined
        /// Another transfer is going on there.
        case busy
        case failed(Failure)
        case cancelled

        var isFinal: Bool {
            switch self {
            case .done, .declined, .busy, .failed, .cancelled: return true
            case .waiting, .needsPIN, .sending: return false
            }
        }
    }

    enum Failure: Equatable { case unreachable, tooManyAttempts, refused(Int), file }

    /// How long the device's person may take to accept.
    static let acceptTimeout: TimeInterval = 5 * 60
    /// An upload that moves no byte for this long stops.
    static let uploadTimeout: TimeInterval = 30

    let files: [LocalSendOutgoingFile]
    let target: LocalSendTarget
    let queue: DispatchQueue
    private let ours: LocalSendDeviceInfo
    private let identity: SecIdentity?
    /// Every change, on `queue`.
    var onChange: ((State) -> Void)?
    private(set) var state = State.waiting
    private var call: LocalSendClientCall?
    private var sessionID: String?
    private var pending: [(LocalSendOutgoingFile, String)] = []
    private var sentBefore: Int64 = 0
    private var started = false

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.info.size } }

    init(files: [LocalSendOutgoingFile], target: LocalSendTarget, ours: LocalSendDeviceInfo, identity: SecIdentity?,
         queue: DispatchQueue) {
        self.files = files
        self.target = target
        self.ours = ours
        self.identity = identity
        self.queue = queue
    }

    /// Offers the files, with a PIN when the device asked for one.
    func start(pin: String? = nil) {
        queue.async { [self] in
            guard !state.isFinal, call == nil else { return }
            started = true
            set(.waiting)
            var info = ours
            info.announce = nil
            var offered: [String: LocalSendFileInfo] = [:]
            for file in files { offered[file.info.id] = file.info }
            let body = LocalSendMessages.encode(LocalSendPrepareUpload(info: info, files: offered))
            let query = pin.map { [("pin", $0)] } ?? []
            let call = LocalSendClientCall(target: target, method: "POST", path: LocalSendProtocol.Route.prepareUpload.path,
                                           query: query, body: .data(body, contentType: "application/json"),
                                           queue: queue, timeout: Self.acceptTimeout)
            self.call = call
            call.start(identity: identity) { [weak self] result in
                guard let self else { return }
                self.call = nil
                self.prepared(result, pinGiven: pin != nil)
            }
        }
    }

    /// Stops: the device hears of it, what it saved stays there.
    func cancel() {
        queue.async { [self] in
            guard !state.isFinal else { return }
            call?.cancel()
            call = nil
            pending.removeAll()
            if let sessionID { tellCancelled(sessionID) }
            set(.cancelled)
        }
    }

    private func set(_ next: State) {
        state = next
        onChange?(next)
    }

    private func prepared(_ result: Result<(status: Int, body: Data), LocalSendClientError>, pinGiven: Bool) {
        guard !state.isFinal else { return }
        switch result {
        case .failure(.cancelled): return
        case .failure(.file): return set(.failed(.file))
        case .failure: return set(.failed(.unreachable))
        case .success(let response):
            switch response.status {
            case 200:
                guard let reply = LocalSendMessages.decode(LocalSendPrepareUploadReply.self, from: response.body) else {
                    return set(.failed(.refused(200)))
                }
                sessionID = reply.sessionId
                pending = files.compactMap { file in reply.files[file.info.id].map { (file, $0) } }
                sentBefore = 0
                set(.sending(sent: 0, total: pending.reduce(0) { $0 + $1.0.info.size }))
                uploadNext()
            case 204: set(.done)
            case 401: set(.needsPIN(wrong: pinGiven))
            case 403: set(.declined)
            case 409: set(.busy)
            case 429: set(.failed(.tooManyAttempts))
            default: set(.failed(.refused(response.status)))
            }
        }
    }

    private func uploadNext() {
        guard case .sending(_, let total) = state, let sessionID else { return }
        guard !pending.isEmpty else { return set(.done) }
        let (file, token) = pending.removeFirst()
        let base = sentBefore
        let call = LocalSendClientCall(
            target: target, method: "POST", path: LocalSendProtocol.Route.upload.path,
            query: [("sessionId", sessionID), ("fileId", file.info.id), ("token", token)],
            body: .file(file.url, length: file.info.size), queue: queue, timeout: Self.uploadTimeout,
            progress: { [weak self] sent in
                guard let self, case .sending = self.state else { return }
                self.set(.sending(sent: base + sent, total: total))
            })
        self.call = call
        call.start(identity: identity) { [weak self] result in
            guard let self, !self.state.isFinal else { return }
            self.call = nil
            switch result {
            case .success(let response) where response.status == 200:
                self.sentBefore = base + file.info.size
                self.set(.sending(sent: self.sentBefore, total: total))
                self.uploadNext()
            case .failure(.cancelled):
                return
            case .failure(let error):
                self.tellCancelled(sessionID)
                self.set(.failed(error == .file ? .file : .unreachable))
            case .success(let response):
                self.tellCancelled(sessionID)
                self.set(.failed(.refused(response.status)))
            }
        }
    }

    private func tellCancelled(_ sessionID: String) {
        let call = LocalSendClientCall(target: target, method: "POST", path: LocalSendProtocol.Route.cancel.path,
                                       query: [("sessionId", sessionID)], queue: queue, timeout: 5)
        call.start(identity: identity) { _ in _ = call }
    }
}
