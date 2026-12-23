// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import CoreImage
import ScreenCaptureKit

/// Zenith fork: what lies under Throw's black hole, photographed so the
/// hole can bend it towards itself as gravity bends light (a bump pinched
/// in, and a ripple as it closes). Needs Screen Recording, which Pocket
/// Remote already asks for; without it the screen simply isn't bent, and
/// nothing is asked here. The hole's own panel is left out of the picture.
@MainActor
final class PocketBlackHoleBackdrop {
    private var image: CIImage?
    private var scale: CGFloat = 2
    private var capturing = false
    private var generation = 0
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// A new hole: forget the old picture and take a new one.
    func start(panel: NSPanel, screen: NSScreen) {
        generation += 1
        image = nil
        capturing = false
        refresh(panel: panel, screen: screen)
    }

    func stop() {
        generation += 1
        image = nil
    }

    /// Takes the picture again (the screen under the hole may have changed).
    func refresh(panel: NSPanel, screen: NSScreen) {
        guard !capturing, CGPreflightScreenCaptureAccess() else { return }
        capturing = true
        let ticket = generation
        let windowID = CGWindowID(panel.windowNumber)
        let displayID = screen.displayID
        let frame = panel.frame, screenFrame = screen.frame
        let scale = screen.backingScaleFactor
        let rect = CGRect(x: frame.minX - screenFrame.minX, y: screenFrame.maxY - frame.maxY, width: frame.width, height: frame.height)
        Task { [weak self] in
            let picture = await Self.capture(displayID: displayID, leavingOut: windowID, rect: rect, scale: scale)
            guard let self, self.generation == ticket else { return }
            self.capturing = false
            if let picture {
                self.image = CIImage(cgImage: picture)
                self.scale = scale
            }
        }
    }

    private nonisolated static func capture(displayID: CGDirectDisplayID, leavingOut windowID: CGWindowID,
                                            rect: CGRect, scale: CGFloat) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
        let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { $0.windowID == windowID })
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = rect
        configuration.width = max(1, Int((rect.width * scale).rounded()))
        configuration.height = max(1, Int((rect.height * scale).rounded()))
        configuration.showsCursor = false
        configuration.colorSpaceName = CGColorSpace.sRGB
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// The picture bent towards the hole, in the panel's top-left points:
    /// pinched in within three radii of `center` by `strength`, and a
    /// ripple (`shock`, 0 → 1) spreading from `shockCenter`. Nil when
    /// there's no picture or nothing to bend.
    func bent(center: CGPoint, radius: CGFloat, strength: Double, shock: Double, shockCenter: CGPoint,
              panelWidth: CGFloat) -> (image: CGImage, scale: CGFloat)? {
        let rippling = shock > 0 && shock < 1
        guard let image, (radius > 1 && strength > 0.001) || rippling else { return nil }
        let s = scale, height = image.extent.height
        var out = image
        if radius > 1, strength > 0.001 {
            out = out.applyingFilter("CIBumpDistortion", parameters: [
                kCIInputCenterKey: CIVector(x: center.x * s, y: height - center.y * s),
                kCIInputRadiusKey: radius * 3 * s,
                kCIInputScaleKey: -0.6 * strength,
            ])
        }
        if rippling {
            let grown = 1 - pow(1 - shock, 3)
            out = out.applyingFilter("CIBumpDistortion", parameters: [
                kCIInputCenterKey: CIVector(x: shockCenter.x * s, y: height - shockCenter.y * s),
                kCIInputRadiusKey: (60 + panelWidth * 0.45 * grown) * s,
                kCIInputScaleKey: 0.2 * (1 - shock),
            ])
        }
        guard let picture = context.createCGImage(out.cropped(to: image.extent), from: image.extent) else { return nil }
        return (picture, s)
    }
}
