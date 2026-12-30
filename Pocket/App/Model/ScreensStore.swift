// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Observation
import Photos
import PocketKit
import UIKit
import Vision

/// Every screenshot on this iPhone and what it says. It's read here, kept
/// here (out of backups), and sent nowhere.
@MainActor
@Observable
final class ScreensStore {
    static let shared = ScreensStore()
    enum Access { case unasked, no, some, all }

    private(set) var access = Access.unasked
    /// Those read so far, newest first.
    private(set) var screens: [PocketScreen] = []
    /// All of them, read or not.
    private(set) var total = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var loaded = false
    /// Not to be had this launch: only in iCloud while on mobile data.
    private(set) var skipped: Set<String> = []

    private static var url: URL { URL.applicationSupportDirectory.appending(path: "screens.json") }

    private init() {
        if PocketDemo.isOn { access = .all; screens = PocketDemo.screens(now: Date()); total = screens.count; loaded = true } else { Task { await open() } }
    }

    private(set) var isReading = false

    /// What was read before, for the Shelf's line too.
    private func open() async {
        guard !loaded else { return }
        let before = await Self.load()
        guard !loaded else { return }
        screens = before; total = before.count; loaded = true
    }

    func ask() async {
        guard !PocketDemo.isOn else { return }
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        look()
    }

    /// Finds the new ones, lets go of the deleted ones, reads what isn't read yet.
    func look() {
        guard !PocketDemo.isOn else { return }
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: access = .all
        case .limited: access = .some
        case .notDetermined: access = .unasked
        default: access = .no
        }
        guard access == .all || access == .some, work == nil else { return }
        work = Task {
            await open()
            let all = await Self.list(), there = Set(all)
            total = all.count
            screens.removeAll { !there.contains($0.id) }
            let known = Set(screens.map(\.id)), new = all.filter { !known.contains($0) }
            if !new.isEmpty { isReading = true; await read(new); isReading = false }
            save()
            work = nil
        }
    }

    /// Two at a time, newest first.
    private func read(_ ids: [String]) async {
        skipped = []
        let path = await WifiAddress.path(), online = path.map { $0.status == .satisfied && !$0.isExpensive && !$0.isConstrained } ?? false
        await withTaskGroup(of: (String, PocketScreen?).self) { group in
            var left = ids.makeIterator(), read = 0
            func next() { if let id = left.next() { group.addTask(priority: .utility) { (id, await Self.read(id, online: online)) } } }
            next(); next()
            while let (id, screen) = await group.next() {
                if let screen {
                    let at = screens.firstIndex { $0.taken < screen.taken } ?? screens.endIndex
                    screens.insert(screen, at: at)
                    read += 1
                    if read % 40 == 0 { save() }
                } else { skipped.insert(id) }
                next()
            }
        }
    }

    func keep(_ ids: Set<String>) {
        for index in screens.indices where ids.contains(screens[index].id) { screens[index].kept = true }
        save()
    }

    /// iOS asks once more itself, and keeps them 30 days in Recently Deleted.
    func delete(_ ids: Set<String>) async -> Bool {
        if !PocketDemo.isOn {
            guard await Self.remove(ids) else { return false }
        }
        screens.removeAll { ids.contains($0.id) }
        total = max(screens.count, total - ids.count)
        save()
        return true
    }

    private func save() {
        guard !PocketDemo.isOn, loaded, let data = try? JSONEncoder().encode(screens) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        var url = Self.url
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: Away from the main thread

    nonisolated private static func load() async -> [PocketScreen] {
        await Task.detached {
            guard let data = try? Data(contentsOf: await url), let screens = try? JSONDecoder().decode([PocketScreen].self, from: data) else { return [] }
            return screens
        }.value
    }

    nonisolated private static func list() async -> [String] {
        await Task.detached {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let found = PHAsset.fetchAssets(with: .image, options: options)
            var ids: [String] = []
            found.enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
            return ids
        }.value
    }

    nonisolated private static func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    nonisolated private static func read(_ id: String, online: Bool) async -> PocketScreen? {
        await Task.detached(priority: .utility) { () -> PocketScreen? in
            autoreleasepool { () -> PocketScreen? in
            guard let asset = asset(id), let image = picture(asset, width: 1000, online: online)?.cgImage else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
            let lines = (request.results ?? []).compactMap { found -> PocketScreenLine? in
                guard let text = found.topCandidates(1).first?.string else { return nil }
                let box = found.boundingBox
                return PocketScreenLine(text, x: Int(box.minX * 1000), y: Int((1 - box.maxY) * 1000), w: Int(box.width * 1000), h: Int(box.height * 1000))
            }
            .sorted { ($0.y / 8, $0.x) < ($1.y / 8, $1.x) }
            var screen = PocketScreen(id: id, taken: asset.creationDate ?? Date(), lines: lines)
            // Marked with a heart in Photos: it stays.
            screen.kept = asset.isFavorite
            return screen
            }
        }.value
    }

    nonisolated private static func picture(_ asset: PHAsset, width: CGFloat, online: Bool) -> UIImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = online
        var image: UIImage?
        let size = CGSize(width: width, height: width * CGFloat(max(1, asset.pixelHeight)) / CGFloat(max(1, asset.pixelWidth)))
        PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { found, _ in image = found }
        return image
    }

    /// A picture of one, `width` pixels wide.
    nonisolated static func picture(_ id: String, width: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { asset(id).flatMap { picture($0, width: width, online: true) } }.value
    }

    /// The file as it was taken, somewhere it can be sent from.
    nonisolated static func file(_ id: String) async -> URL? {
        await Task.detached { () -> URL? in
            guard let asset = asset(id) else { return nil }
            let options = PHImageRequestOptions()
            options.isSynchronous = true; options.isNetworkAccessAllowed = true
            var data: Data?
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { found, _, _, _ in data = found }
            let name = "Screenshot \(PocketScreensPresentation.when(asset.creationDate ?? Date(), now: Date())) \(UUID().uuidString.prefix(4)).png"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            guard let data, (try? data.write(to: url)) != nil else { return nil }
            return url
        }.value
    }

    nonisolated private static func remove(_ ids: Set<String>) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil))
            }
            return true
        } catch { return false }
    }
}
