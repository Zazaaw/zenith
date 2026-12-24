// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation
import simd

/// Zenith fork: Pocket Camera's framing guide. After ✦, GPT's best picture
/// inside the view is a box on the viewfinder, the viewfinder's own shape,
/// pinned to the scene: it holds the direction it was found in, so it stays
/// on the same spot as the phone turns and zooms. Lining it up with the
/// viewfinder is taking that picture.
///
/// Rects are normalized with the origin top left. "View" space is what the
/// viewfinder shows (the frame's centred crop to the chosen shape).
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

    private static func units(_ rect: CGRect, _ aspect: CGFloat) -> CGRect {
        CGRect(x: rect.minX * aspect, y: rect.minY, width: rect.width * aspect, height: rect.height)
    }

    private static func normalized(_ rect: CGRect, _ aspect: CGFloat) -> CGRect {
        CGRect(x: rect.minX / aspect, y: rect.minY, width: rect.width / aspect, height: rect.height)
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

    // MARK: Pinned to the scene

    /// The camera as a frame was taken: how wide it sees and how far it is zoomed.
    public struct Lens: Equatable, Sendable {
        /// Across the frame's long side at zoom factor 1, in degrees.
        public var fieldOfView: Double
        /// The device's zoom factor.
        public var zoom: Double
        /// The upright frame, in pixels.
        public var frame: CGSize
        /// The front camera, which looks out of the screen (its picture mirrored).
        public var front: Bool

        public init(fieldOfView: Double, zoom: Double, frame: CGSize, front: Bool) {
            self.fieldOfView = fieldOfView; self.zoom = zoom; self.frame = frame; self.front = front
        }

        /// The focal length in the frame's pixels.
        var focal: Double {
            let half = tan(fieldOfView * .pi / 360) / max(zoom, 0.01)
            return Double(max(frame.width, frame.height)) / 2 / max(half, 1e-6)
        }

        /// Which way the camera looks along the device's z (out of the screen).
        var forward: Double { front ? 1 : -1 }
    }

    /// A box held to the world: the direction of its centre, and its size as
    /// an angle (half its height over the focal length).
    public struct Pin: Equatable, Sendable {
        public var direction: SIMD3<Double>
        public var spread: Double
    }

    /// Pins a box of the view (view-shaped) seen through `lens` while the
    /// phone was turned `attitude` (device to world).
    public static func pin(_ box: CGRect, aspect: CGFloat, lens: Lens, attitude: simd_double3x3) -> Pin? {
        let view = visible(frame: lens.frame, aspect: aspect)
        let focal = lens.focal
        guard view.width > 0, focal.isFinite, focal > 0 else { return nil }
        // Device axes: x to the right of the screen, y up it; the picture's y runs down.
        let x = Double((box.midX - 0.5) * view.width), y = Double((box.midY - 0.5) * view.height)
        let ray = simd_normalize(SIMD3(x, -y, lens.forward * focal))
        return Pin(direction: attitude * ray, spread: Double(box.height * view.height) / 2 / focal)
    }

    /// Where a pinned box is in the view now; it may lie past the view's edge
    /// (that is where to turn). Nil when it is behind or off to the side.
    public static func place(_ pin: Pin, aspect: CGFloat, lens: Lens, attitude: simd_double3x3) -> CGRect? {
        let view = visible(frame: lens.frame, aspect: aspect)
        let focal = lens.focal
        guard view.width > 0, focal.isFinite, focal > 0 else { return nil }
        let ray = attitude.transpose * pin.direction
        let depth = ray.z * lens.forward
        guard depth > 0.2 else { return nil }
        let x = ray.x / depth * focal, y = -ray.y / depth * focal
        let size = CGFloat(2 * pin.spread * focal) / view.height
        let midX = 0.5 + CGFloat(x) / view.width, midY = 0.5 + CGFloat(y) / view.height
        // View-shaped: as much of the view's width as of its height.
        return CGRect(x: midX - size / 2, y: midY - size / 2, width: size, height: size)
    }

    // MARK: Lining up

    public struct Guide: Equatable, Sendable {
        /// From the view's centre to the box's, in view fractions.
        public var offset: CGVector
        /// How far to zoom for the box to fill the view (below 1: zoom out).
        public var zoom: Double
        /// The box's centre is on the view's.
        public var centred: Bool
        /// The box nearly fills the view, no more and no less.
        public var fills: Bool
        public var lined: Bool { centred && fills }
        /// Far enough off to stop being lined up: a wider band, so it doesn't flicker.
        public var drifted: Bool { hypot(offset.dx, offset.dy) > 0.09 || zoom > 1.25 || zoom < 0.8 }
    }

    /// The zoom to take for `wanted` (device factors): a lens's own when it
    /// is close, as sharp as that lens is: up to it from a sixth short (the
    /// picture a little tighter than asked), down to it from a tenth past (a
    /// little looser). Between lenses, as asked.
    public static func lensZoom(_ wanted: Double, lenses: [Double]) -> Double {
        for lens in lenses.sorted() where lens > 0 && wanted >= lens * 0.83 && wanted <= lens * 1.1 {
            return lens
        }
        return wanted
    }

    public static func guide(_ box: CGRect) -> Guide {
        let offset = CGVector(dx: box.midX - 0.5, dy: box.midY - 0.5)
        let zoom = 1 / Double(max(box.width, box.height, 0.01))
        return Guide(offset: offset, zoom: zoom, centred: hypot(offset.dx, offset.dy) < 0.05,
                     fills: zoom < 1.12 && zoom > 0.9)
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
