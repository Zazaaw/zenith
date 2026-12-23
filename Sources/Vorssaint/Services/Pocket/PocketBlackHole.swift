// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import QuartzCore
import SwiftUI

/// Zenith fork: Throw's black hole over the notch. The phone opens it when a
/// finger comes down on what it's about to throw (`PocketCommand.throwHold`),
/// so both notches open together; what Send to Mac then delivers lands
/// through it as a card (`landed`). A click-through panel just above the
/// island's own, shown only while the scene runs.
@MainActor
final class PocketBlackHole: ObservableObject {
    static let shared = PocketBlackHole()

    @Published private(set) var clock = PocketBlackHoleClock()
    @Published private(set) var thumbnail: NSImage?
    private(set) var notch = CGSize(width: 185, height: 32)
    private var panel: NSPanel?
    private var screen: NSScreen?
    private var watch: Timer?
    private var ticks = 0
    /// The screen under the hole, for bending it.
    private let backdrop = PocketBlackHoleBackdrop()

    private init() {}

    static var now: Double { CACurrentMediaTime() }

    /// A finger came down on the phone: open, or stay open.
    func open() {
        guard !ZenithQuiet.isOn else { return }
        let now = Self.now
        if clock.openedAt != nil, clock.closingAt == nil, clock.landedAt == nil { return }
        guard showPanel() else { return }
        clock = PocketBlackHoleClock(openedAt: now)
        thumbnail = nil
        if let panel, let screen { backdrop.start(panel: panel, screen: screen) }
        startWatching()
    }

    /// The finger let go without throwing, or the link went down.
    func close() {
        guard clock.openedAt != nil, clock.closingAt == nil, clock.landedAt == nil else { return }
        clock.closingAt = Self.now
    }

    /// Something sent from the phone arrived. It comes out of the hole only
    /// when a throw opened it; a plain Send to Mac lands as it always has.
    func landed(_ landing: PocketLanding) {
        let now = Self.now
        guard PocketBlackHoleTiming.accepts(clock, now: now) else { return }
        if landing.kind == .photo, let file = landing.file { thumbnail = Self.thumbnail(file) }
        clock.landedAt = now
        clock.landing = landing
    }

    // MARK: Panel

    private func startWatching() {
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { PocketBlackHole.shared.tick() }
        }
    }

    private func tick() {
        let now = Self.now
        ticks += 1
        // While it's held open, the picture of the screen under it is kept fresh.
        if ticks % 4 == 0, clock.closingAt == nil, clock.landedAt == nil, let panel, let screen {
            backdrop.refresh(panel: panel, screen: screen)
        }
        if let opened = clock.openedAt, clock.closingAt == nil, clock.landedAt == nil,
           now - opened > PocketBlackHoleTiming.timeout {
            clock.closingAt = now
        }
        guard PocketBlackHoleTiming.isDone(clock, now: now) else { return }
        watch?.invalidate()
        watch = nil
        clock = PocketBlackHoleClock()
        thumbnail = nil
        backdrop.stop()
        panel?.orderOut(nil)
    }

    /// Puts the panel over the notch of the screen that has one (else the
    /// main screen's top middle). False when there's no screen at all.
    private func showPanel() -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.auxiliaryTopLeftArea != nil }) ?? NSScreen.main else { return false }
        let centerX: CGFloat
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = CGSize(width: max(120, right.minX - left.maxX), height: max(24, screen.safeAreaInsets.top))
            centerX = (left.maxX + right.minX) / 2
        } else {
            notch = CGSize(width: 185, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
            centerX = screen.frame.midX
        }
        self.screen = screen
        let size = PocketBlackHoleScene.panelSize(notch: notch)
        let frame = CGRect(x: centerX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        return true
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // Above the island's own panel (shielding + 1), as the hole covers it.
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: PocketBlackHoleHost(hole: self))
        return panel
    }

    /// The screen under the hole, bent towards it at `now`, as the film
    /// has it: pinched in while open, and a ripple as it closes after a landing.
    func bentBackdrop(now: Double) -> (image: CGImage, scale: CGFloat)? {
        guard let panel else { return nil }
        typealias T = PocketBlackHoleTiming
        let width = panel.frame.width
        let openness = T.openness(clock, now: now)
        let radius = PocketBlackHoleGeometry.diameter(notch: notch) / 2 * CGFloat(T.swell(clock, now: now)) * CGFloat(min(1, openness * 1.2))
        let shock = clock.landedAt == nil ? 0 : T.progress(now, from: (T.closing(clock) ?? now) + 0.15, over: 0.8)
        return backdrop.bent(center: CGPoint(x: width / 2, y: notch.height / 2), radius: radius,
                             strength: T.strength(clock, now: now), shock: shock,
                             shockCenter: CGPoint(x: width / 2, y: notch.height), panelWidth: width)
    }

    private static func thumbnail(_ file: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 80, height: 80))
    }
}

/// The scene, redrawn every frame while the hole is in use.
private struct PocketBlackHoleHost: View {
    @ObservedObject var hole: PocketBlackHole

    var body: some View {
        TimelineView(.animation(paused: hole.clock.openedAt == nil)) { _ in
            let now = PocketBlackHole.now
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            PocketBlackHoleScene(notch: hole.notch, clock: hole.clock, now: now,
                                 thumbnail: hole.thumbnail, reduceMotion: still,
                                 backdrop: still ? nil : hole.bentBackdrop(now: now))
        }
    }
}
