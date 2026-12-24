// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

/// GPT's replies to Pocket Camera, read into the fields the phone shows.
struct PocketAskTests {
    let looks = ["Natural", "Classic Chrome", "Velvia", "Acros"]

    @Test func readsAShotSuggestion() {
        let reply = #"{"tip": "Step left so the light falls on her face.", "look": "classic chrome", "exposure": -0.4}"#
        let answer = PocketAskFormat.parse(reply, kind: .shot, looks: looks)
        #expect(answer?.tip == "Step left so the light falls on her face.")
        #expect(answer?.look == "Classic Chrome")
        #expect(answer?.exposure == -1.0 / 3)
    }

    @Test func readsJSONInsideAFence() {
        let reply = "Here you go:\n```json\n{\"title\": \"Sore di pantai\", \"caption\": \"Ombak pelan dan langit jingga.\"}\n```"
        let answer = PocketAskFormat.parse(reply, kind: .caption, looks: [])
        #expect(answer?.title == "Sore di pantai")
        #expect(answer?.caption == "Ombak pelan dan langit jingga.")
        #expect(answer?.tip == nil)
    }

    @Test func dropsALookTheCameraHasnt() {
        let reply = #"{"tip": "Fine as it is.", "look": "Portra 400", "exposure": 0}"#
        let answer = PocketAskFormat.parse(reply, kind: .shot, looks: looks)
        #expect(answer?.look == nil)
        #expect(answer?.exposure == 0)
    }

    @Test func clampsExposure() {
        let answer = PocketAskFormat.parse(#"{"exposure": "5"}"#, kind: .shot, looks: looks)
        #expect(answer?.exposure == 2)
    }

    @Test func noJSONIsNoAnswer() {
        #expect(PocketAskFormat.parse("Sorry, I can't help.", kind: .shot, looks: looks) == nil)
        #expect(PocketAskFormat.parse(#"{"tip": "  "}"#, kind: .shot, looks: looks) == nil)
    }

    @Test func titlesBecomeSafeFileNames() {
        #expect(PocketAskFormat.fileName("Kopi: pagi/di \"teras\"") == "Kopi pagi di teras")
        #expect(PocketAskFormat.fileName("  ..dots.. ") == "dots")
        #expect(PocketAskFormat.fileName(String(repeating: "a", count: 90)).count == 60)
    }

    @Test func instructionsNameTheLooksGridAndLanguage() {
        let shot = PocketAskFormat.instructions(.shot, looks: looks, language: "Indonesian", grid: true)
        #expect(shot.contains("\"Velvia\""))
        #expect(shot.contains("second is the same picture") && shot.contains("read off the grid"))
        #expect(shot.contains("Write subject and line in Indonesian"))
        #expect(!PocketAskFormat.instructions(.shot, looks: [], language: "English").contains("grid"))
        #expect(PocketAskFormat.instructions(.caption, looks: [], language: "Indonesian").contains("Indonesian"))
    }

    @Test func readsTheSubjectLineAndFrame() {
        let reply = #"{"think": "The moon is the picture.", "subject": "crescent moon", "line": "Isolate the moon above the horizon.", "frame": {"left": 55, "top": 20, "right": 85, "bottom": 50}, "look": "Velvia", "exposure": -0.3}"#
        let answer = PocketAskFormat.parse(reply, kind: .shot, looks: looks)
        #expect(answer?.subject == "crescent moon")
        #expect(answer?.line == "Isolate the moon above the horizon.")
        let crop = try? #require(answer?.crop?.rect)
        #expect(crop.map { abs($0.minX - 0.55) < 1e-9 && abs($0.minY - 0.2) < 1e-9 && abs($0.width - 0.3) < 1e-9 } == true)
        // Edges the wrong way round, in fractions, past the image.
        let odd = PocketAskFormat.parse(#"{"frame": [0.9, 0.1, 0.3, 1.0]}"#, kind: .shot, looks: [])
        #expect(odd?.crop.map { abs($0.x - 0.3) < 1e-9 && abs($0.width - 0.6) < 1e-9 } == true)
        let past = PocketAskFormat.parse(#"{"frame": {"left": "-10", "top": 0, "right": 120, "bottom": 100}}"#, kind: .shot, looks: [])
        #expect(past?.crop == PocketBox(CGRect(x: 0, y: 0, width: 1, height: 1)))
        #expect(PocketAskFormat.parse(#"{"frame": [50, 50, 52, 90]}"#, kind: .shot, looks: []) == nil)
    }

    @Test func readsTheCrop() {
        let answer = PocketAskFormat.parse(#"{"crop": [0.1, 0.2, 0.6, 0.6], "look": "Velvia", "exposure": 0}"#,
                                           kind: .shot, looks: looks)
        #expect(answer?.crop == PocketBox(CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.6)))
        let percent = PocketAskFormat.parse(#"{"crop": {"x": 10, "y": 0, "width": 95, "height": 50}}"#, kind: .shot, looks: [])
        #expect(percent?.crop?.width == 0.9) // kept inside the image
        #expect(PocketAskFormat.parse(#"{"crop": [0, 0, 0.01, 1]}"#, kind: .shot, looks: []) == nil)
    }

    @Test func roundTripsThroughTheRequest() throws {
        let request = PocketFilesRequest.ask(PocketAsk(kind: .caption, jpeg: Data([1, 2, 3]), looks: ["Natural"]))
        let data = try JSONEncoder().encode(request)
        #expect(try JSONDecoder().decode(PocketFilesRequest.self, from: data) == request)
        let reply = PocketFilesReply.Body.answer(PocketAnswer(title: "A", caption: "B"))
        #expect(try JSONDecoder().decode(PocketFilesReply.Body.self, from: JSONEncoder().encode(reply)) == reply)
    }
}
