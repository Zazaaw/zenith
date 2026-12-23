// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation

/// Zenith fork: Throw's black hole in the Mac's notch, as numbers. While a
/// finger holds something on the phone, the notch opens into a hole that
/// swallows it and pulls light in; once the thrown thing has landed it
/// comes out of the hole as a card, the hole closes, and the card later
/// sinks back into the notch. Everything here is a pure function of the
/// clock, so the scene can be drawn (and tested) at any instant.

/// What landed, as the card shows it.
struct PocketLanding: Equatable {
    enum Kind: Equatable { case text, link, photo, file }
    let kind: Kind
    let title: String
    let detail: String
    /// A photo's file, for its thumbnail.
    var file: URL? = nil
}

/// The moments that drive the scene, in seconds on one clock.
struct PocketBlackHoleClock: Equatable {
    var openedAt: Double?
    var closingAt: Double?
    var landedAt: Double?
    var landing: PocketLanding?
}

enum PocketBlackHoleTiming {
    static let open = 0.55
    static let close = 0.5
    /// After landing, the hole starts closing while the card comes out.
    static let closeAfterLanding = 0.35
    static let cardIn = 0.75
    /// The card leaves (sinks into the notch) this long after landing.
    static let cardStays = 3.4
    static let cardOut = 0.5
    /// A hold with nothing landing closes on its own.
    static let timeout = 25.0
    /// A landing more than this long after the hole opened isn't the throw's.
    static let landingWindow = 30.0

    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

    /// Ease in and out, smooth at both ends.
    static func ease(_ value: Double) -> Double {
        let t = clamp(value)
        return t * t * (3 - 2 * t)
    }

    /// A spring that overshoots a little, then settles at 1.
    static func spring(_ value: Double) -> Double {
        let t = max(0, value)
        guard t < 1.6 else { return 1 }
        return 1 - exp(-5.5 * t) * cos(8.5 * t)
    }

    /// How open the hole is, 0 (the notch) to 1 (a full circle).
    static func openness(_ clock: PocketBlackHoleClock, now: Double) -> Double {
        guard let opened = clock.openedAt else { return 0 }
        var value = ease((now - opened) / open)
        if let closing = closing(clock) { value *= 1 - ease((now - closing) / close) }
        return value
    }

    /// When the hole begins to close: as asked, or shortly after landing.
    static func closing(_ clock: PocketBlackHoleClock) -> Double? {
        let afterLanding = clock.landedAt.map { $0 + closeAfterLanding }
        switch (clock.closingAt, afterLanding) {
        case let (asked?, landed?): return min(asked, landed)
        case let (asked?, nil): return asked
        case let (nil, landed?): return landed
        case (nil, nil): return nil
        }
    }

    /// The card's way out (0 → 1, springing past 1) and back in (0 → 1),
    /// nil before it lands.
    static func card(_ clock: PocketBlackHoleClock, now: Double) -> (out: Double, back: Double)? {
        guard let landed = clock.landedAt, clock.landing != nil, now >= landed else { return nil }
        let out = spring((now - landed) / cardIn)
        let back = ease((now - landed - cardStays) / cardOut)
        return (out, back)
    }

    /// Whether the scene has nothing left to draw.
    static func isDone(_ clock: PocketBlackHoleClock, now: Double) -> Bool {
        if let landed = clock.landedAt, clock.landing != nil { return now >= landed + cardStays + cardOut + 0.1 }
        guard let closing = closing(clock) else { return clock.openedAt == nil }
        return now >= closing + close + 0.05
    }

    /// Whether a landing at `now` belongs to the open hole's throw.
    static func accepts(_ clock: PocketBlackHoleClock, now: Double) -> Bool {
        guard let opened = clock.openedAt, clock.landedAt == nil else { return false }
        return now - opened <= landingWindow
    }
}

/// Where the hole is drawn, in a top-left space whose top edge is the
/// screen's, centred on the notch.
enum PocketBlackHoleGeometry {
    /// The full circle: wide enough to swallow the whole notch.
    static func diameter(notch: CGSize) -> CGFloat {
        2 * (pow(notch.width / 2, 2) + pow(notch.height / 2, 2)).squareRoot() + 16
    }

    /// The hole's rectangle and corner radius at an openness: the notch
    /// itself at 0, the circle at 1, centred on the notch's middle.
    static func hole(notch: CGSize, centerX: CGFloat, openness: Double) -> (rect: CGRect, radius: CGFloat) {
        let o = CGFloat(min(1, max(0, openness)))
        let full = diameter(notch: notch)
        let centerY = notch.height / 2
        let width = notch.width + (full - notch.width) * o
        let top = (centerY - full / 2) * o
        let bottom = notch.height + (centerY + full / 2 - notch.height) * o
        let radius = min(10, notch.height / 3) + (full / 2 - min(10, notch.height / 3)) * o
        return (CGRect(x: centerX - width / 2, y: top, width: width, height: bottom - top), radius)
    }
}

/// What the card says for each thing that can land.
enum PocketLandingText {
    static let clipboard = "On your Mac's clipboard"
    static let opened = "Opened in your browser"
    static let saved = "Saved to Downloads › Pocket"

    /// A text's first line, shortened, or "Text" when it has none.
    static func title(of text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        guard !line.isEmpty else { return "Text" }
        return line.count > 40 ? String(line.prefix(39)) + "…" : line
    }

    static func text(_ text: String) -> PocketLanding {
        PocketLanding(kind: .text, title: title(of: text), detail: clipboard)
    }

    static func link(_ url: URL) -> PocketLanding {
        PocketLanding(kind: .link, title: url.host() ?? url.absoluteString, detail: opened)
    }

    static func saved(_ name: String, photo: Bool, in folder: URL?) -> PocketLanding {
        PocketLanding(kind: photo ? .photo : .file, title: name, detail: saved,
                      file: photo ? folder?.appendingPathComponent(name) : nil)
    }
}
