// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import PocketKit
import UIKit

/// Pocket Camera's own gallery: every shot keeps the photo as the camera
/// took it, so its look can be changed or edited later, beside the photo
/// as developed and a small picture for the grid. One folder per shot in
/// Application Support › Camera › Shots.
@MainActor
@Observable
final class ShotLibrary {
    static let shared = ShotLibrary()

    struct Shot: Codable, Identifiable, Hashable, Sendable {
        /// Also its name on the Mac: "Pocket 20261224-015733".
        var id: String
        var date: Date
        /// The look as it was used (edits included), so it develops the same even if the look goes.
        var look: PocketCameraLook
        var extras: Darkroom.Extras
        var info: ShotInfo?
        var hasRaw: Bool
        var edited = false
        /// GPT's name for it, asked from the gallery: also the shared file's name.
        var title: String?
        /// GPT's line about it.
        var caption: String?
    }

    private(set) var shots: [Shot] = []
    private var thumbnails: [String: UIImage] = [:]

    private init() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        shots = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("shot.json")) else { return nil }
            return try? JSONDecoder().decode(Shot.self, from: data)
        }
        .sorted { $0.date > $1.date }
    }

    nonisolated static var root: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Camera/Shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    nonisolated static func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    nonisolated static func original(_ id: String) -> URL { folder(id).appendingPathComponent("original") }
    nonisolated static func photo(_ id: String) -> URL { folder(id).appendingPathComponent("photo.jpg") }
    nonisolated private static func thumb(_ id: String) -> URL { folder(id).appendingPathComponent("thumb.jpg") }
    nonisolated private static func meta(_ id: String) -> URL { folder(id).appendingPathComponent("shot.json") }
    /// A copy of the photo under its title, so a share carries that name.
    nonisolated private static func named(_ shot: Shot) -> URL? {
        guard let title = shot.title, !title.isEmpty else { return nil }
        return folder(shot.id).appendingPathComponent("named", isDirectory: true).appendingPathComponent(title + ".jpg")
    }

    /// What Share sends: the photo under its title when it has one.
    func shareURL(_ shot: Shot) -> URL {
        if let named = Self.named(shot), FileManager.default.fileExists(atPath: named.path) { return named }
        return Self.photo(shot.id)
    }

    nonisolated private static func writeNamed(_ shot: Shot) {
        let fm = FileManager.default
        let folder = folder(shot.id).appendingPathComponent("named", isDirectory: true)
        try? fm.removeItem(at: folder)
        guard let named = named(shot) else { return }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.copyItem(at: photo(shot.id), to: named)
    }

    /// Keeps GPT's title and caption for a shot.
    func describe(_ shot: Shot, title: String?, caption: String?) async {
        guard var updated = shots.first(where: { $0.id == shot.id }) else { return }
        updated.title = title
        updated.caption = caption
        let saved = updated
        await Task.detached(priority: .userInitiated) {
            try? JSONEncoder().encode(saved).write(to: Self.meta(saved.id), options: .atomic)
            Self.writeNamed(saved)
        }.value
        if let index = shots.firstIndex(where: { $0.id == saved.id }) { shots[index] = saved }
    }

    /// Keeps a new shot; the original and the developed photo are written off the main thread.
    func add(_ shot: Shot, original: Data, photo: Data) async {
        let thumb = await Task.detached(priority: .utility) { () -> Data? in
            try? FileManager.default.createDirectory(at: Self.folder(shot.id), withIntermediateDirectories: true)
            try? original.write(to: Self.original(shot.id), options: .atomic)
            try? photo.write(to: Self.photo(shot.id), options: .atomic)
            let small = UIImage(data: photo)?.preparingThumbnail(of: CGSize(width: 360, height: 360))?.jpegData(compressionQuality: 0.8)
            try? small?.write(to: Self.thumb(shot.id), options: .atomic)
            try? JSONEncoder().encode(shot).write(to: Self.meta(shot.id), options: .atomic)
            return small
        }.value
        if let thumb, let image = UIImage(data: thumb) { thumbnails[shot.id] = image }
        shots.removeAll { $0.id == shot.id }
        shots.insert(shot, at: 0)
    }

    /// A shot developed again (another look, or edited): the new photo replaces the old.
    func replace(_ shot: Shot, photo: Data) async {
        var updated = shot
        updated.edited = true
        // A caption asked while the editor was open stays.
        if let current = shots.first(where: { $0.id == shot.id }) {
            updated.title = current.title
            updated.caption = current.caption
        }
        let saved = updated
        let thumb = await Task.detached(priority: .userInitiated) { () -> Data? in
            try? photo.write(to: Self.photo(saved.id), options: .atomic)
            let small = UIImage(data: photo)?.preparingThumbnail(of: CGSize(width: 360, height: 360))?.jpegData(compressionQuality: 0.8)
            try? small?.write(to: Self.thumb(saved.id), options: .atomic)
            try? JSONEncoder().encode(saved).write(to: Self.meta(saved.id), options: .atomic)
            Self.writeNamed(saved)
            return small
        }.value
        if let thumb, let image = UIImage(data: thumb) { thumbnails[saved.id] = image }
        if let index = shots.firstIndex(where: { $0.id == saved.id }) { shots[index] = saved }
    }

    func delete(_ shot: Shot) {
        shots.removeAll { $0.id == shot.id }
        thumbnails[shot.id] = nil
        try? FileManager.default.removeItem(at: Self.folder(shot.id))
    }

    func thumbnail(_ shot: Shot) -> UIImage? {
        if let cached = thumbnails[shot.id] { return cached }
        let image = UIImage(contentsOfFile: Self.thumb(shot.id).path)
        thumbnails[shot.id] = image
        return image
    }

    func originalData(_ shot: Shot) -> Data? { try? Data(contentsOf: Self.original(shot.id), options: .mappedIfSafe) }
}
