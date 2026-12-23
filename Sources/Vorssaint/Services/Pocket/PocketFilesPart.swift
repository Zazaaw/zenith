// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Zenith fork: Pocket Files. The phone browses the Mac's folders, searches
/// them through Spotlight, sees Quick Look previews, and carries files both
/// ways through the relay's Storage bucket (PocketFileCarrier): sealed 8 MB
/// pieces, each deleted by the side that reads it. Off until the person turns
/// it on; no folder is off limits once it is (the person asked for that),
/// but hidden files stay hidden unless shown on purpose. The island says
/// when a file came in or went out.
final class PocketFilesPart: PocketPart {
    private var context: PocketPartContext?
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.files", qos: .userInitiated)
    /// Transfers under way, by transfer id.
    private var transfers: [UUID: Task<Void, Never>] = [:]
    private var cancelled: Set<UUID> = []
    private var sweep: Timer?
    private var spotlight: PocketFilesSpotlight?

    private var home: String { NSHomeDirectory() }

    func start(_ context: PocketPartContext) {
        self.context = context
        guard PocketFilesSettings.isEnabled() else { return }
        sweepStale()
        let timer = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.sweepStale() }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        sweep = timer
    }

    func stop() {
        transfers.values.forEach { $0.cancel() }
        transfers = [:]
        cancelled = []
        sweep?.invalidate(); sweep = nil
        spotlight?.stop(); spotlight = nil
        context = nil
    }

    func fill(_ state: inout PocketMacState) {}

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        guard case .files(let request) = command else { return false }
        // Zenith fork: a question for GPT needs the OpenAI key, not Files.
        if case .ask(let ask) = request {
            PocketAskAnswers.answer(ask) { [weak self] body in self?.answer(id, body) }
            return true
        }
        guard PocketFilesSettings.isEnabled() else {
            answer(id, .failed(PocketFilesText.off))
            return true
        }
        switch request {
        case .home: home(id)
        case .list(let path, let page): list(path, page: page, id: id)
        case .search(let query): search(query, id: id)
        case .thumbnails(let paths): thumbnails(Array(paths.prefix(PocketFiles.thumbnailBatch)), id: id)
        case .download(let path): download(path, id: id)
        case .deliver(let transfer, let folder): receive(transfer, into: folder, id: id)
        case .favorite(let path, let on):
            PocketFilesSettings.setFavorite(path, on: on)
            answer(id, .favorited(path: path, on: on))
        case .cancel(let transfer):
            cancelled.insert(transfer)
            transfers.removeValue(forKey: transfer)?.cancel()
        case .looks:
            let home = self.home
            queue.async { [weak self] in
                let shelf = PocketCameraPresets.shelf(home: home)
                DispatchQueue.main.async { self?.answer(id, .looks(shelf)) }
            }
        case .ask:
            break // answered above
        }
        return true
    }

    private func answer(_ id: UUID, _ body: PocketFilesReply.Body) {
        context?.send(.files(PocketFilesReply(request: id, body: body)))
    }

    // MARK: Browsing

    private func home(_ id: UUID) {
        let favorites = PocketFilesSettings.favorites()
        let inbox = PocketFilesSettings.inbox()
        let home = self.home
        recents { [weak self] recents in
            guard let self else { return }
            self.queue.async {
                let folders = favorites.compactMap { Self.entry(URL(fileURLWithPath: $0)) }.filter(\.folder)
                let body = PocketFilesReply.Body.home(PocketFilesHome(favorites: folders, recents: recents, inbox: inbox,
                                                                      home: home))
                DispatchQueue.main.async { self.answer(id, body) }
            }
        }
    }

    private func list(_ path: String, page: Int, id: UUID) {
        guard let path = PocketFilesRules.normalized(path) else { return answer(id, .failed(PocketFilesText.notFound)) }
        let hidden = PocketFilesSettings.showsHidden()
        let favorite = PocketFilesSettings.favorites().contains(path)
        queue.async { [weak self] in
            let body = Self.listing(path, page: page, hidden: hidden, favorite: favorite)
            DispatchQueue.main.async { self?.answer(id, body) }
        }
    }

    private static func listing(_ path: String, page: Int, hidden: Bool, favorite: Bool) -> PocketFilesReply.Body {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return .failed(PocketFilesText.notFound) }
        guard isFolder.boolValue else { return .failed(PocketFilesText.notFolder) }
        let options: FileManager.DirectoryEnumerationOptions = hidden ? [] : [.skipsHiddenFiles]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Self.keys,
                                                                       options: options) else {
            return .failed(PocketFilesText.unreadable)
        }
        let entries = PocketFilesRules.sorted(urls.compactMap { Self.entry($0) })
        let volume = (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        return .listing(PocketFolderListing(path: path, name: PocketFilesRules.displayName(path, volume: volume),
                                            parent: PocketFilesRules.parent(of: path),
                                            entries: PocketFilesRules.page(entries, page), page: max(0, page),
                                            total: entries.count, favorite: favorite))
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey,
                                                 .contentTypeKey, .localizedNameKey]

    /// An entry for `url`; a package (an app, a Keynote file) reads as a file.
    static func entry(_ url: URL) -> PocketFileEntry? {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
        let folder = values.isDirectory == true && values.isPackage != true
        return PocketFileEntry(path: url.path, name: url.lastPathComponent, folder: folder,
                               size: folder ? nil : values.fileSize.map(Int64.init),
                               modified: values.contentModificationDate, type: values.contentType?.identifier,
                               previewable: !folder && PocketFilesRules.previewable(values.contentType))
    }

    // MARK: Spotlight

    private func recents(_ done: @escaping ([PocketFileEntry]) -> Void) {
        let since = Date().addingTimeInterval(-14 * 86_400)
        let predicate = NSPredicate(format: "%K >= %@ AND %K != %@ AND %K != %@",
                                    "kMDItemLastUsedDate", since as NSDate,
                                    "kMDItemContentType", "public.folder",
                                    "kMDItemContentType", "com.apple.application-bundle")
        let home = self.home
        run(predicate, sortKey: "kMDItemLastUsedDate", limit: PocketFiles.recentLimit) { urls in
            done(urls.filter { PocketFilesRules.isPersonal($0.path, home: home) }.compactMap { Self.entry($0) })
        }
    }

    private func search(_ query: String, id: UUID) {
        guard let pattern = PocketFilesRules.namePattern(query) else { return answer(id, .failed(PocketFilesText.badSearch)) }
        let predicate = NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, pattern)
        let hidden = PocketFilesSettings.showsHidden(), home = self.home
        run(predicate, sortKey: "kMDItemLastUsedDate", limit: PocketFiles.searchLimit) { [weak self] urls in
            let entries = urls.filter { hidden || PocketFilesRules.isPersonal($0.path, home: home) }.compactMap { Self.entry($0) }
            self?.answer(id, .results(query: query, entries))
        }
    }

    private func run(_ predicate: NSPredicate, sortKey: String, limit: Int, done: @escaping ([URL]) -> Void) {
        spotlight?.stop()
        let query = PocketFilesSpotlight(predicate: predicate, sortKey: sortKey, limit: limit)
        spotlight = query
        query.start { [weak self, weak query] urls in
            if let query, self?.spotlight === query { self?.spotlight = nil }
            done(urls)
        }
    }

    // MARK: Previews

    private func thumbnails(_ paths: [String], id: UUID) {
        let urls = paths.compactMap(PocketFilesRules.normalized).map { URL(fileURLWithPath: $0) }
        let part = PocketWeak(self)
        Task.detached(priority: .userInitiated) {
            var out: [PocketFileThumbnail] = []
            for url in urls {
                if let jpeg = await Self.thumbnail(url) { out.append(PocketFileThumbnail(path: url.path, jpeg: jpeg)) }
            }
            let thumbnails = out
            DispatchQueue.main.async { part.value?.answer(id, .thumbnails(thumbnails)) }
        }
    }

    private static func thumbnail(_ url: URL) async -> Data? {
        let side = CGFloat(PocketFiles.thumbnailPixels)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 1,
                                                   representationTypes: .thumbnail)
        guard let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage else {
            return nil
        }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6])
    }

    // MARK: Mac → phone

    private func download(_ path: String, id: UUID) {
        guard let context, let path = PocketFilesRules.normalized(path) else { return answer(id, .failed(PocketFilesText.notFound)) }
        guard transfers.count < 3 else { return answer(id, .failed(PocketFilesText.busy)) }
        let carrier = PocketFileCarrier(pairing: context.pairing)
        let transferID = UUID()
        let part = PocketWeak(self)
        transfers[transferID] = Task.detached(priority: .userInitiated) {
            let prepared = Self.prepare(path)
            guard case .success(let file) = prepared else {
                if case .failure(let line) = prepared { DispatchQueue.main.async { part.value?.finish(transferID, id: id, .failed(line.text)) } }
                return
            }
            let transfer = PocketFileTransfer(id: transferID, name: file.name, size: file.size, type: file.type)
            DispatchQueue.main.async { part.value?.answer(id, .sending(transfer)) }
            defer { if file.temporary { try? FileManager.default.removeItem(at: file.url) } }
            do {
                try await carrier.send(file.url, as: transfer, cancelled: { Task.isCancelled })
                DispatchQueue.main.async {
                    part.value?.finish(transferID, id: id, nil)
                    ZenithNoticeCenter.shared.pocketFile(key: transferID.uuidString, title: PocketFilesText.sentTitle(file.name),
                                                         subtitle: ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file),
                                                         symbol: "iphone.and.arrow.forward", reveal: nil)
                }
            } catch {
                await carrier.discard(transfer)
                let stopped = error as? PocketCarryError == .cancelled
                DispatchQueue.main.async { part.value?.finish(transferID, id: id, stopped ? nil : .failed(PocketFilesText.interrupted)) }
            }
        }
    }

    private struct Prepared {
        let url: URL
        let name: String
        let size: Int64
        let type: String?
        let temporary: Bool
    }

    private struct Line: Error { let text: String }

    /// The file as it travels: itself, or a folder or package zipped by ditto
    /// into a private temporary folder.
    private static func prepare(_ path: String) -> Result<Prepared, Line> {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey, .isReadableKey]) else {
            return .failure(Line(text: PocketFilesText.notFound))
        }
        guard values.isReadable != false else { return .failure(Line(text: PocketFilesText.unreadable)) }
        if values.isDirectory == true {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PocketFiles-" + UUID().uuidString)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let zip = folder.appendingPathComponent(PocketFilesRules.zipName(url.lastPathComponent))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, zip.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return .failure(Line(text: PocketFilesText.couldNotZip)) }
            process.waitUntilExit()
            let size = (try? zip.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
            guard process.terminationStatus == 0, let size else {
                try? FileManager.default.removeItem(at: folder)
                return .failure(Line(text: PocketFilesText.couldNotZip))
            }
            guard size <= PocketFiles.maxBytes else {
                try? FileManager.default.removeItem(at: folder)
                return .failure(Line(text: PocketFilesText.tooBig))
            }
            return .success(Prepared(url: zip, name: zip.lastPathComponent, size: size, type: UTType.zip.identifier,
                                     temporary: true))
        }
        let size = Int64(values.fileSize ?? 0)
        guard size <= PocketFiles.maxBytes else { return .failure(Line(text: PocketFilesText.tooBig)) }
        guard FileManager.default.isReadableFile(atPath: path) else { return .failure(Line(text: PocketFilesText.unreadable)) }
        return .success(Prepared(url: url, name: url.lastPathComponent, size: size, type: values.contentType?.identifier,
                                 temporary: false))
    }

    // MARK: Phone → Mac

    private func receive(_ transfer: PocketFileTransfer, into folder: String?, id: UUID) {
        guard let context else { return }
        let carrier = PocketFileCarrier(pairing: context.pairing)
        guard transfer.isValid, transfers[transfer.id] == nil else {
            Task { await carrier.discard(transfer) }
            return answer(id, .failed(PocketFilesText.badTransfer))
        }
        let inbox = PocketFilesSettings.inbox()
        let destination = folder.flatMap(PocketFilesRules.normalized) ?? inbox
        if destination == inbox { try? FileManager.default.createDirectory(atPath: inbox, withIntermediateDirectories: true) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destination, isDirectory: &isFolder), isFolder.boolValue else {
            Task { await carrier.discard(transfer) }
            return answer(id, .failed(PocketFilesText.noFolder))
        }
        let home = self.home
        let part = PocketWeak(self)
        transfers[transfer.id] = Task.detached(priority: .userInitiated) {
            let folderURL = URL(fileURLWithPath: destination, isDirectory: true)
            let partial = folderURL.appendingPathComponent(".pocket-\(transfer.id.uuidString.lowercased()).part")
            do {
                try await carrier.receive(transfer, into: partial, cancelled: { Task.isCancelled })
                guard let saved = Self.place(partial, named: PocketFiles.safeName(transfer.name), in: folderURL) else {
                    try? FileManager.default.removeItem(at: partial)
                    DispatchQueue.main.async { part.value?.finish(transfer.id, id: id, .failed(PocketFilesText.couldNotSave)) }
                    return
                }
                DispatchQueue.main.async {
                    part.value?.finish(transfer.id, id: id, .saved(transfer: transfer.id, name: saved.lastPathComponent,
                                                                  folder: destination))
                    ZenithNoticeCenter.shared.pocketFile(key: transfer.id.uuidString,
                                                         title: PocketFilesText.savedTitle(saved.lastPathComponent),
                                                         subtitle: PocketFilesText.savedSubtitle(destination, home: home),
                                                         symbol: "iphone.and.arrow.right.inward", reveal: saved)
                }
            } catch {
                try? FileManager.default.removeItem(at: partial)
                await carrier.discard(transfer)
                let stopped = error as? PocketCarryError == .cancelled
                DispatchQueue.main.async { part.value?.finish(transfer.id, id: id, stopped ? nil : .failed(PocketFilesText.interrupted)) }
            }
        }
    }

    /// Moves the finished file to a free name; never replaces a file.
    private static func place(_ partial: URL, named name: String, in folder: URL) -> URL? {
        let manager = FileManager.default
        for _ in 0..<3 {
            guard let free = PocketFiles.available(name, exists: {
                manager.fileExists(atPath: folder.appendingPathComponent($0).path)
            }) else { return nil }
            let target = folder.appendingPathComponent(free)
            do {
                try manager.moveItem(at: partial, to: target)
                return target
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                return nil
            }
        }
        return nil
    }

    private func finish(_ transfer: UUID, id: UUID, _ body: PocketFilesReply.Body?) {
        transfers[transfer] = nil
        let wasCancelled = cancelled.remove(transfer) != nil
        if let body, !wasCancelled { answer(id, body) }
    }

    private func sweepStale() {
        guard let context else { return }
        let carrier = PocketFileCarrier(pairing: context.pairing)
        Task.detached(priority: .utility) { await carrier.sweep() }
    }
}

