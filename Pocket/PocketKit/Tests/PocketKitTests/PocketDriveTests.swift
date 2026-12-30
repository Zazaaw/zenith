// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketDriveTests {
    private let secret = String(repeating: "aB3_", count: 10)
    private var utc: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }
    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func readsOnlyItsOwnCode() {
        #expect(PocketDriveKey(code: "zenith-files://connect?host=files.example.dev&key=\(secret)")?.host == "files.example.dev")
        for code in ["https://connect?host=files.example.dev&key=\(secret)", "zenith-files://other?host=files.example.dev&key=\(secret)",
                     "zenith-files://connect?host=files.example.dev&key=short", "zenith-files://connect?host=localhost&key=\(secret)",
                     "zenith-files://connect?host=a@files.example.dev&key=\(secret)", "zenith-files://connect?host=files.example.dev/x&key=\(secret)",
                     "zenith-files://connect?key=\(secret)", ""] { #expect(PocketDriveKey(code: code) == nil, "\(code)") }
    }

    @Test func asksOverHTTPSWithTheKeyInAHeader() throws {
        let key = try #require(PocketDriveKey(code: "zenith-files://connect?host=files.example.dev&key=\(secret)"))
        let request = try #require(key.request("GET", "drive", query: ["q": "a & b"]))
        #expect(request.url?.absoluteString == "https://files.example.dev/desk/drive?q=a%20%26%20b")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret)
        #expect(request.url?.absoluteString.contains(secret) == false)
    }

    @Test func readsWhatTheServerSends() throws {
        let folder = try JSONDecoder().decode(PocketDriveFolder.self, from: Data(#"{"id":"r","name":"My Drive","up":null,"files":[{"id":"a","name":"Cover.final.jpg","folder":false,"kind":"JPG","size":2400000,"look":true,"at":"2026-12-30T02:44:41.123Z"},{"id":"b","name":"Logos v1.2 final","folder":true,"kind":"FOLDER","size":0,"look":false,"at":null}]}"#.utf8))
        #expect(folder.files[0].changed != nil && folder.files[1].changed == nil)
        #expect(PocketDrivePresentation.title(folder.files[0]) == "Cover.final" && PocketDrivePresentation.title(folder.files[1]) == "Logos v1.2 final")
        #expect(PocketDrivePresentation.meta(folder.files[0]) == "JPG, 2.4 MB" && PocketDrivePresentation.meta(folder.files[1]) == "Folder")
        let link = try JSONDecoder().decode(PocketDriveLink.self, from: Data(#"{"id":"x","title":"T","root":"r","folder":1,"view":"stack","made":1,"until":null,"shut":0,"url":"u"}"#.utf8))
        #expect(link.view == .stack && link.isOpen(now: .now))
    }

    @Test func changesSayOnlyWhatChanged() throws {
        let now = Date(timeIntervalSince1970: 1000)
        func text(_ change: PocketDriveChange) throws -> String { String(decoding: try #require(change.body(now: now, calendar: utc)), as: UTF8.self) }
        #expect(try text(.init(life: .always)) == #"{"until":null}"#)
        #expect(try text(.init(life: .days(7))) == #"{"until":605800000}"#)
        #expect(try text(.init(shut: true)) == #"{"shut":true}"#)
        #expect(try text(.init(root: "r", title: " ID cards \n", view: .list)) == #"{"root":"r","title":"ID cards","view":"list"}"#)
    }

    @Test func aPickedDayCountsToItsEnd() {
        let end = PocketDriveLife.date(at("2027-01-06T09:00:00Z")).closes(from: .now, calendar: utc)
        #expect(end == at("2027-01-06T23:59:59Z"))
    }

    @Test func saysWhenALinkCloses() {
        let now = at("2026-12-30T10:00:00Z")
        func line(_ end: String?, shut: Int = 0) -> String {
            PocketDrivePresentation.line(.init(id: "x", title: "T", root: "r", made: 0, until: end.map { Int64(at($0).timeIntervalSince1970 * 1000) }, shut: shut), now: now, calendar: utc)
        }
        #expect(line(nil) == "Open, no end date" && line(nil, shut: 1) == "Closed" && line("2026-12-30T09:00:00Z") == "Closed by itself")
        #expect(line("2026-12-30T10:20:00Z") == "Closes within the hour" && line("2026-12-30T11:30:00Z") == "Closes in 1 hour")
        #expect(line("2026-12-31T12:00:00Z") == "Closes tomorrow" && line("2027-01-06T10:00:00Z") == "Closes in 7 days")
    }

    @Test func aLinkThatAsksSaysWhoAnswered() {
        let now = at("2026-12-30T10:00:00Z")
        func row(_ review: Int?, _ answers: Int?, _ fresh: Int?) -> String {
            PocketDrivePresentation.row(.init(id: "x", title: "T", root: "r", made: 0, until: nil, review: review, answers: answers, fresh: fresh), now: now, calendar: utc)
        }
        #expect(row(nil, nil, nil) == "Open, no end date" && row(0, 0, 0) == "Open, no end date")
        #expect(row(1, 0, 0) == "No answer yet. Open, no end date" && row(1, 3, 0) == "3 answers. Open, no end date")
        #expect(row(1, 3, 1) == "1 new answer. Open, no end date" && row(0, 2, 2) == "2 new answers. Open, no end date")
        #expect(PocketDrivePresentation.caption(linked: true, open: 2, fresh: 1) == "1 new answer" && PocketDrivePresentation.caption(linked: true, open: 2, fresh: 0) == "2 links open")
    }

    @Test func readsAnAnswerPictureByPicture() throws {
        let json = #"{"id":"a","by":"Dita","at":1798624800000,"seen":0,"picks":[{"f":"1","n":"One.png"},{"f":"2","n":"Two.png"}],"notes":[{"f":"3","n":"Three.png","x":10,"y":20.5,"t":"Bigger"},{"f":"1","n":"One.png","x":1,"y":2,"t":"Yes"},{"f":"3","n":"Three.png","x":90,"y":80,"t":"Softer"}]}"#
        var answer = try JSONDecoder().decode(PocketDriveAnswer.self, from: Data(json.utf8))
        #expect(answer.marked.map(\.name) == ["Three", "One"] && answer.marked[0].notes.map(\.t) == ["Bigger", "Softer"])
        #expect(PocketDrivePresentation.said(answer, most: 3) == "Dita picked 2 of 3." && PocketDrivePresentation.said(answer, most: 0) == "Dita picked 2.")
        // The limit was lowered after they answered.
        #expect(PocketDrivePresentation.said(answer, most: 1) == "Dita picked 2.")
        answer.picks.removeLast(); answer.by = ""
        #expect(PocketDrivePresentation.said(answer, most: 1) == "Someone picked one.")
        answer.picks = []
        #expect(PocketDrivePresentation.said(answer, most: 3) == "Someone left 3 notes.")
    }

    @Test func oldAndNewLinksBothRead() throws {
        let old = #"{"id":"x","title":"T","root":"r","folder":1,"view":"grid","made":1,"until":null,"shut":0}"#
        let new = #"{"id":"x","title":"T","root":"r","folder":1,"view":"grid","made":1,"until":null,"shut":0,"review":1,"most":3,"answers":2,"fresh":1}"#
        let first = try JSONDecoder().decode(PocketDriveLink.self, from: Data(old.utf8)), second = try JSONDecoder().decode(PocketDriveLink.self, from: Data(new.utf8))
        #expect(!first.asks && first.fresh == nil && second.asks && second.most == 3 && second.fresh == 1)
    }

    @Test func countsRoomAsGoogleDoes() {
        let giga: Int64 = 1_073_741_824, sentence = PocketDrivePresentation.sentence(.init(limit: 5 * 1024 * giga, used: 423 * giga))
        #expect(sentence.value == "4.6 TB free" && sentence.rest == "423 GB of your Google Drive is in use." && sentence.tone == .plain)
        #expect(PocketDrivePresentation.sentence(.init(limit: 15 * giga, used: 15 * giga - giga / 2)).tone == .attention)
        #expect(PocketDrivePresentation.size(0) == "" && PocketDrivePresentation.size(400) == "1 KB" && PocketDrivePresentation.size(126_000_000) == "126 MB")
        #expect(PocketDrivePresentation.caption(linked: true, open: 1) == "1 link open")
    }

    @Test func aFrontAndABackAreOneCard() {
        func file(_ name: String, look: Bool = true, ratio: Double? = 0.63) -> PocketDriveItem { .init(id: name, name: name, kind: "PNG", look: look, ratio: ratio) }
        let cards = PocketDriveCard.all([.init(id: "f", name: "Old back", folder: true, kind: "FOLDER"), file("raka belakang.png"), file("raka depan.png"),
                                         file("Sekar_Front.png"), file("Sekar_back.png"), file("bimo depan.png"), file("depan.png"), file("note back.png", look: false, ratio: nil)])
        #expect(cards.map(\.name) == ["Old back", "Raka", "Sekar", "bimo depan", "depan", "note back"])
        #expect(cards[1].front.name == "raka depan.png" && cards[1].back?.name == "raka belakang.png")
        #expect(PocketDrivePresentation.inside(cards) == "1 folder and 2 cards with a front and back and 3 more files")
        #expect(PocketDrivePresentation.inside([]) == "Nothing in it yet")
        #expect(PocketDriveCard.shape(cards) == 0.63 && PocketDriveCard.shape([]) == nil)
        // The same name twice: only one of each side is taken, and nothing disappears.
        var again = file("raka depan.png"); again.id = "second"
        #expect(PocketDriveCard.all([file("raka depan.png"), file("raka belakang.png"), again]).map(\.id) == ["raka depan.png", "second"])
    }
}
