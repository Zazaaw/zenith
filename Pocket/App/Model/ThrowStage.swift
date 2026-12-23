// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import QuartzCore
import UIKit

/// Throw, on the phone: what's on the card, and the black hole's moments.
/// A finger coming down on the card opens the notch into a hole (and the
/// Mac's with it) and charges it; letting go once it's charged enough
/// throws the card in, and letting go sooner closes it again. Every
/// drawing reads the stage at an instant, so the overlay, the lens and the
/// page stay in step.
@MainActor
@Observable
final class ThrowStage {
    enum Payload: Equatable {
        case text(String)
        case link(URL)
        case photo(preview: UIImage, jpeg: Data, name: String)
        case file(name: String, data: Data)
    }

    struct Flight: Equatable {
        let payload: Payload
        /// The card's frame on screen when it was thrown.
        let from: CGRect
        let at: Double
    }

    /// The hole opening, and the charge filling.
    nonisolated static let open = 0.9
    nonisolated static let charge = 1.65
    /// How much charge a throw needs; letting go sooner keeps the card.
    nonisolated static let armed = 0.45
    /// The card stretching up into the hole, then the hole closing.
    nonisolated static let swallow = 0.35
    nonisolated static let close = 0.45
    /// How far the page moves down out of the hole's way.
    nonisolated static let shift: CGFloat = 84

    var payload: Payload?
    private(set) var heldAt: Double?
    private(set) var letGoAt: Double?
    private(set) var flight: Flight?
    /// The card's frame on screen while held, where the light leaves from.
    private(set) var cardFrame: CGRect = .zero
    /// Where the finger is, on screen.
    private(set) var finger: CGPoint?
    @ObservationIgnored private var generation = 0

    nonisolated static var now: Double { CACurrentMediaTime() }

    var isActive: Bool { heldAt != nil }
    /// A finger is down and nothing has been thrown or let go yet.
    var isHolding: Bool { heldAt != nil && letGoAt == nil && flight == nil }

    func hold(from frame: CGRect, finger: CGPoint?) {
        generation += 1
        heldAt = Self.now
        letGoAt = nil
        flight = nil
        cardFrame = frame
        self.finger = finger
    }

    func track(card frame: CGRect) {
        if isHolding, frame != cardFrame { cardFrame = frame }
    }

    func track(finger point: CGPoint) {
        if isHolding { finger = point }
    }

    func letGo() {
        guard isHolding else { return }
        letGoAt = Self.now
        reset(after: Self.close + 0.05)
    }

    func fly(from frame: CGRect) {
        guard isHolding, let payload else { return }
        flight = Flight(payload: payload, from: frame, at: Self.now)
        self.payload = nil
        reset(after: Self.swallow + Self.close + 0.9)
    }

