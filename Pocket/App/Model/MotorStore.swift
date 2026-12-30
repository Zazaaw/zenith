// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreImage
import Observation
import PocketKit
import UIKit
import Vision

/// The motorbike's notes and its picture, on this iPhone only.
@MainActor
@Observable
final class MotorStore {
    static let shared = MotorStore()

    private(set) var motor: PocketMotor
    /// The bike cut out of its background.
    private(set) var picture: UIImage?

    private static var file: URL { URL.applicationSupportDirectory.appending(path: "motor.json") }
    private static var art: URL { URL.applicationSupportDirectory.appending(path: "motor.png") }

    private init() {
        motor = PocketDemo.isOn ? PocketDemo.motor(now: Date()) : (try? JSONDecoder().decode(PocketMotor.self, from: Data(contentsOf: Self.file))) ?? PocketMotor()
        picture = PocketDemo.isOn ? PocketDemo.motorPicture : UIImage(contentsOfFile: Self.art.path(percentEncoded: false))
    }

    func change(_ edit: (inout PocketMotor) -> Void) {
        edit(&motor)
        guard !PocketDemo.isOn else { return }
        plan()
        guard let data = try? JSONEncoder().encode(motor) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Hands iOS the reminders again; the days move with every reading.
    func plan() { PocketNotices.shared.plan("motor", motor.nudges(now: Date())) }

    /// Takes the bike out of its photo. False when nothing stands out in it.
    func use(_ photo: Data) async -> Bool {
        guard let png = await Self.cut(photo), let image = UIImage(data: png) else { return false }
        picture = image
        guard !PocketDemo.isOn else { return true }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? png.write(to: Self.art, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    nonisolated private static func cut(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            guard var photo = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
            let most = max(photo.extent.width, photo.extent.height)
            if most > 2400 { photo = photo.transformed(by: .init(scaleX: 2400 / most, y: 2400 / most)) }
            let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(ciImage: photo)
            guard (try? handler.perform([request])) != nil, let found = request.results?.first,
                  let buffer = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: true) else { return nil }
            let cut = CIImage(cvPixelBuffer: buffer), scale = min(1, 1200 / max(cut.extent.width, cut.extent.height))
            guard let image = CIContext().createCGImage(cut.transformed(by: .init(scaleX: scale, y: scale)), from: cut.extent.applying(.init(scaleX: scale, y: scale))) else { return nil }
            return UIImage(cgImage: image).pngData()
        }.value
    }
}
