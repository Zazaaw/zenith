// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Zenith fork: the viewfinder's picture with a numbered grid on it, for
/// GPT to read a frame's edges off. Models judge a picture well but guess
/// coordinates badly; numbers they can see make the box land where they mean.
enum PocketAskGrid {
    /// The JPEG with a line every tenth, numbered 10 to 90 along the top and
    /// the left (0 at the top left), as a JPEG; nil when it can't be read.
    static func drawn(on jpeg: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width > 0, image.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let short = min(width, height)
        let thin = max(1, short / 500)
        // Dark under light, so the lines show on sky and on shadow.
        for step in 1..<10 {
            let fraction = CGFloat(step) / 10
            // Core Graphics counts up from the bottom; the grid counts down from the top.
            let x = (width * fraction).rounded(), y = (height * (1 - fraction)).rounded()
            for (color, lineWidth) in [(CGColor(gray: 0, alpha: 0.45), thin * 3), (CGColor(gray: 1, alpha: 0.75), thin)] {
                context.setStrokeColor(color)
                context.setLineWidth(lineWidth)
                context.strokeLineSegments(between: [CGPoint(x: x, y: 0), CGPoint(x: x, y: height),
                                                     CGPoint(x: 0, y: y), CGPoint(x: width, y: y)])
            }
        }
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, max(10, short / 34), nil)
        for step in 1..<10 {
            let fraction = CGFloat(step) / 10
            label("\(step * 10)", centredAt: CGPoint(x: width * fraction, y: height - short / 30), font: font, in: context)
            label("\(step * 10)", centredAt: CGPoint(x: short / 26, y: height * (1 - fraction)), font: font, in: context)
        }
        label("0", centredAt: CGPoint(x: short / 40, y: height - short / 30), font: font, in: context)
        guard let gridded = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, gridded, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A number in white on a dark patch, its centre at `point`.
    private static func label(_ text: String, centredAt point: CGPoint, font: CTFont, in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                          NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        // The bounds are measured from the context's text position: from the origin, then.
        context.textPosition = .zero
        let bounds = CTLineGetImageBounds(line, context)
        let pad = CTFontGetSize(font) * 0.25
        let patch = CGRect(x: point.x - bounds.width / 2 - pad, y: point.y - bounds.height / 2 - pad,
                           width: bounds.width + pad * 2, height: bounds.height + pad * 2)
        context.setFillColor(CGColor(gray: 0, alpha: 0.6))
        context.fill(patch)
        context.textPosition = CGPoint(x: point.x - bounds.width / 2 - bounds.minX, y: point.y - bounds.height / 2 - bounds.minY)
        CTLineDraw(line, context)
    }
}
