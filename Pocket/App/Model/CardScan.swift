// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import PocketKit
import Vision

/// Turns a photo of a card into the card: finds its edges, straightens it,
/// stands it upright and reads it. All of it happens on this iPhone.
enum CardScan {
    struct Result: Sendable {
        let image: CGImage
        let guess: PocketWalletCard
        /// The card's corners in the photo, 0 to 1 from the top left (top left, top right, bottom right, bottom left).
        let corners: [CGPoint]
    }

    /// A card's long and short side, in pixels: sharp at full width on any iPhone.
    static let long: CGFloat = 1284, short: CGFloat = 810

    static func read(_ data: Data) async -> Result? {
        await Task.detached(priority: .userInitiated) {
            guard let photo = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
            return read(photo.transformed(by: CGAffineTransform(translationX: -photo.extent.minX, y: -photo.extent.minY)))
        }.value
    }

    static func read(_ image: CGImage) async -> Result? {
        await Task.detached(priority: .userInitiated) { read(CIImage(cgImage: image)) }.value
    }

    private static func read(_ photo: CIImage) -> Result? {
        let size = photo.extent.size
        guard size.width > 100, size.height > 100 else { return nil }
        let corners = edges(photo) ?? [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 0)]
        let at = corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let fix = CIFilter.perspectiveCorrection()
        fix.inputImage = photo
        fix.topLeft = at[0]; fix.topRight = at[1]; fix.bottomRight = at[2]; fix.bottomLeft = at[3]
        guard let flat = fix.outputImage, flat.extent.width > 50, flat.extent.height > 50 else { return nil }
        let wide = flat.extent.width >= flat.extent.height
        let to = wide ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
        let scaled = flat.transformed(by: CGAffineTransform(translationX: -flat.extent.minX, y: -flat.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: to.width / flat.extent.width, y: to.height / flat.extent.height))
        guard let card = CIContext().createCGImage(scaled, from: CGRect(origin: .zero, size: to)) else { return nil }
        let (upright, lines) = stand(card)
        return Result(image: upright, guess: PocketWalletReader.guess(lines, tall: upright.height > upright.width),
                      corners: corners.map { CGPoint(x: $0.x, y: 1 - $0.y) })
    }

    /// The four corners of what looks most like a card, counted from the
    /// bottom left. Its shape says more than Vision's own confidence, which
    /// is nothing for a dark card held up in a dim room.
    private static func edges(_ photo: CIImage) -> [CGPoint]? {
        let size = photo.extent.size
        let lighter = CIFilter.gammaAdjust()
        lighter.inputImage = photo
        lighter.power = 0.5
        var best: (corners: [CGPoint], score: Double)?
        for image in [photo, lighter.outputImage].compactMap({ $0 }) {
            let find = VNDetectDocumentSegmentationRequest()
            try? VNImageRequestHandler(ciImage: image).perform([find])
            for found in find.results ?? [] {
                let corners = [found.topLeft, found.topRight, found.bottomRight, found.bottomLeft]
                let p = corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                func side(_ a: Int, _ b: Int) -> Double { hypot(p[a].x - p[b].x, p[a].y - p[b].y) }
                let across = (side(0, 1) + side(2, 3)) / 2, down = (side(1, 2) + side(3, 0)) / 2
                let area = across * down / (size.width * size.height)
                guard min(across, down) > 0, (0.03...0.95).contains(area) else { continue }
                // A card is 1.586 times as long as it is wide; seen at an angle, a little more or less.
                let fit = 1 - abs(max(across, down) / min(across, down) - 1.586) / 0.4
                let score = fit + Double(found.confidence) * 0.2
                if fit > 0.4, score > best?.score ?? 0 { best = (corners, score) }
            }
        }
        return best?.corners
    }

    /// Stands the card the way most of its words run, and reads it.
    private static func stand(_ card: CGImage) -> (CGImage, [PocketWalletReader.Line]) {
        var votes = [0.0, 0, 0, 0]
        for found in recognized(card) {
            guard let top = found.topCandidates(1).first else { continue }
            // From the first letter to the last: right, up, left or down.
            let dx = (found.topRight.x - found.topLeft.x) * Double(card.width), dy = (found.topRight.y - found.topLeft.y) * Double(card.height)
            let quarter = Int((atan2(dy, dx) / (.pi / 2)).rounded())
            votes[((quarter % 4) + 4) % 4] += Double(top.confidence) * Double(top.string.count)
        }
        let turns = votes.indices.max { votes[$0] < votes[$1] } ?? 0
        guard votes[turns] > 0, turns != 0, let image = turned(card, by: turns) else { return (card, words(card)) }
        return (image, words(image))
    }

    /// Quarter turns, clockwise.
    static func turned(_ image: CGImage, by turns: Int) -> CGImage? {
        let turns = ((turns % 4) + 4) % 4
        guard turns != 0 else { return image }
        let orientation: CGImagePropertyOrientation = turns == 1 ? .right : turns == 2 ? .down : .left
        let turned = CIImage(cgImage: image).oriented(orientation)
        return CIContext().createCGImage(turned, from: turned.extent)
    }

    static func lines(in image: CGImage) async -> [PocketWalletReader.Line] {
        await Task.detached(priority: .userInitiated) { words(image) }.value
    }

    private static func recognized(_ image: CGImage) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    private static func words(_ image: CGImage) -> [PocketWalletReader.Line] {
        recognized(image).compactMap { found in
            let box = found.boundingBox
            return found.topCandidates(1).first.map { .init($0.string, x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height) }
        }
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }
}
