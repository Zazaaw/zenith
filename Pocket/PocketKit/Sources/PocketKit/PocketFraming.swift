// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation

/// Zenith fork: Pocket Camera's framing guide. A box on the viewfinder where
/// the best picture is, the viewfinder's own shape: from the subject the
/// phone finds (by thirds), or from GPT. The box rides on the subject, so it
/// follows the scene as the phone moves; lining it up with the viewfinder
/// is taking that picture.
///
/// Rects are normalized with the origin top left. "View" space is what the
/// viewfinder shows (the frame's centred crop to the chosen shape); inside
/// it, distances are measured in view heights so shapes stay true.
public enum PocketFraming {
    // MARK: Spaces

    /// The part of a frame the viewfinder shows for `aspect` (width / height),
    /// in the frame's pixels: its centred crop, as the darkroom crops a shot.
    public static func visible(frame: CGSize, aspect: CGFloat) -> CGRect {
        guard frame.width > 0, frame.height > 0, aspect > 0 else { return .zero }
        var size = frame
        if aspect < frame.width / frame.height {
            size.width = frame.height * aspect
        } else {
            size.height = frame.width / aspect
        }
        return CGRect(x: (frame.width - size.width) / 2, y: (frame.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// A rect normalized to the whole frame, normalized to the view instead.
    public static func toView(_ rect: CGRect, frame: CGSize, aspect: CGFloat) -> CGRect {
        let view = visible(frame: frame, aspect: aspect)
        guard view.width > 0, view.height > 0 else { return rect }
        let pixels = CGRect(x: rect.minX * frame.width, y: rect.minY * frame.height,
                            width: rect.width * frame.width, height: rect.height * frame.height)
        return CGRect(x: (pixels.minX - view.minX) / view.width, y: (pixels.minY - view.minY) / view.height,
                      width: pixels.width / view.width, height: pixels.height / view.height)
    }

    /// Vision's rects start bottom left; these start top left.
    public static func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func units(_ rect: CGRect, _ aspect: CGFloat) -> CGRect {
        CGRect(x: rect.minX * aspect, y: rect.minY, width: rect.width * aspect, height: rect.height)
    }

    private static func normalized(_ rect: CGRect, _ aspect: CGFloat) -> CGRect {
        CGRect(x: rect.minX / aspect, y: rect.minY, width: rect.width / aspect, height: rect.height)
    }

    // MARK: Composing

    /// The smallest box may be this much of the view: closer than that is a different picture.
    public static let tightest: CGFloat = 0.4

    /// The best crop around `subject` (view space), the view's shape: the
    /// subject at most about half the box, its centre on a third, or the
    /// middle when it is wide or tall. Of the thirds, the box nearest the
    /// view's middle (the least turn); with `previous`, the one nearest the
    /// last box, so it doesn't hop sides as the phone moves.
    public static func compose(subject: CGRect, aspect: CGFloat, previous: CGRect? = nil) -> CGRect {
        guard aspect > 0, subject.width > 0, subject.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let s = units(subject, aspect)
        let height = min(1, max(tightest, s.height / 0.55, s.width / (0.6 * aspect)))
        let width = height * aspect
        let across: [CGFloat] = s.width > 0.45 * width ? [0.5] : [1.0 / 3, 2.0 / 3]
        let down: [CGFloat] = s.height > 0.45 * height ? [0.5] : [1.0 / 3, 2.0 / 3]
        func crop(_ tx: CGFloat, _ ty: CGFloat) -> CGRect {
            let x = min(max(s.midX - tx * width, 0), aspect - width)
            let y = min(max(s.midY - ty * height, 0), 1 - height)
            return CGRect(x: x, y: y, width: width, height: height)
        }
        let candidates = across.flatMap { tx in down.map { crop(tx, $0) } }
        let target: CGPoint
        if let previous {
            let last = units(previous, aspect)
            target = CGPoint(x: last.midX, y: last.midY)
        } else {
            // The box nearest the middle: the least turn of the phone.
            target = CGPoint(x: aspect / 2, y: 0.5)
        }
        let best = candidates.min { distance($0, target) < distance($1, target) } ?? crop(0.5, 0.5)
        return normalized(best, aspect)
    }

    private static func distance(_ rect: CGRect, _ point: CGPoint) -> CGFloat {
        hypot(rect.midX - point.x, rect.midY - point.y)
    }

    /// A box made the view's shape around its centre and no bigger than the view.
    public static func shaped(_ rect: CGRect, aspect: CGFloat) -> CGRect {
        guard aspect > 0 else { return rect }
        let r = units(rect, aspect)
        // Between the height its width asks for and its own height.
        let height = min(1, max(0.3, (r.width / aspect + r.height) / 2))
        let width = height * aspect
        let x = min(max(r.midX - width / 2, 0), aspect - width)
        let y = min(max(r.midY - height / 2, 0), 1 - height)
        return normalized(CGRect(x: x, y: y, width: width, height: height), aspect)
    }

    // MARK: Riding on the subject

    /// A box relative to the subject: its centre's offset and its height,
    /// both in subject heights.
    public struct Anchor: Codable, Hashable, Sendable {
        public var dx: Double
        public var dy: Double
        public var scale: Double
    }

    public static func anchor(_ box: CGRect, to subject: CGRect, aspect: CGFloat) -> Anchor? {
        let b = units(box, aspect), s = units(subject, aspect)
        guard s.height > 0.01 else { return nil }
        return Anchor(dx: Double((b.midX - s.midX) / s.height), dy: Double((b.midY - s.midY) / s.height),
                      scale: Double(b.height / s.height))
    }

    /// The anchored box on where the subject is now. It may run past the
    /// view's edge: that is where the phone should turn.
    public static func place(_ anchor: Anchor, on subject: CGRect, aspect: CGFloat) -> CGRect {
        let s = units(subject, aspect)
        let height = min(1, CGFloat(anchor.scale) * s.height)
        let width = height * aspect
        let centre = CGPoint(x: s.midX + CGFloat(anchor.dx) * s.height, y: s.midY + CGFloat(anchor.dy) * s.height)
        return normalized(CGRect(x: centre.x - width / 2, y: centre.y - height / 2, width: width, height: height), aspect)
    }

    // MARK: Lining up

    public struct Guide: Equatable, Sendable {
        /// From the view's centre to the box's, in view fractions.
        public var offset: CGVector
        /// How far to zoom for the box to fill the view.
        public var zoom: Double
        /// The box's centre is on the view's.
        public var centred: Bool
        /// The box nearly fills the view.
        public var fills: Bool
        public var lined: Bool { centred && fills }
    }

    public static func guide(_ box: CGRect) -> Guide {
        let offset = CGVector(dx: box.midX - 0.5, dy: box.midY - 0.5)
        let zoom = 1 / Double(max(box.width, box.height, 0.01))
        return Guide(offset: offset, zoom: zoom, centred: hypot(offset.dx, offset.dy) < 0.05, fills: zoom < 1.12)
    }

    /// Eases a box towards the newest, so the subject finder's jitter doesn't
    /// shake it; a big jump (a new subject) goes straight there.
    public static func eased(_ old: CGRect?, towards new: CGRect, amount: CGFloat = 0.3) -> CGRect {
        guard let old, hypot(old.midX - new.midX, old.midY - new.midY) < 0.3 else { return new }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * amount }
        return CGRect(x: mix(old.minX, new.minX), y: mix(old.minY, new.minY),
                      width: mix(old.width, new.width), height: mix(old.height, new.height))
    }
}

/// A box in JSON, for GPT's answer.
public struct PocketBox: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(_ rect: CGRect) {
        x = Double(rect.minX); y = Double(rect.minY); width = Double(rect.width); height = Double(rect.height)
    }

    public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}
