// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreImage
import CoreImage.CIFilterBuiltins
import PocketKit
import UIKit
import Vision

/// Pocket Camera's darkroom: a look on an image (its colour table, made
/// once per look, then clarity, vignette and grain), and for a finished
/// shot the date stamp and the frame. The preview, the look strip and the
/// shot all go through here, so what's seen is what lands.
final class Darkroom: @unchecked Sendable {
    static let shared = Darkroom()

    struct Extras: Codable, Sendable, Hashable {
        var grain: Bool
        var date: Bool
        var frame: Bool
        var aspect: Aspect = .standard
        /// Portrait: the background blurred as at this f-number; nil for a plain photo.
        var aperture: Double?
        /// The info bar: phone, lens, aperture, shutter, ISO, date and look under the photo.
        var info = false
        /// How strongly the look is laid on, 0…2.
        var strength = 1.0
    }

    /// The shape of the picture, as the long side over the short.
    enum Aspect: String, CaseIterable, Codable, Sendable {
        case standard = "4:3", square = "1:1", wide = "16:9"

        /// Width over height, held upright.
        var upright: CGFloat {
            switch self {
            case .standard: 3 / 4
            case .square: 1
            case .wide: 9 / 16
            }
        }

        var next: Aspect { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }
    }

    // MARK: Portrait

    /// How far the background blurs at `aperture`, for a picture whose short side is `short`.
    static func blurRadius(aperture: Double, short: CGFloat) -> CGFloat {
        short * 0.022 * CGFloat(1.4 / max(1.4, aperture))
    }

