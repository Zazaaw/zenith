// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import QuartzCore
import SwiftUI

// Zenith fork: Caps Lock in the closed island (CapsLockIslandSupport). Left
// of the camera, a flat green dot with a faint light breathing around it;
// right of it, "A↑", each in the middle of its wing. In the floating
// capsule, both in one row. The light is a Core Animation loop, run by the render server and stopped with the
// window, so it costs the app nothing per frame; Battery Saver leaves the
// bare dot and Reduce Motion a still light.

enum CapsLockStripLayout {
    static let labelFont = NSFont.systemFont(ofSize: CapsLockIslandSupport.labelSize, weight: .semibold)
    /// The dot's slot, its light's reach at the top of a breath around it.
    static let dotSlot: CGFloat = 24
    /// The wings: wide enough that the dot and "A↑" sit in their middle,
    /// clear of the island's rounded ends, as the approved mockup has them.
    static let wing: CGFloat = 56

    static var labelWidth: CGFloat { NotchCapsuleLayout.width(CapsLockIslandSupport.label, font: labelFont) }

    static func stripWing(in geometry: NotchGeometry) -> CGFloat {
        max(wing, labelWidth + 24) + NotchTimerSupport.stripCameraGap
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

/// The light is a radial gradient of the dot's green fading to nothing,
/// as wide as the light reaches at the top of a breath; a breath scales it
/// up and raises its opacity, then lets both back down.
final class CapsLockDotView: NSView {
    private let glow = CAGradientLayer()
    private let dot = CALayer()
    var motion: CapsLockIslandSupport.Motion = .breathing {
        didSet { if motion != oldValue { applyMotion() } }
    }

    /// The light's side at the top of a breath: the grown dot with its blur.
    static var glowSide: CGFloat {
        CapsLockIslandSupport.dotSize * CapsLockIslandSupport.glowScale.upperBound
            + CapsLockIslandSupport.glowRadius.upperBound * 2
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        let hex = CapsLockIslandSupport.greenHex
        let green = CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        let side = Self.glowSide
        glow.type = .radial
        glow.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        glow.colors = [green, green.copy(alpha: 0.9) ?? green, green.copy(alpha: 0) ?? green]
        glow.locations = [0, 0.5, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        let dotSide = CapsLockIslandSupport.dotSize
        dot.bounds = CGRect(x: 0, y: 0, width: dotSide, height: dotSide)
        dot.cornerRadius = dotSide / 2
        dot.backgroundColor = green
        layer?.addSublayer(glow)
        layer?.addSublayer(dot)
        applyMotion()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
        // At rest the light is the smaller dot's, as a share of its top size.
        let rest = (CapsLockIslandSupport.dotSize * CapsLockIslandSupport.glowScale.lowerBound
            + CapsLockIslandSupport.glowRadius.lowerBound * 2) / Self.glowSide
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.removeAllAnimations()
        switch motion {
        case .bare:
            glow.opacity = 0
        case .still:
            glow.opacity = Float((opacity.lowerBound + opacity.upperBound) / 2)
            glow.transform = CATransform3DMakeScale((rest + 1) / 2, (rest + 1) / 2, 1)
        case .breathing:
            glow.opacity = Float(opacity.lowerBound)
            glow.transform = CATransform3DMakeScale(rest, rest, 1)
            let breathe = CAAnimationGroup()
            breathe.animations = [
                Self.swing("opacity", from: Float(opacity.lowerBound), to: Float(opacity.upperBound)),
                Self.swing("transform.scale", from: rest, to: 1),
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
        // Each in the middle of its wing, clear of the island's rounded ends.
        return HStack(spacing: 0) {
            CapsLockDotSlot()
                .frame(width: wing, height: height)
            Color.clear.frame(width: geometry.compactActivityCameraGap)
            CapsLockLabel()
                .frame(width: wing, height: height)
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
                .frame(width: layout.symbolWidth, height: layout.symbolWidth)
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
