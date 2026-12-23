// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreImage
import Observation
import Photos
import PocketKit
import UIKit

/// Pocket Camera: the looks (its own and Lightroom's), the one in use,
/// grain, date stamp and frame, RAW, and shooting: every shot is developed
/// on the phone and sent to the Mac (Pictures › Pocket Camera), and kept in
/// Photos too unless that's turned off.
@MainActor
@Observable
final class CameraModel {
    static let shared = CameraModel()

    enum Status: Equatable { case idle, starting, running, denied, unavailable }

    let engine = CameraEngine()
    private(set) var status = Status.idle
    private(set) var zooms: [CGFloat] = [1]
    private(set) var factors: [CGFloat] = [1]
    private(set) var zoom: CGFloat = 1
    private(set) var rawAvailable = false
    private(set) var flashAvailable = false
    var flash = false

    private(set) var looks: [PocketCameraLook]
    private(set) var lookID: String
    private(set) var extras: Darkroom.Extras
    private(set) var raw: Bool
    private(set) var keepInPhotos: Bool
    /// Small pictures of the current view through each look, by look id.
    private(set) var thumbnails: [String: UIImage] = [:]
    private(set) var lastShot: UIImage?
    /// Shots on their way through the darkroom.
    private(set) var developing = 0
    /// The shutter's blink.
    private(set) var blink = 0

    /// What the Mac offers: its Lightroom presets (read) and the shots folder.
    private(set) var macLooks: [PocketCameraLook]?
    private(set) var shotsFolder: String?
    private(set) var askingMac = false

    private let defaults = UserDefaults.standard
    private var thumbnailTask: Task<Void, Never>?

    private init() {
        let saved = Self.loadImported()
        imported = saved
        looks = PocketCameraLook.builtIn + saved
        lookID = defaults.string(forKey: Keys.look) ?? PocketCameraLook.natural.id
        extras = Darkroom.Extras(grain: defaults.object(forKey: Keys.grain) as? Bool ?? true,
                                 date: defaults.bool(forKey: Keys.date), frame: defaults.bool(forKey: Keys.frame))
        raw = defaults.bool(forKey: Keys.raw)
        keepInPhotos = defaults.object(forKey: Keys.photos) as? Bool ?? true
        if !looks.contains(where: { $0.id == lookID }) { lookID = PocketCameraLook.natural.id }
    }

    private var imported: [PocketCameraLook]

    private enum Keys {
        static let look = "camera.look", grain = "camera.grain", date = "camera.date", frame = "camera.frame"
        static let raw = "camera.raw", photos = "camera.photos"
    }

    var look: PocketCameraLook { looks.first { $0.id == lookID } ?? .natural }

    // MARK: Running

