// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation

/// Zenith fork: Throw's black hole on fixed clocks: how open it is, when
/// the card comes and goes, when the scene is over, which landings belong
/// to a throw, the hole's shape, and the card's words.
enum PocketBlackHoleTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-black-hole-clock") { clock(suite) }
        suite.run("pocket-black-hole-shape") { shape(suite) }
        suite.run("pocket-black-hole-words") { words(suite) }
    }

    private typealias T = PocketBlackHoleTiming

    private static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0001 }

    private static func clock(_ suite: TestSuite) {
        let idle = PocketBlackHoleClock()
        suite.expect(T.openness(idle, now: 5) == 0 && T.isDone(idle, now: 5), "idle: shut and done")
        suite.expect(!T.accepts(idle, now: 5), "idle: no throw to land")

        var held = PocketBlackHoleClock(openedAt: 10)
        suite.expect(T.openness(held, now: 10) == 0, "opens from the notch")
        suite.expect(close(T.openness(held, now: 10 + T.open), 1), "fully open after the open time")
        suite.expect(T.openness(held, now: 10 + T.open / 2) > 0.4, "half way is about half open")
        suite.expect(!T.isDone(held, now: 30), "held open isn't done")
        suite.expect(T.accepts(held, now: 12) && !T.accepts(held, now: 10 + T.landingWindow + 1), "lands within the window only")

        // Let go: it closes back into the notch, then the scene is over.
        held.closingAt = 12
        suite.expect(close(T.openness(held, now: 12), 1), "still open as it starts closing")
        suite.expect(close(T.openness(held, now: 12 + T.close), 0), "closed after the close time")
        suite.expect(!T.isDone(held, now: 12.2) && T.isDone(held, now: 12 + T.close + 0.1), "done once closed")

        // A landing: the hole closes shortly after, the card forms from a sliver and later goes back.
        var thrown = PocketBlackHoleClock(openedAt: 10)
        thrown.landedAt = 11
        thrown.landing = PocketLanding(kind: .text, title: "Hi", detail: "d")
        suite.expect(T.closing(thrown) == 11 + T.closeAfterLanding, "closes shortly after landing")
        suite.expect(T.card(thrown, now: 10.5) == nil, "no card before landing")
        suite.expect(T.card(thrown, now: 11.05).map { $0.form == 0 } == true, "the light comes before the card")
        let forming = T.card(thrown, now: 11 + T.cardDelay + T.cardIn / 2)
        suite.expect((forming?.form ?? 0) > 0 && (forming?.form ?? 1) < 1, "the card is forming")
        let settled = T.card(thrown, now: 11 + T.cardDelay + T.cardIn + 0.1)
        suite.expect(settled.map { close($0.form, 1) && $0.back == 0 } == true, "the card rests")
        suite.expect(T.card(thrown, now: 11 + T.cardStays + T.cardOut).map { close($0.back, 1) } == true, "the card has gone back")
        suite.expect(T.openness(thrown, now: 11 + T.closeAfterLanding + T.close + 0.1) < 0.001, "the hole closes after the landing")
        suite.expect(T.openness(thrown, now: 11 + T.cardStays + 0.2) > 0.4, "it opens again to take the card back")
        suite.expect(T.label(thrown, now: 11 + T.cardStays) == 0, "the notch is quiet while the card rests")
        suite.expect(close(T.label(thrown, now: 11 + T.cardStays + T.cardOut + 0.5), 1), "then it says what happened")
        suite.expect(!T.isDone(thrown, now: 11 + T.cardStays + T.cardOut + 0.5)
                     && T.isDone(thrown, now: 11 + T.cardStays + T.cardOut + T.label + 0.1), "done after the notch's word")
        suite.expect(!T.accepts(thrown, now: 11.5), "one landing per throw")

        // The charge builds with the phone's and holds once something lands; the hole swells with it.
        let charging = PocketBlackHoleClock(openedAt: 10)
        suite.expect(close(T.charged(charging, now: 10 + T.charge), 1) && T.charged(charging, now: 10) == 0, "charges over the phone's time")
        suite.expect(close(T.charged(thrown, now: 20), T.charged(thrown, now: 11)), "the charge holds at the landing")
        suite.expect(T.swell(charging, now: 10) == 1 && T.swell(charging, now: 10 + T.charge) > 1.1, "a charged hole is larger")
        suite.expect(T.strength(charging, now: 10 + T.open) < T.strength(charging, now: 10 + T.charge), "and brighter")
        suite.expect(T.strength(idle, now: 5) == 0, "no light when shut")
    }

    private static func shape(_ suite: TestSuite) {
        let notch = CGSize(width: 185, height: 32)
        let diameter = PocketBlackHoleGeometry.diameter(notch: notch)
        let shut = PocketBlackHoleGeometry.hole(notch: notch, centerX: 300, openness: 0)
        suite.expect(shut.rect == CGRect(x: 207.5, y: 0, width: 185, height: 32), "shut: the notch itself")
        let open = PocketBlackHoleGeometry.hole(notch: notch, centerX: 300, openness: 1)
        suite.expect(abs(open.rect.width - diameter) < 0.001 && abs(open.rect.height - diameter) < 0.001
                     && abs(open.radius - diameter / 2) < 0.001, "open: a circle")
        suite.expect(abs(open.rect.midY - 16) < 0.001 && abs(open.rect.midX - 300) < 0.001, "centred on the notch")
        // The circle covers the notch's corners.
        let corner = CGPoint(x: 300 + 92.5, y: 32)
        suite.expect(hypot(corner.x - 300, corner.y - 16) < diameter / 2, "swallows the whole notch")
    }

    private static func words(_ suite: TestSuite) {
        suite.expect(PocketLandingText.title(of: "\n  first line \nsecond") == "first line", "the first line")
        suite.expect(PocketLandingText.title(of: " \n ") == "Text", "blank says Text")
        let long = PocketLandingText.title(of: String(repeating: "a", count: 60))
        suite.expect(long.count == 40 && long.hasSuffix("…"), "long lines are shortened")
        suite.expect(PocketLandingText.link(URL(string: "https://satuvisual.id/x")!).title == "satuvisual.id", "a link by its host")
        let folder = URL(fileURLWithPath: "/tmp/Pocket")
        let photo = PocketLandingText.saved("a.jpg", photo: true, in: folder)
        suite.expect(photo.kind == .photo && photo.file?.path == "/tmp/Pocket/a.jpg", "a photo keeps its file for the thumbnail")
        suite.expect(PocketLandingText.saved("b.pdf", photo: false, in: folder).file == nil, "a file shows an icon")
    }
}
