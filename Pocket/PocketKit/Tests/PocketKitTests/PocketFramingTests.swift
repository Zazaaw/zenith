// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation
import simd
import Testing
@testable import PocketKit

/// The framing guide: what the viewfinder shows of a frame, a box pinned to
/// the scene as the phone turns and zooms, and lining up.
struct PocketFramingTests {
    func close(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat = 0.001) -> Bool { abs(a - b) < tolerance }

    let lens = PocketFraming.Lens(fieldOfView: 70, zoom: 1, frame: CGSize(width: 1440, height: 1920), front: false)
    let still = matrix_identity_double3x3

    /// Turned about the screen's up axis: positive turns the back camera left.
    func turned(_ radians: Double) -> simd_double3x3 {
        simd_double3x3(rows: [SIMD3(cos(radians), 0, sin(radians)), SIMD3(0, 1, 0), SIMD3(-sin(radians), 0, cos(radians))])
    }

    @Test func theViewIsTheFramesCentredCrop() {
        let frame = CGSize(width: 1440, height: 1920)
        #expect(PocketFraming.visible(frame: frame, aspect: 0.75) == CGRect(x: 0, y: 0, width: 1440, height: 1920))
        #expect(PocketFraming.visible(frame: frame, aspect: 1) == CGRect(x: 0, y: 240, width: 1440, height: 1440))
        let tall = PocketFraming.visible(frame: frame, aspect: 9.0 / 16)
        #expect(close(tall.width, 1080) && tall.height == 1920 && close(tall.minX, 180))
    }

    @Test func aPinnedBoxStaysPutWhileThePhoneDoes() throws {
        let box = CGRect(x: 0.5, y: 0.2, width: 0.4, height: 0.4)
        let pin = try #require(PocketFraming.pin(box, aspect: 0.75, lens: lens, attitude: still))
        let same = try #require(PocketFraming.place(pin, aspect: 0.75, lens: lens, attitude: still))
        #expect(close(same.minX, box.minX) && close(same.minY, box.minY) && close(same.width, box.width))
    }

    @Test func turningLeftMovesTheBoxRight() throws {
        let box = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let pin = try #require(PocketFraming.pin(box, aspect: 0.75, lens: lens, attitude: still))
        let left = try #require(PocketFraming.place(pin, aspect: 0.75, lens: lens, attitude: turned(0.1)))
        let right = try #require(PocketFraming.place(pin, aspect: 0.75, lens: lens, attitude: turned(-0.1)))
        #expect(left.midX > box.midX && right.midX < box.midX)
        #expect(close(left.midY, box.midY, 0.01))
        // Turned all the way round, it is behind the camera.
        #expect(PocketFraming.place(pin, aspect: 0.75, lens: lens, attitude: turned(.pi)) == nil)
    }

    @Test func zoomingGrowsTheBoxFromTheMiddle() throws {
        let box = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let pin = try #require(PocketFraming.pin(box, aspect: 0.75, lens: lens, attitude: still))
        var zoomed = lens
        zoomed.zoom = 2.5
        let near = try #require(PocketFraming.place(pin, aspect: 0.75, lens: zoomed, attitude: still))
        #expect(close(near.width, 1, 0.01) && close(near.midX, 0.5) && close(near.midY, 0.5))
        #expect(PocketFraming.guide(near).lined)
    }

    @Test func aBoxOffCentreZoomsOutFromTheCentre() throws {
        let box = CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.3)
        let pin = try #require(PocketFraming.pin(box, aspect: 1, lens: lens, attitude: still))
        var zoomed = lens
        zoomed.zoom = 2
        let near = try #require(PocketFraming.place(pin, aspect: 1, lens: zoomed, attitude: still))
        #expect(close(near.midX - 0.5, (box.midX - 0.5) * 2, 0.01) && close(near.width, 0.6, 0.01))
    }

    @Test func theFrontCameraKeepsItsBoxToo() throws {
        var front = lens
        front.front = true
        let box = CGRect(x: 0.1, y: 0.5, width: 0.4, height: 0.4)
        let pin = try #require(PocketFraming.pin(box, aspect: 0.75, lens: front, attitude: turned(0.3)))
        let same = try #require(PocketFraming.place(pin, aspect: 0.75, lens: front, attitude: turned(0.3)))
        #expect(close(same.midX, box.midX) && close(same.midY, box.midY))
    }

    @Test func liningUp() {
        let off = PocketFraming.guide(CGRect(x: 0.4, y: 0.2, width: 0.5, height: 0.5))
        #expect(!off.centred && !off.fills && close(CGFloat(off.zoom), 2))
        #expect(close(off.offset.dx, 0.15) && close(off.offset.dy, -0.05))
        #expect(PocketFraming.guide(CGRect(x: 0.03, y: 0.03, width: 0.95, height: 0.95)).lined)
        // Bigger than the view isn't lined up: it wants zooming out.
        let big = PocketFraming.guide(CGRect(x: -0.3, y: -0.3, width: 1.6, height: 1.6))
        #expect(big.centred && !big.fills && big.drifted)
        #expect(!PocketFraming.guide(CGRect(x: 0.04, y: 0.04, width: 0.95, height: 0.95)).drifted)
    }

    @Test func closeToALensTakesTheLens() {
        // A 13 Pro: 0.5×, 1× and 3× are device factors 1, 2 and 6.
        let lenses: [Double] = [1, 2, 6]
        #expect(PocketFraming.lensZoom(5, lenses: lenses) == 6) // 2.5×: the telephoto, a little tighter
        #expect(PocketFraming.lensZoom(5.8, lenses: lenses) == 6)
        #expect(PocketFraming.lensZoom(6.5, lenses: lenses) == 6) // 3.25×: the telephoto, a little looser
        #expect(PocketFraming.lensZoom(3.2, lenses: lenses) == 3.2) // 1.6×: no lens there
        #expect(PocketFraming.lensZoom(8, lenses: lenses) == 8)
        #expect(PocketFraming.lensZoom(1.9, lenses: lenses) == 2)
    }

    @Test func shapingKeepsTheCentre() {
        let box = PocketFraming.shaped(CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.4), aspect: 1)
        #expect(close(box.width, box.height) && close(box.midX, 0.5) && close(box.midY, 0.4))
    }
}