    func start() {
        guard status != .running, status != .starting else { return }
        status = .starting
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        engine.start { result in
            Task { @MainActor in CameraModel.shared.started(result) }
        }
        thumbnailTask?.cancel()
        thumbnailTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.2))
                await self?.refreshThumbnails()
            }
        }
    }

    func stop() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        engine.stop()
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        if status == .running || status == .starting { status = .idle }
    }

    private func started(_ result: Result<CameraEngine.Setup, CameraEngine.Failure>) {
        switch result {
        case .success(let setup):
            zooms = setup.zooms
            factors = setup.factors
            zoom = setup.zooms.contains(1) ? 1 : setup.zooms.first ?? 1
            rawAvailable = setup.raw
            flashAvailable = setup.flash
            status = .running
        case .failure(.denied): status = .denied
        case .failure(.noCamera): status = .unavailable
        }
    }

    func setZoom(_ value: CGFloat) {
        guard let index = zooms.firstIndex(of: value) else { return }
        zoom = value
        engine.zoom(to: factors[index])
        Haptics.select()
    }

    private func refreshThumbnails() async {
        guard status == .running, let frame = engine.frame else { return }
        let looks = self.looks
        let pictures = await Task.detached(priority: .utility) {
            var made: [String: UIImage] = [:]
            for look in looks { made[look.id] = Darkroom.shared.thumbnail(frame, look: look, side: 132) }
            return made
        }.value
        thumbnails = pictures
    }

    // MARK: Choosing

    func choose(_ look: PocketCameraLook) {
        guard look.id != lookID else { return }
        lookID = look.id
        defaults.set(look.id, forKey: Keys.look)
        Haptics.select()
    }

    /// The next or previous look, for a swipe across the preview.
    func step(_ by: Int) {
        guard let index = looks.firstIndex(where: { $0.id == lookID }) else { return }
        let next = index + by
        guard looks.indices.contains(next) else { return }
        choose(looks[next])
    }

    func setExtras(_ change: (inout Darkroom.Extras) -> Void) {
        change(&extras)
        defaults.set(extras.grain, forKey: Keys.grain)
        defaults.set(extras.date, forKey: Keys.date)
        defaults.set(extras.frame, forKey: Keys.frame)
        Haptics.select()
    }

    func setRaw(_ on: Bool) {
        raw = on && rawAvailable
        defaults.set(raw, forKey: Keys.raw)
    }

    func setKeepInPhotos(_ on: Bool) {
        keepInPhotos = on
        defaults.set(on, forKey: Keys.photos)
    }

    // MARK: Looks from Lightroom

    /// Asks the Mac for its Lightroom presets (and where shots go).
    func askMac(_ model: PocketModel) async {
        askingMac = true
        defer { askingMac = false }
        guard case .looks(let shelf)? = await FilesStore.shared.ask(.looks, model: model) else {
            if macLooks == nil { macLooks = [] }
            return
        }
        shotsFolder = shelf.shots
        macLooks = shelf.presets.compactMap { file in
            PocketCameraLook.lightroom(file.data, fallbackName: (file.name as NSString).deletingPathExtension)
        }
    }

    /// A look from a file on the phone: a preset (.xmp, or a .dng from
    /// Lightroom, which carries its profile too), or a .cube LUT.
    func read(file url: URL) -> PocketCameraLook? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "cube" { return PocketCameraLook.lut(data, fallbackName: name) }
        return PocketCameraLook.lightroom(data, fallbackName: name)
    }

    func isAdded(_ look: PocketCameraLook) -> Bool { looks.contains { $0.id == look.id } }

    func add(_ look: PocketCameraLook) {
        imported.removeAll { $0.id == look.id }
        imported.append(look)
        saveImported()
        choose(look)
    }

    func remove(_ look: PocketCameraLook) {
        imported.removeAll { $0.id == look.id }
        saveImported()
        if lookID == look.id { choose(.natural) }
    }

    var importedLooks: [PocketCameraLook] { imported }

    private static var importedFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Camera", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("looks.json")
    }

    private static func loadImported() -> [PocketCameraLook] {
        guard let data = try? Data(contentsOf: importedFile) else { return [] }
        return (try? JSONDecoder().decode([PocketCameraLook].self, from: data)) ?? []
    }

    private func saveImported() {
        looks = PocketCameraLook.builtIn + imported
        if let data = try? JSONEncoder().encode(imported) { try? data.write(to: Self.importedFile, options: .atomic) }
    }

    // MARK: Shooting

    /// The rotation for a photo, from the way the phone is held.
    private var angle: CGFloat {
        switch UIDevice.current.orientation {
        case .landscapeLeft: 0
        case .landscapeRight: 180
        case .portraitUpsideDown: 270
        default: 90
        }
    }

    func shoot(_ model: PocketModel) {
        guard status == .running else { return }
        Haptics.press()
        blink += 1
        developing += 1
        let look = self.look, extras = self.extras, raw = self.raw && rawAvailable
        engine.capture(flash: flash && flashAvailable, raw: raw, angle: angle) { captured in
            Task { @MainActor in await CameraModel.shared.develop(captured, look: look, extras: extras, model: model) }
        }
    }

    private func develop(_ captured: CameraEngine.Captured?, look: PocketCameraLook, extras: Darkroom.Extras,
                         model: PocketModel) async {
        defer { developing -= 1 }
        guard let captured else { return model.show("The camera couldn't take that one. Try again.", ok: false) }
        let date = Date()
        let jpeg = await Task.detached(priority: .userInitiated) {
            Darkroom.shared.finish(captured.processed, look: look, extras: extras, at: date)
        }.value
        guard let jpeg else { return model.show("Pocket couldn't develop that shot.", ok: false) }
        lastShot = UIImage(data: jpeg).flatMap { $0.preparingThumbnail(of: CGSize(width: 160, height: 160)) }
        let name = Self.name(date)
        let kept = keepInPhotos ? await Self.saveToPhotos(jpeg) : false
        if shotsFolder == nil { await askMac(model) }
        // In Photos already: the copy here is only for the trip. Otherwise it stays in Files › Pocket › Shots.
        if let file = Self.write(jpeg, name: name + ".jpg") {
            FilesStore.shared.upload(file, name: name + ".jpg", to: shotsFolder, temporary: kept, model: model)
        }
        if let rawData = captured.raw, let file = Self.write(rawData, name: name + ".dng") {
            FilesStore.shared.upload(file, name: name + ".dng", to: shotsFolder, temporary: false, model: model)
        }
    }

    private static func name(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return "Pocket " + format.string(from: date)
    }

    private static func write(_ data: Data, name: String) -> URL? {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        return (try? data.write(to: file, options: .atomic)) == nil ? nil : file
    }

    /// Photos runs the change and its answer on its own queue, so none of
    /// this may belong to the main actor.
    nonisolated private static func saveToPhotos(_ jpeg: Data) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: jpeg, options: nil)
            }
            return true
        } catch {
            return false
        }
    }
}
