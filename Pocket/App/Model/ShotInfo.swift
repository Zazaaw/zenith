// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import ImageIO

/// What a shot was taken with, from its EXIF: the phone, the lens as a
/// 35 mm focal length, aperture, shutter and ISO. Shown in the gallery and
/// written on the photo when the info bar is on.
struct ShotInfo: Codable, Hashable, Sendable {
    var camera: String
    var lens: String?
    var focal: Int?
    var aperture: Double?
    /// Seconds.
    var shutter: Double?
    var iso: Int?

    init(camera: String, lens: String? = nil, focal: Int? = nil, aperture: Double? = nil, shutter: Double? = nil, iso: Int? = nil) {
        self.camera = camera
        self.lens = lens
        self.focal = focal
        self.aperture = aperture
        self.shutter = shutter
        self.iso = iso
    }

    /// Read from a photo's data (HEIC or JPEG); nil when it has no EXIF.
    init?(photo data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        guard !exif.isEmpty || !tiff.isEmpty else { return nil }
        camera = (tiff[kCGImagePropertyTIFFModel] as? String) ?? "iPhone"
        lens = exif[kCGImagePropertyExifLensModel] as? String
        focal = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.intValue
        aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
        shutter = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
        iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue
    }

    /// Which of the phone's cameras, from the lens name ("… back triple camera 1.57mm f/1.8").
    var lensName: String? {
        guard let lens = lens?.lowercased() else { return nil }
        if lens.contains("front") { return "Front" }
        guard let focal else { return nil }
        if focal < 20 { return "Ultra Wide" }
        if focal < 40 { return "Wide" }
        return "Telephoto"
    }

    var focalText: String? { focal.map { "\($0)mm" } }
    var apertureText: String? { aperture.map { "ƒ" + ($0 == $0.rounded() ? String(Int($0)) : String(format: "%.1f", $0)) } }
    var shutterText: String? {
        guard let shutter, shutter > 0 else { return nil }
        if shutter >= 1 { return String(format: shutter == shutter.rounded() ? "%.0fs" : "%.1fs", shutter) }
        return "1/\(Int((1 / shutter).rounded()))s"
    }
    var isoText: String? { iso.map { "ISO \($0)" } }

    /// "26mm  ƒ1.5  1/120s  ISO 64".
    var settings: String { [focalText, apertureText, shutterText, isoText].compactMap { $0 }.joined(separator: "  ") }
}
