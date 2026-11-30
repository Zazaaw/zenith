// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import QuartzCore
import SwiftUI

// Zenith fork: Caps Lock in the closed island (CapsLockIslandSupport). Left
// of the camera, a flat green dot with a faint light breathing around it;
// right of it, "A↑". In the floating capsule, both in one row. The light is
// a Core Animation loop, run by the render server and stopped with the
// window, so it costs the app nothing per frame; Battery Saver leaves the
// bare dot and Reduce Motion a still light.

enum CapsLockStripLayout {
    static let labelFont = NSFont.systemFont(ofSize: CapsLockIslandSupport.labelSize, weight: .semibold)
    /// The dot's slot: the dot and its light's reach at rest.
    static let dotSlot: CGFloat = 14

    static var labelWidth: CGFloat { NotchCapsuleLayout.width(CapsLockIslandSupport.label, font: labelFont) }

    /// The wider side, measured as the strip draws it.
    static func stripWing(in geometry: NotchGeometry) -> CGFloat {
        let provisional = geometry.compactTimerGeometry(showsDownloads: false,
                                                        wing: NotchTimerSupport.stripWingRange.lowerBound)
        let dot = CapsLockIslandSupport.dotSize
        let left = provisional.compactActivityEdgeInset(boxHeight: dot, radius: dot / 2) + dotSlot
        let right = provisional.compactActivityEdgeInset(boxHeight: CapsLockIslandSupport.labelSize * 0.72, radius: 0)
            + labelWidth
        return max(left, right) + NotchTimerSupport.stripCameraGap
    }

    /// The floating capsule's row: the dot, then "A↑".
    static func capsuleSurface(geometry: NotchGeometry) -> CGSize {
        let layout = NotchCapsuleLayout.self
        return layout.surface(content: layout.symbolWidth + layout.spacing + labelWidth,
                              maximum: layout.Maximum.activity, geometry: geometry)
    }
}

/// The dot and its light, drawn by Core Animation.
struct CapsLockDot: NSViewRepresentable {
    let motion: CapsLockIslandSupport.Motion

    func makeNSView(context: Context) -> CapsLockDotView {
        let view = CapsLockDotView()
        view.motion = motion
        return view
    }

    func updateNSView(_ view: CapsLockDotView, context: Context) {
        view.motion = motion
    }
}

final class CapsLockDotView: NSView {
    private let glow = CALayer()
    private let dot = CALayer()
    var motion: CapsLockIslandSupport.Motion = .breathing {
        didSet { if motion != oldValue { applyMotion() } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        let hex = CapsLockIslandSupport.greenHex
        let green = CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        let side = CapsLockIslandSupport.dotSize
        // The light: a shadow cast by the dot's circle with nothing drawn in it.
        glow.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        glow.shadowPath = CGPath(ellipseIn: glow.bounds, transform: nil)
        glow.shadowColor = green
        glow.shadowOffset = .zero
        dot.bounds = glow.bounds
        dot.cornerRadius = side / 2
        dot.backgroundColor = green
        layer?.addSublayer(glow)
        layer?.addSublayer(dot)
        applyMotion()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: CapsLockStripLayout.dotSlot, height: CapsLockStripLayout.dotSlot) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        glow.position = middle
        dot.position = middle
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A window's layers lose their animations when it leaves the screen.
        if window != nil { applyMotion() }
    }

