// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import QuartzCore
import UIKit

/// Throw, on the phone: what's on the card, and the black hole's moments.
/// A finger coming down on the card opens the notch into a hole (and the
/// Mac's with it); holding until the ring fills throws the card in; letting
/// go early closes it again. Every drawing reads the stage at an instant,
/// so the overlay, the lens and the page stay in step.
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

    /// How long to hold before it's thrown.
    static let charge = 0.9
    static let open = 0.55
    static let close = 0.45
    /// The card's fall into the hole.
    static let swallow = 0.6

    var payload: Payload?
    private(set) var heldAt: Double?
    private(set) var letGoAt: Double?
    private(set) var flight: Flight?
    /// The card's frame on screen while held, where the light leaves from.
    private(set) var cardFrame: CGRect = .zero
    @ObservationIgnored private var generation = 0

    nonisolated static var now: Double { CACurrentMediaTime() }

    var isActive: Bool { heldAt != nil }
    /// A finger is down and nothing has been thrown or let go yet.
    var isHolding: Bool { heldAt != nil && letGoAt == nil && flight == nil }

    func hold(from frame: CGRect) {
        generation += 1
        heldAt = Self.now
        letGoAt = nil
        flight = nil
        cardFrame = frame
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
        reset(after: Self.swallow * 0.85 + Self.close + 0.1)
    }

    private func reset(after delay: Double) {
        let ticket = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.generation == ticket else { return }
            self.heldAt = nil
            self.letGoAt = nil
            self.flight = nil
        }
    }

    // MARK: At an instant

    nonisolated static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    /// When the hole starts closing: on letting go, or as the card is swallowed.
    var closingAt: Double? {
        letGoAt ?? flight.map { $0.at + Self.swallow * 0.85 }
    }

    /// How open the hole is, 0 (the notch) to 1 (a full circle).
    func openness(_ now: Double) -> Double {
        guard let heldAt else { return 0 }
        var value = Self.ease((now - heldAt) / Self.open)
        if let closing = closingAt { value *= 1 - Self.ease((now - closing) / Self.close) }
        return value
    }

    /// How full the charge ring is while holding.
    func charge(_ now: Double) -> Double {
        guard isHolding, let heldAt else { return 0 }
        return min(1, max(0, (now - heldAt) / Self.charge))
    }

    /// The card's fall, 0 → 1, while it's thrown.
    func fall(_ now: Double) -> Double? {
        guard let flight else { return nil }
        return min(1, max(0, (now - flight.at) / Self.swallow))
    }
}

/// The phone's camera cut-out, in screen points: a notch or the Dynamic
/// Island, and the circle the hole grows into around it.
enum PhoneCutout {
    struct Shape {
        let rect: CGRect
        let radius: CGFloat
        var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
        /// The full hole: wide enough to swallow the whole cut-out.
        var diameter: CGFloat { 2 * (pow(rect.width / 2, 2) + pow(rect.height / 2, 2)).squareRoot() + 16 }

        /// The cut-out at 0, the circle at 1.
        func hole(_ openness: Double) -> (rect: CGRect, radius: CGFloat) {
            let o = CGFloat(min(1, max(0, openness)))
            let full = diameter
            let width = rect.width + (full - rect.width) * o
            let top = rect.minY + (center.y - full / 2 - rect.minY) * o
            let bottom = rect.maxY + (center.y + full / 2 - rect.maxY) * o
            return (CGRect(x: center.x - width / 2, y: top, width: width, height: bottom - top), radius + (full / 2 - radius) * o)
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
