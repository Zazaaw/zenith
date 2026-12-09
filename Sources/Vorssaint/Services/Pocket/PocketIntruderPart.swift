// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import ImageIO

/// Zenith fork: the wrong-password photo on Pocket. The latest record from
/// PocketIntruderWatcher goes in the state for a day, its photo in its own
/// sealed box (`intruderBoxID`), written once per photo. Nothing goes when
/// the person turned sending to the phone off.
final class PocketIntruderPart: PocketPart {
    private var context: PocketPartContext?
    private var observer: NSObjectProtocol?
    private var sentHash: String?

    /// How long the phone keeps showing it.
    static let shownFor: TimeInterval = 24 * 3600

    func start(_ context: PocketPartContext) {
        self.context = context
        observer = NotificationCenter.default.addObserver(forName: PocketIntruderWatcher.changed, object: nil,
                                                          queue: .main) { [weak self] _ in self?.changed() }
        changed()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        context = nil
    }

    func fill(_ state: inout PocketMacState) {
        state.intruder = Self.note(PocketIntruderWatcher.shared.record, settings: PocketIntruderSettings.current(), now: Date())
    }

    /// What the phone may see of `record`.
    static func note(_ record: PocketIntruderRecord?, settings: PocketIntruderSettings, now: Date) -> PocketIntruder? {
        guard settings.enabled, settings.sendToPhone, let record,
              now.timeIntervalSince(record.at) < shownFor else { return nil }
        return PocketIntruder(at: record.at, attempts: record.attempts, photoHash: record.hash)
    }

    private func changed() {
        guard let context else { return }
        let settings = PocketIntruderSettings.current()
        if settings.enabled, settings.sendToPhone, let hash = PocketIntruderWatcher.shared.record?.hash,
           hash != sentHash, let jpeg = PocketIntruderWatcher.shared.photoData(),
           let small = PocketIntruderPart.shrink(jpeg) {
            sentHash = hash
            let link = context.link
            let box = context.pairing.intruderBoxID
            let part = PocketWeak(self)
            Task {
                let ok = (try? await link.putBox(box, PocketWallpaper(jpeg: small))) != nil
                DispatchQueue.main.async {
                    guard let self = part.value else { return }
                    if !ok { self.sentHash = nil }
                    self.context?.changed()
                }
            }
        } else {
            context.changed()
        }
    }

    /// The photo at most 720 px on its longer side, so its box stays well
    /// under the relay's limit (see `PocketDrop.maxBytes`).
    static func shrink(_ jpeg: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 720,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        guard CGImageDestinationFinalize(destination), out.length <= PocketDrop.maxBytes else { return nil }
        return out as Data
    }
}
