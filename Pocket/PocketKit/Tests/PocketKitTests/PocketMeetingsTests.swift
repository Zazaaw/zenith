// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite("Meetings")
struct PocketMeetingsTests {
    typealias Words = PocketMeetingsPresentation
    let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }()
    func at(_ day: Int, _ hour: Int = 10, month: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
    var meeting: PocketMeeting {
        PocketMeeting(id: "a", began: at(30), seconds: 58, levels: [0.1, 0.4, 0.2, 0.2],
                      lines: [.init(at: 4, text: "Kita mulai."), .init(at: 11, text: "Fotonya kebesaran."), .init(at: 45, text: "Rabu ya, Faiz.")])
    }

    @Test("GPT gets the day and every line with its second")
    func text() {
        let text = PocketMeetingFormat.text(meeting, calendar: calendar)
        #expect(text == "Held on Wednesday 2026-12-30.\n[4] Kita mulai.\n[11] Fotonya kebesaran.\n[45] Rabu ya, Faiz.")
        var long = meeting
        long.lines = (0..<6000).map { .init(at: Double($0), text: String(repeating: "kata ", count: 8)) }
        long.lines.append(.init(at: 6000, text: "yang terakhir"))
        let thin = PocketMeetingFormat.text(long, calendar: calendar)
        #expect(thin.utf8.count <= PocketMeetingFormat.maxBytes)
        #expect(thin.contains("[0]") && thin.hasSuffix("[6000] yang terakhir"))
    }

    @Test("Notes are read, moved onto their lines, and mine are marked")
    func notes() throws {
        let reply = """
        Here: {"title":"Website revision","bold":"Smaller photo.","rest":"","points":[{"text":"The photo is too big","at":"[13]"},{"text":""}],
        "decisions":[],"tasks":[{"text":"Fix the home page","at":47,"day":"2027-01-06","who":"mas Faiz"},{"text":"Look at it","at":999,"day":"soon","who":""}]}
        """
        let answer = PocketAskFormat.parse(reply, kind: .meeting, looks: [])
        let found = try #require(answer?.meeting)
        var meeting = meeting
        meeting.take(found, me: "Faiz")
        #expect(meeting.name == "Website revision")
        #expect(meeting.notes?.points == [.init(text: "The photo is too big", at: 11)])
        #expect(meeting.notes?.tasks.map(\.mine) == [true, false])
        #expect(meeting.notes?.tasks.map(\.at) == [45, 45])
        #expect(meeting.notes?.tasks.map(\.day) == ["2027-01-06", nil])
        #expect(meeting.mine == 1 && meeting.open == 2)
        #expect(PocketMeetingFormat.parse("{}") == nil && PocketMeetingFormat.parse("no") == nil)
        #expect(!PocketMeetingNotes.same("Rina", "Faiz") && !PocketMeetingNotes.same("", "") && !PocketMeetingNotes.same("Faizal", "Faiz"))
    }

    @Test("A question without a picture survives the trip")
    func wire() throws {
        let ask = PocketAsk(kind: .meeting, text: "[4] Halo")
        #expect(try JSONDecoder().decode(PocketAsk.self, from: JSONEncoder().encode(ask)) == ask)
        let old = Data(#"{"kind":"caption","jpeg":"AQI=","looks":[]}"#.utf8)
        #expect(try JSONDecoder().decode(PocketAsk.self, from: old).text == nil)
    }

    @Test("Words become lines at a full stop, or when a line is long")
    func lines() {
        let words: [PocketMeeting.Line] = [.init(at: 1, text: "Oke,"), .init(at: 1.4, text: " kita mulai."), .init(at: 3, text: " Terus"), .init(at: 3.5, text: " gimana")]
        #expect(PocketMeetingFormat.lines(words) == [.init(at: 1, text: "Oke, kita mulai."), .init(at: 3, text: "Terus gimana")])
        #expect(PocketMeetingFormat.lines((0..<60).map { .init(at: Double($0), text: " kata") }, most: 50).count == 6)
        #expect(PocketMeetingFormat.lines([]).isEmpty)
    }

    @Test("Moments, bars and clocks")
    func moments() {
        #expect(meeting.line(at: 12)?.at == 11 && meeting.line(at: 0)?.at == 4)
        #expect(meeting.end(of: 4) == 11 && meeting.end(of: 11) == 31 && meeting.end(of: 45) == 58)
        #expect(meeting.bars(2)[0] == 1 && meeting.bars(19).count == 19)
        #expect(PocketMeeting(began: at(1)).bars(3) == [0.12, 0.12, 0.12])
        #expect(Words.clock(45) == "00.45" && Words.clock(3727) == "1.02.07")
        #expect(Words.length(20) == "under a minute" && Words.length(58 * 60) == "58 minutes" && Words.length(5400) == "1 hour 30 min")
        #expect(Words.date("2026-02-30", calendar: calendar) == nil)
    }

    @Test("The sentence on top")
    func hero() {
        let now = at(30, 21)
        #expect(Words.hero([], now: now, calendar: calendar).0 == "Record the meeting. Keep the tasks.")
        var a = meeting
        a.notes = .init(tasks: [.init(text: "x", at: 1, mine: true), .init(text: "y", at: 1, mine: true), .init(text: "z", at: 1)])
        #expect(Words.hero([a], now: now, calendar: calendar) == ("2 tasks from meetings.", "Both are from today."))
        var b = a; b.id = "b"; b.began = at(28)
        #expect(Words.hero([a, b], now: now, calendar: calendar) == ("4 tasks from meetings.", "The oldest is from Monday."))
        a.notes?.tasks[0].done = true; a.notes?.tasks[1].done = true
        #expect(Words.hero([a], now: now, calendar: calendar) == ("Nothing on you.", "1 task is with someone else."))
        a.notes?.tasks[2].done = true
        #expect(Words.hero([a], now: now, calendar: calendar) == ("No tasks left.", "Every meeting is done with."))
        #expect(Words.left(a) == "Nothing left" && Words.when(a, now: now, calendar: calendar) == "Today, 1 minute")
        #expect(Words.hero(meeting, now: now, calendar: calendar).1 == "Zenith on your Mac asks GPT for them.")
        #expect(Words.name(meeting, calendar: calendar) == "Morning meeting")
    }

    @Test("A task's small line")
    func detail() {
        let now = at(30, 21)
        #expect(Words.detail(.init(text: "x", at: 0, day: "2027-01-01", mine: true), now: now, calendar: calendar) == "Friday, yours")
        #expect(Words.detail(.init(text: "x", at: 0, who: "Rina"), now: now, calendar: calendar) == "Rina")
        #expect(Words.detail(.init(text: "x", at: 0), now: now, calendar: calendar) == "No name said")
        var a = meeting
        a.notes = .init(bold: "Done.", tasks: [.init(text: "Fix it", at: 1, day: "2027-01-01", who: "Faiz")])
        #expect(Words.share(a, now: now, calendar: calendar) == "Morning meeting\nToday, 1 minute\n\nDone.\n\nTasks\n- Fix it (Friday, Faiz)")
    }
}