    private func reset(after delay: Double) {
        let ticket = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.generation == ticket else { return }
            self.heldAt = nil
            self.letGoAt = nil
            self.flight = nil
            self.finger = nil
        }
    }

    // MARK: At an instant

    nonisolated static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    nonisolated static func progress(_ now: Double, from start: Double, over length: Double) -> Double {
        clamp((now - start) / length)
    }
    nonisolated static func easeOut(_ value: Double) -> Double { 1 - pow(1 - clamp(value), 3) }
    nonisolated static func easeIn(_ value: Double) -> Double { pow(clamp(value), 3) }
    nonisolated static func easeInOut(_ value: Double) -> Double {
        let x = clamp(value)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// When the finger came off (or the card was thrown).
    var releasedAt: Double? { letGoAt ?? flight?.at }

    /// When the hole starts closing: on letting go, or once the card is in.
    var closingAt: Double? {
        letGoAt ?? flight.map { $0.at + Self.swallow }
    }

    /// How open the hole is, 0 (the cut-out) to 1 (a full circle).
    func openness(_ now: Double) -> Double {
        guard let heldAt else { return 0 }
        let grow = Self.easeOut(Self.progress(now, from: heldAt, over: Self.open))
        let shut = closingAt.map { Self.easeInOut(Self.progress(now, from: $0, over: Self.close)) } ?? 0
        return grow * (1 - shut)
    }

    /// How full the charge is: filling while held, kept once let go.
    func charge(_ now: Double) -> Double {
        guard let heldAt else { return 0 }
        return Self.progress(min(now, releasedAt ?? now), from: heldAt, over: Self.charge)
    }

    /// Whether letting go now would throw the card.
    func isArmed(_ now: Double) -> Bool { isHolding && charge(now) >= Self.armed }

    /// The hole's size against its resting circle: larger and breathing as
    /// it charges, swelling as the card goes in.
    func swell(_ now: Double) -> Double {
        let charge = charge(now)
        let pulse = 1 + 0.035 * sin(now * 7) * charge
        let flare = flight.map { 1 + 0.12 * sin(Double.pi * Self.progress(now, from: $0.at, over: Self.swallow)) } ?? 1
        return pulse * flare * (1 + 0.12 * charge)
    }

    /// How strongly the hole bends the page and lights up.
    func strength(_ now: Double) -> Double {
        openness(now) * (0.55 + 0.45 * charge(now))
    }

    /// The card going in, 0 → 1, once it's thrown.
    func swallowed(_ now: Double) -> Double? {
        flight.map { Self.progress(now, from: $0.at, over: Self.swallow) }
    }

    /// The ripple leaving the notch as it closes after a throw, 0 → 1.
    func shock(_ now: Double) -> Double {
        flight.map { Self.progress(now, from: $0.at + Self.swallow + 0.2, over: 0.6) } ?? 0
    }

    /// How far down the page has moved out of the hole's way.
    func pageShift(_ now: Double) -> CGFloat {
        Self.shift * CGFloat(Self.easeInOut(openness(now)))
    }
}

/// The phone's camera cut-out, in screen points: a notch or the Dynamic
/// Island, and the circle the hole grows into around it.
enum PhoneCutout {
    struct Shape {
        let rect: CGRect
        let radius: CGFloat
        /// The hole's centre: a little above a notch's middle (a notch
        /// runs into the screen's top edge), an island's middle.
        var center: CGPoint { CGPoint(x: rect.midX, y: rect.minY <= 0 ? rect.midY - 4 : rect.midY) }
        /// The resting hole's radius: just past the cut-out's lower corners.
        var holeRadius: CGFloat {
            let corner = CGPoint(x: rect.maxX - radius * 0.3, y: rect.maxY - radius * 0.3)
            return hypot(corner.x - center.x, corner.y - center.y) + 4
        }

        /// The cut-out at 0, a circle of `swell` times the resting radius at 1.
        func hole(_ openness: Double, swell: Double = 1) -> (rect: CGRect, radius: CGFloat) {
            let o = CGFloat(min(1, max(0, openness)))
            let r = holeRadius * CGFloat(swell)
            let width = rect.width + (2 * r - rect.width) * o
            let top = rect.minY + (center.y - r - rect.minY) * o
            let bottom = rect.maxY + (center.y + r - rect.maxY) * o
            return (CGRect(x: center.x - width / 2, y: top, width: width, height: bottom - top), radius + (r - radius) * o)
        }
    }

    /// From the window: a top inset of 51 or more is the Dynamic Island,
    /// 44 or more a notch; with neither, a pill drawn where one would be.
    @MainActor
    static func current() -> Shape {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        let width = window?.bounds.width ?? 390
        let top = window?.safeAreaInsets.top ?? 47
        if top >= 51 {
            return Shape(rect: CGRect(x: (width - 126) / 2, y: 11, width: 126, height: 37.33), radius: 18.67)
        }
        if top >= 44 {
            return Shape(rect: CGRect(x: (width - 162) / 2, y: 0, width: 162, height: 32), radius: 16)
        }
        return Shape(rect: CGRect(x: (width - 120) / 2, y: 8, width: 120, height: 32), radius: 16)
    }
}
