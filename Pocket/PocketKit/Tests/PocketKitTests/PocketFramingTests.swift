// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation
import Testing
@testable import PocketKit

/// The framing guide: what the viewfinder shows of a frame, the box by
/// thirds around a subject, a box riding on its subject, and lining up.
struct PocketFramingTests {
    func close(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat = 0.001) -> Bool { abs(a - b) < tolerance }

    @Test func theViewIsTheFramesCentredCrop() {
        let frame = CGSize(width: 1440, height: 1920)
        #expect(PocketFraming.visible(frame: frame, aspect: 0.75) == CGRect(x: 0, y: 0, width: 1440, height: 1920))
        #expect(PocketFraming.visible(frame: frame, aspect: 1) == CGRect(x: 0, y: 240, width: 1440, height: 1440))
        let tall = PocketFraming.visible(frame: frame, aspect: 9.0 / 16)
        #expect(close(tall.width, 1080) && tall.height == 1920 && close(tall.minX, 180))
        // A rect in the middle of the frame stays in the middle of a square view, taller.
        let inView = PocketFraming.toView(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), frame: frame, aspect: 1)
        #expect(close(inView.midX, 0.5) && close(inView.midY, 0.5) && close(inView.height, 960.0 / 1440))
    }

    @Test func visionRectsFlip() {
        #expect(PocketFraming.flipped(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.3))
            == CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.3))
    }

    @Test func aSmallSubjectGoesOnAThird() {
        let subject = CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.1)
        let box = PocketFraming.compose(subject: subject, aspect: 0.75)
        #expect(close(box.width, box.height)) // the view's shape, normalized
        #expect(close(box.width, PocketFraming.tightest))
        // The subject's centre sits a third in from the box's left and top.
        #expect(close((subject.midX - box.minX) / box.width, 1.0 / 3, 0.01))
        #expect(close((subject.midY - box.minY) / box.height, 1.0 / 3, 0.01))
    }

    @Test func aBigSubjectFillsTheView() {
        let box = PocketFraming.compose(subject: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), aspect: 0.75)
        #expect(box == CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(PocketFraming.guide(box).lined)
    }

    @Test func theBoxStaysInsideTheView() {
        let box = PocketFraming.compose(subject: CGRect(x: 0.0, y: 0.92, width: 0.05, height: 0.05), aspect: 1)
        #expect(box.minX >= 0 && box.minY >= 0 && box.maxX <= 1.0001 && box.maxY <= 1.0001)
    }

    @Test func thePreviousBoxKeepsItsSide() {
        let subject = CGRect(x: 0.47, y: 0.47, width: 0.06, height: 0.06)
        let right = PocketFraming.compose(subject: subject, aspect: 1, previous: CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.4))
        let left = PocketFraming.compose(subject: subject, aspect: 1, previous: CGRect(x: 0.4, y: 0.3, width: 0.4, height: 0.4))
        #expect(right.midX < left.midX)
    }

    @Test func anAnchoredBoxFollowsItsSubject() {
        let subject = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let box = CGRect(x: 0.2, y: 0.3, width: 0.6, height: 0.6)
        let anchor = try! #require(PocketFraming.anchor(box, to: subject, aspect: 0.75))
        let same = PocketFraming.place(anchor, on: subject, aspect: 0.75)
        #expect(close(same.minX, box.minX) && close(same.minY, box.minY) && close(same.width, box.width))
        // The phone turned: the subject moved left, and so did the box.
        let moved = PocketFraming.place(anchor, on: subject.offsetBy(dx: -0.1, dy: 0), aspect: 0.75)
        #expect(close(moved.minX, box.minX - 0.1))
    }

    @Test func liningUp() {
        let off = PocketFraming.guide(CGRect(x: 0.4, y: 0.2, width: 0.5, height: 0.5))
        #expect(!off.centred && !off.fills && close(CGFloat(off.zoom), 2))
        #expect(close(off.offset.dx, 0.15) && close(off.offset.dy, -0.05))
        #expect(PocketFraming.guide(CGRect(x: 0.03, y: 0.03, width: 0.95, height: 0.95)).lined)
    }

    @Test func easingFollowsAndJumps() {
        let old = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        let near = PocketFraming.eased(old, towards: old.offsetBy(dx: 0.1, dy: 0), amount: 0.5)
        #expect(close(near.minX, 0.25))
        let far = CGRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4)
        #expect(PocketFraming.eased(old, towards: far) == far)
    }

    @Test func shapingKeepsTheCentre() {
        let box = PocketFraming.shaped(CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.4), aspect: 1)
        #expect(close(box.width, box.height) && close(box.midX, 0.5) && close(box.midY, 0.4))
    }
}
