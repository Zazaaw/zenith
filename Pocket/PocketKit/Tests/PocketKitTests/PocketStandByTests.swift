// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite("StandBy")
struct PocketStandByTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func question(_ id: String) -> PocketMacState.AgentQuestion {
        PocketMacState.AgentQuestion(id: id, project: "zenith", tool: "Bash", detail: "ls", askedAt: now)
    }

    private func song(playing: Bool, title: String = "Membasuh") -> PocketMacState.NowPlaying {
        PocketMacState.NowPlaying(title: title, artist: "Hindia", playing: playing)
    }

    @Test func clockSplitAndMacAlwaysShow() {
        #expect(PocketStandBy.pages(nil, batteries: 0) == [.clock, .split, .mac])
    }

    @Test func pagesShowWithSomethingOnThem() {
        var state = PocketMacState(macName: "Mac")
        state.nowPlaying = song(playing: false)
        state.coding = PocketMacState.Coding(seconds: 60)
        state.nextPrayer = PocketMacState.Prayer(name: "Maghrib", at: now)
        #expect(PocketStandBy.pages(state, batteries: 2) == PocketStandByPage.allCases)
        state.coding = PocketMacState.Coding(seconds: 0)
        #expect(!PocketStandBy.pages(state, batteries: 2).contains(.focus))
        state.questions = [question("a")]
        #expect(PocketStandBy.pages(state, batteries: 0).contains(.focus))
        #expect(!PocketStandBy.pages(state, batteries: 0).contains(.batteries))
    }

    @Test func startsOnTheChosenPageWhenItIsThere() {
        #expect(PocketStandBy.start(chosen: "mac", pages: [.clock, .split, .mac]) == .mac)
        #expect(PocketStandBy.start(chosen: "music", pages: [.clock, .split, .mac]) == .clock)
        #expect(PocketStandBy.start(chosen: nil, pages: [.clock]) == .clock)
        #expect(PocketStandBy.start(chosen: "nonsense", pages: [.clock]) == .clock)
    }

    @Test func aNewQuestionJumpsToFocus() {
        var old = PocketMacState(macName: "Mac")
        old.questions = [question("a")]
        var new = old
        #expect(PocketStandBy.jump(from: old, to: new) == nil)
        new.questions = [question("a"), question("b")]
        #expect(PocketStandBy.jump(from: old, to: new) == .focus)
        new.nowPlaying = song(playing: true)
        #expect(PocketStandBy.jump(from: old, to: new) == .focus, "a question comes before music")
    }

    @Test func musicStartingJumpsButTheNextSongDoesNot() {
        var old = PocketMacState(macName: "Mac")
        var new = old
        new.nowPlaying = song(playing: true)
        #expect(PocketStandBy.jump(from: old, to: new) == .music)
        old.nowPlaying = song(playing: false)
        #expect(PocketStandBy.jump(from: old, to: new) == .music, "unpausing counts")
        old.nowPlaying = song(playing: true, title: "Evaluasi")
        #expect(PocketStandBy.jump(from: old, to: new) == nil)
    }

    @Test func noJumpWithoutAnEarlierState() {
        var new = PocketMacState(macName: "Mac")
        new.questions = [question("a")]
        #expect(PocketStandBy.jump(from: nil, to: new) == nil)
    }

    @Test func settlesWhenTheReasonPasses() {
        var state = PocketMacState(macName: "Mac")
        state.questions = [question("a")]
        state.nowPlaying = song(playing: true)
        #expect(!PocketStandBy.settled(.focus, state: state))
        #expect(!PocketStandBy.settled(.music, state: state))
        state.questions = []
        state.nowPlaying = song(playing: false)
        #expect(PocketStandBy.settled(.focus, state: state))
        #expect(PocketStandBy.settled(.music, state: state))
        #expect(PocketStandBy.settled(.clock, state: nil))
    }

    @Test func dayFraction() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
        let six = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 6))!
        #expect(PocketStandBy.dayFraction(noon, calendar: calendar) == 0.5)
        #expect(PocketStandBy.dayFraction(six, calendar: calendar) == 0.25)
    }

    @Test func timelineSpacesPrayersEvenly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: hour, minute: minute))!
        }
        let times = [at(4, 30), at(12), at(15, 30), at(18), at(19)]
        #expect(PocketStandBy.timeline(at(12), times: times, calendar: calendar) == 0.3, "on a prayer: its slot")
        #expect(abs(PocketStandBy.timeline(at(18, 30), times: times, calendar: calendar) - 0.8) < 0.0001, "halfway between two")
        #expect(PocketStandBy.timeline(at(0), times: times, calendar: calendar) == 0)
        #expect(PocketStandBy.timeline(at(21, 30), times: times, calendar: calendar) > 0.9)
        #expect(PocketStandBy.timeline(at(6), times: [], calendar: calendar) == 0.25, "no prayers: the day")
    }

    @Test func spelledWaits() {
        #expect(PocketStandBy.spelled(seconds: 2 * 3600 + 9 * 60) == "2 hours 9 minutes")
        #expect(PocketStandBy.spelled(seconds: 3600) == "1 hour")
        #expect(PocketStandBy.spelled(seconds: 3600 + 60) == "1 hour 1 minute")
        #expect(PocketStandBy.spelled(seconds: 45 * 60) == "45 minutes")
        #expect(PocketStandBy.spelled(seconds: 20) == "a minute")
        #expect(PocketStandBy.spelled(seconds: 89) == "2 minutes", "rounds up, never says less than is left")
    }
}
