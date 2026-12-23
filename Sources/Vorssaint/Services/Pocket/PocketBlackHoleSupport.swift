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
    /// The hole grows out of the notch this long after the phone's finger comes down.
    static let open = 0.9
    /// The phone's ring fills in this long; the Mac's hole charges along.
    static let charge = 1.65
    static let close = 0.5
    /// After landing, the hole starts closing while the card forms.
    static let closeAfterLanding = 0.85
    /// Light pours out first; the card forms from a sliver after this…
    static let cardDelay = 0.15
    /// …over this long.
    static let cardIn = 0.6
    /// The card goes back into the notch this long after landing…
    static let cardStays = 2.75
    static let cardOut = 0.4
    /// …and the notch then says what happened, for this long.
    static let label = 1.4
    /// A hold with nothing landing closes on its own.
    static let timeout = 25.0
    /// A landing more than this long after the hole opened isn't the throw's.
    static let landingWindow = 30.0

    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    static func progress(_ now: Double, from start: Double, over length: Double) -> Double { clamp((now - start) / length) }
    static func easeOut(_ value: Double) -> Double { 1 - pow(1 - clamp(value), 3) }
    static func easeIn(_ value: Double) -> Double { pow(clamp(value), 3) }
    static func easeInOut(_ value: Double) -> Double {
        let x = clamp(value)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// How open the hole is, 0 (the notch) to about 1 (a full circle):
    /// growing on the hold, closing after the landing, and opening halfway
    /// again for a moment as the card goes back.
    static func openness(_ clock: PocketBlackHoleClock, now: Double) -> Double {
        guard let opened = clock.openedAt else { return 0 }
        let grow = easeOut(progress(now, from: opened, over: open))
        let shut = closing(clock).map { easeInOut(progress(now, from: $0, over: close)) } ?? 0
        var back = 0.0
        if let landed = clock.landedAt, clock.landing != nil {
            back = sin(Double.pi * progress(now, from: landed + cardStays - 0.1, over: cardOut + 0.2))
        }
        return min(1, grow * (1 - shut) + back * 0.55)
    }

    /// When the hole begins to close: as asked, or after the landing.
    static func closing(_ clock: PocketBlackHoleClock) -> Double? {
        let afterLanding = clock.landedAt.map { $0 + closeAfterLanding }
        switch (clock.closingAt, afterLanding) {
        case let (asked?, landed?): return min(asked, landed)
        case let (asked?, nil): return asked
        case let (nil, landed?): return landed
        case (nil, nil): return nil
        }
    }

    /// How far the phone's charge has gone (held at its value once something lands).
    static func charged(_ clock: PocketBlackHoleClock, now: Double) -> Double {
        guard let opened = clock.openedAt else { return 0 }
        return progress(min(now, clock.landedAt ?? now), from: opened, over: charge)
    }

    /// The hole's size against its resting circle: a little larger as it
    /// charges, breathing with the charge, and swelling as something arrives.
    static func swell(_ clock: PocketBlackHoleClock, now: Double) -> Double {
        let charge = charged(clock, now: now)
        let pulse = 1 + 0.03 * sin(now * 7) * charge
        let flare = clock.landedAt.map { 1 + 0.1 * sin(Double.pi * progress(now, from: $0 - 0.1, over: 0.4)) } ?? 1
        return pulse * flare * (1 + 0.135 * charge)
    }

    /// How bright the disc and its light are.
    static func strength(_ clock: PocketBlackHoleClock, now: Double) -> Double {
        let arrived = clock.landedAt.map { progress(now, from: $0, over: cardDelay + cardIn) } ?? 0
        return clamp(openness(clock, now: now) * (0.55 + 0.45 * max(charged(clock, now: now), arrived)))
    }

    /// The card forming (0 → 1) and going back into the notch (0 → 1), nil before it lands.
    static func card(_ clock: PocketBlackHoleClock, now: Double) -> (form: Double, back: Double)? {
        guard let landed = clock.landedAt, clock.landing != nil, now >= landed else { return nil }
        return (progress(now, from: landed + cardDelay, over: cardIn),
                easeIn(progress(now, from: landed + cardStays, over: cardOut)))
    }

    /// The notch saying what happened, after the card has gone back: 0 → 1 → 0.
    static func label(_ clock: PocketBlackHoleClock, now: Double) -> Double {
        guard let landed = clock.landedAt, clock.landing != nil else { return 0 }
        let start = landed + cardStays + cardOut - 0.05
        return easeOut(progress(now, from: start, over: 0.3)) * (1 - easeIn(progress(now, from: start + label - 0.3, over: 0.3)))
    }

    /// Whether the scene has nothing left to draw.
    static func isDone(_ clock: PocketBlackHoleClock, now: Double) -> Bool {
        if let landed = clock.landedAt, clock.landing != nil {
            return now >= landed + cardStays + cardOut + label + 0.05
        }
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
    /// itself at 0, the circle (`swell` times its resting size) at 1,
    /// centred on the notch's middle.
    static func hole(notch: CGSize, centerX: CGFloat, openness: Double, swell: Double = 1) -> (rect: CGRect, radius: CGFloat) {
        let o = CGFloat(min(1, max(0, openness)))
        let full = diameter(notch: notch) * CGFloat(swell)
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

    /// What the notch says once the card has gone back.
    static func done(_ landing: PocketLanding) -> String {
        switch landing.kind {
        case .text: "On your clipboard"
        case .link: "Opened in your browser"
        case .photo, .file: "In Downloads › Pocket"
        }
    }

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