    private func applyMotion() {
        let opacity = CapsLockIslandSupport.glowOpacity
        let radius = CapsLockIslandSupport.glowRadius
        let scale = CapsLockIslandSupport.glowScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.removeAllAnimations()
        switch motion {
        case .bare:
            glow.shadowOpacity = 0
        case .still:
            glow.shadowOpacity = Float((opacity.lowerBound + opacity.upperBound) / 2)
            glow.shadowRadius = (radius.lowerBound + radius.upperBound) / 2
            glow.transform = CATransform3DMakeScale((scale.lowerBound + scale.upperBound) / 2,
                                                    (scale.lowerBound + scale.upperBound) / 2, 1)
        case .breathing:
            glow.shadowOpacity = Float(opacity.lowerBound)
            glow.shadowRadius = radius.lowerBound
            glow.transform = CATransform3DMakeScale(scale.lowerBound, scale.lowerBound, 1)
            let breathe = CAAnimationGroup()
            breathe.animations = [
                Self.swing("shadowOpacity", from: Float(opacity.lowerBound), to: Float(opacity.upperBound)),
                Self.swing("shadowRadius", from: radius.lowerBound, to: radius.upperBound),
                Self.swing("transform.scale", from: scale.lowerBound, to: scale.upperBound),
            ]
            // Up and back in one breath.
            breathe.duration = CapsLockIslandSupport.breath / 2
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glow.add(breathe, forKey: "breathe")
        }
        CATransaction.commit()
    }

    private static func swing(_ keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        return animation
    }
}

/// "A↑", white on the island.
private struct CapsLockLabel: View {
    var body: some View {
        Text(CapsLockIslandSupport.label)
            .font(.system(size: CapsLockIslandSupport.labelSize, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
    }
}

/// How the dot moves now: Battery Saver and Reduce Motion as they stand.
private struct CapsLockDotSlot: View {
    @ObservedObject private var appearance = ZenithAppearance.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CapsLockDot(motion: CapsLockIslandSupport.motion(savingBattery: appearance.isSavingBattery,
                                                         reduceMotion: reduceMotion))
            .frame(width: CapsLockStripLayout.dotSlot, height: CapsLockStripLayout.dotSlot)
    }
}

struct CapsLockActivityStrip: View {
    @ObservedObject var service: NotchService
    /// Where the island draws it: its own strip as of the last update, or
    /// another display's when the island shows on every display.
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var capsLock = CapsLockIslandService.shared

    var body: some View {
        // Caps Lock going off clears it before the strip has left.
        NotchStripHold(true, shows: capsLock.isOn) { _ in strip }
    }

    private var strip: some View {
        let geometry = displayGeometry ?? service.compactActivityGeometry
        let height = geometry.compactActivityContentHeight
        let wing = geometry.compactActivityWingWidth
        let dot = CapsLockIslandSupport.dotSize
        return HStack(spacing: 0) {
            CapsLockDotSlot()
                .padding(.leading, geometry.compactActivityEdgeInset(boxHeight: dot, radius: dot / 2)
                    - (CapsLockStripLayout.dotSlot - dot) / 2)
                .frame(width: wing, height: height, alignment: .leading)
            Color.clear.frame(width: geometry.compactActivityCameraGap)
            CapsLockLabel()
                .padding(.trailing, geometry.compactActivityEdgeInset(boxHeight: CapsLockIslandSupport.labelSize * 0.72, radius: 0))
                .frame(width: wing, height: height, alignment: .trailing)
        }
        .frame(height: height)
        .padding(.horizontal, geometry.compactActivityHorizontalPadding)
        .padding(.top, geometry.compactActivityTopPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CapsLockIslandText.isOn)
    }
}

/// Caps Lock in the floating capsule: the dot, then "A↑".
struct CapsLockCapsuleStrip: View {
    @ObservedObject var service: NotchService
    let size: CGSize
    /// Another display's capsule, when the island shows on every display.
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var capsLock = CapsLockIslandService.shared

    var body: some View {
        NotchStripHold(true, shows: capsLock.isOn) { _ in row }
    }

    private var row: some View {
        let geometry = displayGeometry ?? service.geometry
        let layout = NotchCapsuleLayout.self
        let side = layout.side(geometry)
        return HStack(spacing: layout.spacing) {
            CapsLockDotSlot()
                .frame(width: layout.symbolWidth)
            CapsLockLabel()
            Spacer(minLength: 0)
        }
        .padding(.leading, side + layout.endPadding)
        .padding(.trailing, side + layout.endPadding)
        .frame(width: size.width, height: geometry.stripHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CapsLockIslandText.isOn)
    }
}
