// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import PocketKit
import UIKit

/// Pocket Files on the phone: asks the Mac for folders, searches and
/// previews over the live link, and carries files both ways through the
/// relay's Storage (PocketFileCarrier). Files from the Mac are kept in
/// Documents/From Mac, which the Files app shows under On My iPhone → Pocket.
@MainActor
@Observable
final class FilesStore {
    static let shared = FilesStore()

    struct Transfer: Identifiable, Equatable {
        enum Direction: Equatable { case fromMac, toMac }
        enum Phase: Equatable {
            case starting
            case moving
            /// Sent to the Mac; waiting for it to say where it saved the file.
            case saving
            case done(URL?)
            case failed(String)
            case cancelled
        }

        let id: UUID
        let direction: Direction
        var name: String
        var size: Int64
        var moved: Int64 = 0
        var phase: Phase = .starting
        /// The Mac's answers to the command name it.
        var request: UUID?
        /// A download's source on the Mac, so it isn't fetched twice.
        var source: String?

        var fraction: Double { size > 0 ? min(1, Double(moved) / Double(size)) : (phase == .moving ? 0 : 1) }
        var isActive: Bool {
            switch phase {
            case .starting, .moving, .saving: return true
            default: return false
            }
        }
    }

    private(set) var home: PocketFilesHome?
    private(set) var transfers: [Transfer] = []
    private(set) var thumbnails: [String: UIImage] = [:]
    private(set) var problem: String?

    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<PocketFilesReply.Body?, Never>] = [:]
    /// Answers that came before their request was registered (a fast Mac).
    @ObservationIgnored private var early: [UUID: (PocketFilesReply.Body, Date)] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var cancelledIDs: Set<UUID> = []
    @ObservationIgnored private var askedThumbnails: Set<String> = []
    @ObservationIgnored private var background: UIBackgroundTaskIdentifier = .invalid

    /// How long a question waits for the Mac.
    static let answerTimeout: TimeInterval = 15

    // MARK: Folders

    static var downloads: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("From Mac", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: Asking the Mac

    /// Sends a Files request and waits for its first answer; nil on timeout
    /// or when Pocket isn't connected.
    func ask(_ request: PocketFilesRequest, model: PocketModel,
             timeout: TimeInterval = answerTimeout) async -> PocketFilesReply.Body? {
        if PocketDemo.isOn { return await PocketDemo.answer(request) }
        guard let link = model.pocketLink, model.link == .live else {
            problem = "Pocket isn't connected to your Mac right now."
            return nil
        }
        guard let id = try? await link.send(.command(.files(request))) else {
            problem = "Pocket isn't connected yet. Try again in a moment."
            return nil
        }
        problem = nil
        if let (body, _) = early.removeValue(forKey: id) { return body }
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                if let pending = waiting.removeValue(forKey: id) {
                    problem = PocketPresentation.noAnswer
                    pending.resume(returning: nil)
                }
            }
        }
    }

    /// Every `.files` answer from the Mac lands here.
    func receive(_ reply: PocketFilesReply) {
        if let continuation = waiting.removeValue(forKey: reply.request) {
            continuation.resume(returning: reply.body)
            return
        }
        // A later answer about a transfer: saved, or failed halfway.
        if let index = transfers.firstIndex(where: { $0.request == reply.request }) {
            switch reply.body {
            case .saved(_, let name, _):
                transfers[index].name = name
                transfers[index].phase = .done(nil)
                Haptics.success()
                endBackgroundIfIdle()
            case .failed(let line):
                let id = transfers[index].id
                tasks.removeValue(forKey: id)?.cancel()
                transfers[index].phase = .failed(line)
                endBackgroundIfIdle()
            default:
                break
            }
            return
        }
        let now = Date()
        early = early.filter { now.timeIntervalSince($0.value.1) < 30 }
        early[reply.request] = (reply.body, now)
    }

    func loadHome(model: PocketModel) async {
        guard case .home(let next)? = await ask(.home, model: model) else { return }
        home = next
    }

    /// Why a folder didn't open, in words for the screen.
    struct Failure: Error { let line: String }

    func list(_ path: String, page: Int, model: PocketModel) async -> Result<PocketFolderListing, Failure> {
        switch await ask(.list(path: path, page: page), model: model) {
        case .listing(let listing)?: return .success(listing)
        case .failed(let line)?: return .failure(Failure(line: line))
        default: return .failure(Failure(line: problem ?? PocketPresentation.noAnswer))
        }
    }

    func search(_ query: String, model: PocketModel) async -> [PocketFileEntry]? {
        guard case .results(_, let entries)? = await ask(.search(query: query), model: model) else { return nil }
        return entries
    }

    @discardableResult
    func setFavorite(_ path: String, on: Bool, model: PocketModel) async -> Bool {
        guard case .favorited? = await ask(.favorite(path: path, on: on), model: model) else { return false }
        await loadHome(model: model)
        return true
    }

    /// Asks for previews of what shows and has none yet, a batch at a time.
    func wantThumbnails(_ entries: [PocketFileEntry], model: PocketModel) {
        let wanted = entries.filter { $0.previewable && thumbnails[key($0)] == nil && !askedThumbnails.contains(key($0)) }
        guard !wanted.isEmpty else { return }
        wanted.forEach { askedThumbnails.insert(key($0)) }
        let byPath = Dictionary(wanted.map { ($0.path, key($0)) }, uniquingKeysWith: { a, _ in a })
        for start in stride(from: 0, to: wanted.count, by: PocketFiles.thumbnailBatch) {
            let batch = wanted[start..<min(start + PocketFiles.thumbnailBatch, wanted.count)].map(\.path)
            Task {
                guard case .thumbnails(let images)? = await ask(.thumbnails(paths: batch), model: model) else { return }
                for image in images {
                    if let key = byPath[image.path], let picture = UIImage(data: image.jpeg) { thumbnails[key] = picture }
                }
            }
        }
    }

    func thumbnail(_ entry: PocketFileEntry) -> UIImage? { thumbnails[key(entry)] }

    /// A preview belongs to a version of the file.
    private func key(_ entry: PocketFileEntry) -> String {
        "\(entry.path)|\(entry.modified?.timeIntervalSince1970 ?? 0)"
    }

    // MARK: Mac → phone

    /// Downloads a file (a folder arrives zipped). A second tap on one under
    /// way does nothing; on one done it opens the copy.
    func download(_ entry: PocketFileEntry, model: PocketModel) {
        guard let pairing = model.pairing else { return }
        if transfers.contains(where: { $0.source == entry.path && $0.isActive }) { return }
        let local = Transfer(id: UUID(), direction: .fromMac, name: entry.folder ? entry.name + ".zip" : entry.name,
                             size: entry.size ?? 0, source: entry.path)
        transfers.insert(local, at: 0)
        if PocketDemo.isOn { return demoDownload(entry, id: local.id) }
        beginBackground()
        let carrier = PocketFileCarrier(pairing: pairing)
        tasks[local.id] = Task {
            guard let link = model.pocketLink, model.link == .live,
                  let request = try? await link.send(.command(.files(.download(path: entry.path)))) else {
                return fail(local.id, "Pocket isn't connected to your Mac right now.")
            }
            update(local.id) { $0.request = request }
            let answer: PocketFilesReply.Body?
            if let (body, _) = early.removeValue(forKey: request) {
                answer = body
            } else {
                answer = await withCheckedContinuation { continuation in
                    waiting[request] = continuation
                    Task {
                        // Zipping a big folder takes a while before the first answer.
                        try? await Task.sleep(for: .seconds(entry.folder ? 120 : Self.answerTimeout))
                        waiting.removeValue(forKey: request)?.resume(returning: nil)
                    }
                }
            }
            guard case .sending(let transfer)? = answer else {
                if case .failed(let line)? = answer { return fail(local.id, line) }
                return fail(local.id, PocketPresentation.noAnswer)
            }
            update(local.id) { $0.name = transfer.name; $0.size = transfer.size; $0.phase = .moving }
            let partial = FileManager.default.temporaryDirectory.appendingPathComponent(transfer.id.uuidString)
            let id = local.id
            do {
                try await carrier.receive(transfer, into: partial, progress: { bytes in
                    Task { @MainActor in FilesStore.shared.update(id) { $0.moved = bytes } }
                }, cancelled: { Task.isCancelled })
                let target = Self.place(partial, named: PocketFiles.safeName(transfer.name))
                update(id) { $0.moved = transfer.size; $0.phase = .done(target) }
                Haptics.success()
            } catch {
                try? FileManager.default.removeItem(at: partial)
                // The Mac may have said why already (`.failed`), or the user cancelled.
                if Task.isCancelled || cancelledIDs.contains(id) { update(id) { if $0.isActive { $0.phase = .cancelled } } }
                else { fail(id, "The file stopped halfway. Try again.") }
            }
            tasks[id] = nil
            endBackgroundIfIdle()
        }
    }

    private static func place(_ partial: URL, named name: String) -> URL? {
        let folder = downloads
        let manager = FileManager.default
        guard let free = PocketFiles.available(name, exists: { manager.fileExists(atPath: folder.appendingPathComponent($0).path) })
        else { return nil }
        let target = folder.appendingPathComponent(free)
        do {
            try manager.moveItem(at: partial, to: target)
            return target
        } catch {
            return nil
        }
    }

    // MARK: Phone → Mac

    /// Sends a file the phone has (a copy it may delete afterwards when
    /// `temporary`) into `folder` on the Mac, or the Mac's inbox.
    func upload(_ file: URL, name: String, to folder: String?, temporary: Bool, model: PocketModel) {
        guard let pairing = model.pairing else { return }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init) ?? 0
        let transfer = PocketFileTransfer(name: PocketFiles.safeName(name), size: size)
        var local = Transfer(id: transfer.id, direction: .toMac, name: transfer.name, size: size)
        guard transfer.isValid else {
            local.phase = .failed("That's too big to send through Pocket (4 GB at most).")
            transfers.insert(local, at: 0)
            return
        }
        transfers.insert(local, at: 0)
        if PocketDemo.isOn { return demoUpload(file, id: transfer.id, temporary: temporary) }
        beginBackground()
        let carrier = PocketFileCarrier(pairing: pairing)
        let id = transfer.id
        tasks[id] = Task {
            defer { if temporary { try? FileManager.default.removeItem(at: file) } }
            guard let link = model.pocketLink, model.link == .live,
                  let request = try? await link.send(.command(.files(.deliver(transfer, folder: folder)))) else {
                return fail(id, "Pocket isn't connected to your Mac right now.")
            }
            update(id) { $0.request = request; $0.phase = .moving }
            do {
                try await carrier.send(file, as: transfer, progress: { bytes in
                    Task { @MainActor in FilesStore.shared.update(id) { $0.moved = bytes } }
                }, cancelled: { Task.isCancelled })
                // The Mac answers `.saved` (or `.failed`) once it has it all.
                update(id) { if $0.isActive { $0.phase = .saving } }
            } catch {
                await carrier.discard(transfer)
                // The Mac may have said why already (`.failed`), or the user cancelled.
                if Task.isCancelled || cancelledIDs.contains(id) { update(id) { if $0.isActive { $0.phase = .cancelled } } }
                else { fail(id, "The file stopped halfway. Try again.") }
            }
            tasks[id] = nil
            endBackgroundIfIdle()
        }
    }

    // MARK: Transfers

    func cancel(_ id: UUID, model: PocketModel) {
        cancelledIDs.insert(id)
        tasks.removeValue(forKey: id)?.cancel()
        update(id) { $0.phase = .cancelled }
        if let link = model.pocketLink { Task { _ = try? await link.send(.command(.files(.cancel(transfer: id)))) } }
        endBackgroundIfIdle()
    }

    func clearFinished() {
        transfers.removeAll { !$0.isActive }
    }

    private func update(_ id: UUID, _ change: (inout Transfer) -> Void) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        change(&transfers[index])
    }

    /// Only a transfer still under way fails: one cancelled or already
    /// failed keeps the words it has.
    private func fail(_ id: UUID, _ line: String) {
        tasks[id] = nil
        defer { endBackgroundIfIdle() }
        guard transfers.first(where: { $0.id == id })?.isActive == true else { return }
        update(id) { $0.phase = .failed(line) }
        Haptics.warning()
    }

    // MARK: Demo

    /// `PocketDemo`: a transfer that moves at a believable pace, then lands.
    private func demoDownload(_ entry: PocketFileEntry, id: UUID) {
        tasks[id] = Task {
            let size = entry.size ?? 1
            await demoMove(id, size: size)
            guard !Task.isCancelled else { return }
            let partial = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
            try? PocketDemo.contents(of: entry).write(to: partial)
            let target = Self.place(partial, named: entry.name)
            update(id) { $0.moved = size; $0.phase = .done(target) }
            Haptics.success()
            tasks[id] = nil
        }
    }

    private func demoUpload(_ file: URL, id: UUID, temporary: Bool) {
        tasks[id] = Task {
            defer { if temporary { try? FileManager.default.removeItem(at: file) } }
            let size = transfers.first { $0.id == id }?.size ?? 1
            await demoMove(id, size: size)
            guard !Task.isCancelled else { return }
            update(id) { $0.phase = .saving }
            try? await Task.sleep(for: .milliseconds(500))
            update(id) { $0.phase = .done(nil) }
            Haptics.success()
            tasks[id] = nil
        }
    }

    /// About two seconds whatever the size, in steps like real pieces.
    private func demoMove(_ id: UUID, size: Int64) async {
        try? await Task.sleep(for: .milliseconds(350))
        update(id) { $0.phase = .moving }
        let steps = 24
        for step in 1...steps {
            try? await Task.sleep(for: .milliseconds(90))
            if Task.isCancelled { return }
            let eased = 1 - pow(1 - Double(step) / Double(steps), 1.6)
            update(id) { $0.moved = Int64(Double(size) * eased) }
        }
    }

    /// A transfer under way keeps going a little after the app leaves.
    private func beginBackground() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "Pocket Files") { [weak self] in
            MainActor.assumeIsolated { self?.endBackground() }
        }
    }

    private func endBackgroundIfIdle() {
        if !transfers.contains(where: \.isActive) { endBackground() }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}