    /// The background (where `people` is dark) blurred, the people kept sharp.
    func portrait(_ image: CIImage, people: CIImage, aperture: Double) -> CIImage {
        let extent = image.extent
        let short = min(extent.width, extent.height)
        let radius = Self.blurRadius(aperture: aperture, short: short)
        guard radius > 0.5 else { return image }
        // The mask, its edge softened, white where the blur goes.
        let background = people
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: short * 0.004])
            .cropped(to: extent)
            .applyingFilter("CIColorInvert")
        return image.clampedToExtent()
            .applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": background.clampedToExtent(),
                                                                kCIInputRadiusKey: radius])
            .cropped(to: extent)
    }

    /// The people in a finished shot, as a mask its size (best quality).
    func people(in image: CIImage) -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        guard (try? handler.perform([request])) != nil, let buffer = request.results?.first?.pixelBuffer else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer)
        return mask.transformed(by: CGAffineTransform(scaleX: image.extent.width / mask.extent.width,
                                                      y: image.extent.height / mask.extent.height))
            .transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
    }

    /// The middle of `image` in `aspect`, the long side kept (16:9 trims the short side, as the iPhone does).
    func crop(_ image: CIImage, to aspect: Aspect) -> CIImage {
        let extent = image.extent
        guard aspect != .standard else { return image }
        let long = max(extent.width, extent.height), short = min(extent.width, extent.height)
        let size: CGSize
        switch aspect {
        case .square: size = CGSize(width: short, height: short)
        case .wide:
            let trimmed = long * 9 / 16
            size = extent.width >= extent.height ? CGSize(width: long, height: trimmed) : CGSize(width: trimmed, height: long)
        case .standard: size = extent.size
        }
        let rect = CGRect(x: extent.midX - size.width / 2, y: extent.midY - size.height / 2, width: size.width, height: size.height).integral
        return image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var cubes: [Int: Data] = [:]
    private static let cubeSize = 33
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let noise: CIImage = CIFilter.randomGenerator().outputImage ?? CIImage.empty()

    private func cube(for look: PocketCameraLook, strength: Double) -> Data {
        var hasher = Hasher()
        hasher.combine(look)
        hasher.combine(strength)
        let key = hasher.finalize()
        if let cached = lock.withLock({ cubes[key] }) { return cached }
        let data = look.cube(size: Self.cubeSize, strength: strength).withUnsafeBufferPointer { Data(buffer: $0) }
        lock.withLock {
            if cubes.count > 64 { cubes.removeAll() }
            cubes[key] = data
        }
        return data
    }

    /// The look on `image`. Grain and clarity scale with the image's short
    /// side, so a small preview and the full shot look alike. `seed` moves
    /// the grain from frame to frame.
    func develop(_ image: CIImage, look: PocketCameraLook, grain: Bool, strength: Double = 1, seed: Int = 0) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite, extent.width > 1 else { return image }
        let short = min(extent.width, extent.height)
        var out = image
        if look.hasAdjustments, strength > 0 {
            let table = CIFilter.colorCubeWithColorSpace()
            table.inputImage = out
            table.cubeDimension = Float(Self.cubeSize)
            table.cubeData = cube(for: look, strength: strength)
            table.colorSpace = Self.sRGB
            out = table.outputImage ?? out
        }
        let clarity = (look.clarity + 0.5 * look.texture + 0.5 * look.dehaze) / 100
        if clarity != 0 {
            let sharpen = CIFilter.unsharpMask()
            sharpen.inputImage = out.clampedToExtent()
            sharpen.radius = Float(short * 0.012)
            sharpen.intensity = Float(clarity * 0.6)
            out = (sharpen.outputImage ?? out).cropped(to: extent)
        }
        if look.vignette != 0 {
            let vignette = CIFilter.vignetteEffect()
            vignette.inputImage = out
            vignette.center = CGPoint(x: extent.midX, y: extent.midY)
            vignette.radius = Float(hypot(extent.width, extent.height) / 2 * (0.45 + 0.5 * look.vignetteMidpoint / 100))
            vignette.intensity = Float(-look.vignette / 100)
            vignette.falloff = Float(0.3 + 0.6 * look.vignetteFeather / 100)
            out = vignette.outputImage ?? out
        }
        if grain {
            out = addGrain(to: out, amount: look.grain > 0 ? look.grain : 22, size: look.grainSize, short: short, seed: seed)
        }
        return out.cropped(to: extent)
    }

    private func addGrain(to image: CIImage, amount: Double, size: Double, short: CGFloat, seed: Int) -> CIImage {
        let extent = image.extent
        let scale = max(1, short / 1100 * (0.6 + size / 40))
        let shift = CGFloat((seed * 7919) % 4096)
        let grey = noise
            .transformed(by: CGAffineTransform(translationX: shift, y: shift * 0.61))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
        let strength = amount / 100 * 0.45
        let centred = grey.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0),
            "inputBiasVector": CIVector(x: 0.5 - strength / 2, y: 0.5 - strength / 2, z: 0.5 - strength / 2, w: 0),
        ]).cropped(to: extent)
        return centred.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image]).cropped(to: extent)
    }

    // MARK: A finished shot

    /// The photo the camera took, upright, through the look, with the date
    /// stamp, frame and info bar when on; a JPEG, or nil if it can't be read.
    func finish(_ data: Data, look: PocketCameraLook, extras: Extras, at date: Date, info: ShotInfo? = nil) -> Data? {
        guard let image = upright(data) else { return nil }
        let out = finish(crop(image, to: extras.aspect), look: look, extras: extras, at: date, info: info)
        return context.jpegRepresentation(of: out, colorSpace: Self.sRGB,
                                          options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92])
    }

    /// A photo's data as an image the right way up, from (0, 0).
    func upright(_ data: Data) -> CIImage? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    /// Everything after the crop, on an image of any size (the editor's
    /// preview is small): portrait (with `people` if already found), the
    /// look, the date, frame and info bar.
    func finish(_ cropped: CIImage, look: PocketCameraLook, extras: Extras, at date: Date, info: ShotInfo?,
                people known: CIImage? = nil) -> CIImage {
        var image = cropped
        if let aperture = extras.aperture, let people = known ?? people(in: image) {
            image = portrait(image, people: people, aperture: aperture)
        }
        image = develop(image, look: look, grain: extras.grain, strength: extras.strength, seed: Int(date.timeIntervalSince1970))
        if extras.date, let stamp = stamp(date, short: min(image.extent.width, image.extent.height)) {
            let margin = min(image.extent.width, image.extent.height) * 0.05
            let placed = stamp.transformed(by: CGAffineTransform(translationX: image.extent.maxX - stamp.extent.width - margin,
                                                                 y: margin))
            image = placed.composited(over: image)
        }
        if extras.info {
            image = withInfo(image, info: info, look: look.name, date: date, inFrame: extras.frame)
        } else if extras.frame {
            image = framed(image)
        }
        return image
    }

    /// The orange date a film camera burns into the corner: '26 12 23.
    static func stampText(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "'%02d %02d %02d", (parts.year ?? 0) % 100, parts.month ?? 0, parts.day ?? 0)
    }

    static let stampColour = UIColor(red: 1, green: 0.55, blue: 0.16, alpha: 1)

    private func stamp(_ date: Date, short: CGFloat) -> CIImage? {
        let size = short * 0.045
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
        let text = Self.stampText(date) as NSString
        let shadow = NSShadow()
        shadow.shadowColor = Self.stampColour.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = size * 0.35
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Self.stampColour, .shadow: shadow]
        let bounds = text.size(withAttributes: attributes)
        let pad = size * 0.5
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let picture = UIGraphicsImageRenderer(size: CGSize(width: bounds.width + pad * 2, height: bounds.height + pad * 2), format: format)
            .image { _ in text.draw(at: CGPoint(x: pad, y: pad), withAttributes: attributes) }
        return picture.cgImage.map { CIImage(cgImage: $0) }
    }

    // MARK: The info bar

    static let paper = UIColor(red: 0.97, green: 0.96, blue: 0.94, alpha: 1)

    /// The photo with what took it written underneath: in the frame's wide
    /// bottom when the frame is on, otherwise on a bar of paper of its own.
    private func withInfo(_ image: CIImage, info: ShotInfo?, look: String, date: Date, inFrame: Bool) -> CIImage {
        let short = min(image.extent.width, image.extent.height)
        let side = inFrame ? short * 0.045 : 0
        let height = inFrame ? short * 0.16 : short * 0.12
        let canvas = CGRect(x: 0, y: 0, width: image.extent.width + side * 2, height: image.extent.height + side + height)
        let paper = CIImage(color: CIColor(color: Self.paper)).cropped(to: canvas)
        var out = image.transformed(by: CGAffineTransform(translationX: side, y: height)).composited(over: paper)
        let width = image.extent.width
        if let bar = Self.infoBar(size: CGSize(width: width, height: height), info: info, look: look, date: date) {
            out = bar.transformed(by: CGAffineTransform(translationX: side, y: 0)).composited(over: out)
        }
        return out
    }

    /// The bar's text: the phone and the look on the left; lens settings and the date on the right.
    static func infoBar(size: CGSize, info: ShotInfo?, look: String, date: Date) -> CIImage? {
        let unit = min(size.height, size.width * 0.12)
        let pad = size.height * 0.34
        let ink = UIColor(white: 0.1, alpha: 1), soft = UIColor(white: 0.45, alpha: 1)
        let big = UIFont.systemFont(ofSize: unit * 0.24, weight: .bold)
        let small = UIFont.systemFont(ofSize: unit * 0.17, weight: .medium)
        let settings = UIFont.monospacedDigitSystemFont(ofSize: unit * 0.2, weight: .semibold)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy.MM.dd  HH:mm"
        let left = [(info?.camera ?? "iPhone", big, ink), ([look, info?.lensName].compactMap { $0 }.joined(separator: " · "), small, soft)]
        let right = [(info?.settings ?? "", settings, ink), (format.string(from: date), small, soft)]
        let renderer = UIGraphicsImageRendererFormat()
        renderer.scale = 1
        renderer.opaque = false
        let picture = UIGraphicsImageRenderer(size: size, format: renderer).image { _ in
            func column(_ lines: [(String, UIFont, UIColor)], trailing: Bool) {
                let sizes = lines.map { ($0.0 as NSString).size(withAttributes: [.font: $0.1]) }
                let gap = unit * 0.06
                var y = (size.height - sizes.reduce(0) { $0 + $1.height } - gap) / 2
                for (line, measured) in zip(lines, sizes) {
                    let x = trailing ? size.width - pad - measured.width : pad
                    (line.0 as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: line.1, .foregroundColor: line.2])
                    y += measured.height + gap
                }
            }
            column(left, trailing: false)
            column(right, trailing: true)
        }
        return picture.cgImage.map { CIImage(cgImage: $0) }
    }

    /// A white border, wider at the bottom, like an instant print.
    private func framed(_ image: CIImage) -> CIImage {
        let short = min(image.extent.width, image.extent.height)
        let side = short * 0.045, bottom = short * 0.16
        let canvas = CGRect(x: 0, y: 0, width: image.extent.width + side * 2, height: image.extent.height + side + bottom)
        let paper = CIImage(color: CIColor(red: 0.97, green: 0.96, blue: 0.94)).cropped(to: canvas)
        return image.transformed(by: CGAffineTransform(translationX: side, y: bottom)).composited(over: paper)
    }

    // MARK: Histogram

    /// How bright `image` is through the look: 64 steps from black to white, the tallest 1.
    func histogram(_ image: CIImage, look: PocketCameraLook, strength: Double) -> [Float] {
        let extent = image.extent
        guard extent.width > 1 else { return [] }
        let scale = 160 / max(extent.width, extent.height)
        var small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        small = develop(small, look: look, grain: false, strength: strength)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let bins = 64
        let histogram = small.applyingFilter("CIAreaHistogram", parameters: [
            kCIInputExtentKey: CIVector(cgRect: small.extent), "inputCount": bins, kCIInputScaleKey: 1,
        ])
        var values = [Float](repeating: 0, count: bins * 4)
        values.withUnsafeMutableBytes { raw in
            context.render(histogram, toBitmap: raw.baseAddress!, rowBytes: bins * 16,
                           bounds: CGRect(x: 0, y: 0, width: bins, height: 1), format: .RGBAf, colorSpace: nil)
        }
        let grey = stride(from: 0, to: values.count, by: 4).map { values[$0] }
        let top = grey.max() ?? 0
        return top > 0 ? grey.map { $0 / top } : grey
    }

    // MARK: Small pictures

    /// A small square of `image` through `look`, for the look strip.
    func thumbnail(_ image: CIImage, look: PocketCameraLook, side: CGFloat) -> UIImage? {
        let extent = image.extent
        let short = min(extent.width, extent.height)
        guard short > 1 else { return nil }
        let square = CGRect(x: extent.midX - short / 2, y: extent.midY - short / 2, width: short, height: short)
        let scale = side / short
        let small = image.cropped(to: square)
            .transformed(by: CGAffineTransform(translationX: -square.minX, y: -square.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let developed = develop(small, look: look, grain: false)
        guard let cg = context.createCGImage(developed, from: CGRect(x: 0, y: 0, width: side, height: side)) else { return nil }
        return UIImage(cgImage: cg)
    }
}