// MARK: - Spotlight

/// One Spotlight query over the home folder, run once and stopped, giving
/// up after a few seconds so a busy index never leaves the phone waiting.
final class PocketFilesSpotlight: NSObject {
    private let query = NSMetadataQuery()
    private let limit: Int
    private var done: (([URL]) -> Void)?
    private var timeout: DispatchWorkItem?

    init(predicate: NSPredicate, sortKey: String, limit: Int) {
        self.limit = limit
        super.init()
        query.predicate = predicate
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: sortKey, ascending: false)]
    }

    func start(_ done: @escaping ([URL]) -> Void) {
        self.done = done
        NotificationCenter.default.addObserver(self, selector: #selector(gathered), name: .NSMetadataQueryDidFinishGathering,
                                               object: query)
        let work = DispatchWorkItem { [weak self] in self?.gathered() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        if !query.start() { gathered() }
    }

    func stop() {
        timeout?.cancel()
        NotificationCenter.default.removeObserver(self)
        query.stop()
        done = nil
    }

    @objc private func gathered() {
        guard let done else { return }
        query.disableUpdates()
        var urls: [URL] = []
        for index in 0..<min(query.resultCount, limit * 2) where urls.count < limit {
            if let item = query.result(at: index) as? NSMetadataItem,
               let path = item.value(forAttribute: NSMetadataItemPathKey) as? String {
                urls.append(URL(fileURLWithPath: path))
            }
        }
        stop()
        done(urls)
    }
}
