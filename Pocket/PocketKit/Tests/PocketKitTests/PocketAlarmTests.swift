// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

struct PocketAlarmTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }
    /// 30 December 2026 is a Wednesday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
    private var set: PocketAlarm { var alarm = PocketAlarm(); alarm.on = true; return alarm }

    @Test func itRingsOnItsDays() {
        #expect(set.next(3, after: at(30, 21, 40), calendar: calendar) == [at(31, 6, 30), at(32, 6, 30), at(35, 6, 30)])
        #expect(set.next(after: at(30, 6, 30), calendar: calendar) == [at(31, 6, 30)])
        #expect(set.next(after: at(30, 6), calendar: calendar) == [at(30, 6, 30)])
        var off = set; off.on = false; #expect(off.next(after: at(30, 6), calendar: calendar).isEmpty)
        var none = set; none.days = []; #expect(none.next(after: at(30, 6), calendar: calendar).isEmpty)
        var once = set; once.days = [7]; #expect(once.next(2, after: at(30, 6), calendar: calendar) == [at(34, 6, 30), at(41, 6, 30)])
    }

    @Test func itComesBackEveryTwoMinutes() {
        let night = set.plan(at: at(30, 21), calendar: calendar)
        #expect(night.count == PocketAlarm.ahead * PocketAlarm.rings); #expect(Set(night).count == night.count)
        #expect(Array(night.prefix(5)) == set.next(5, after: at(30, 21), calendar: calendar)); #expect(night[5] == at(31, 6, 32))
        let ringing = set.plan(at: at(31, 6, 33), calendar: calendar)
        #expect(Array(ringing.prefix(3)) == [at(31, 6, 34), at(31, 6, 36), at(31, 6, 38)]); #expect(ringing.count == 60)
    }

    @Test func itStillRingsAfterItsTenRings() {
        #expect(set.plan(at: at(31, 7, 5), calendar: calendar).first == at(31, 7, 6))
        #expect(set.waiting(at: at(31, 9, 29), calendar: calendar) == at(31, 6, 30)); #expect(set.waiting(at: at(31, 9, 31), calendar: calendar) == nil)
    }

    @Test func onlyTheProofEndsIt() {
        var alarm = set
        #expect(alarm.waiting(at: at(31, 6, 29), calendar: calendar) == nil)
        #expect(alarm.ring(at: at(31, 6, 30), calendar: calendar) == 1); #expect(alarm.ring(at: at(31, 6, 34), calendar: calendar) == 3)
        alarm.setOut(at: at(31, 6, 34))
        #expect(alarm.plan(at: at(31, 6, 35), calendar: calendar).first == at(31, 6, 37))
        let morning = alarm.up(at: at(31, 6, 36), calendar: calendar)
        #expect(morning == .init(due: at(31, 6, 30), up: at(31, 6, 36), rings: 3))
        #expect(alarm.waiting(at: at(31, 6, 40), calendar: calendar) == nil); #expect(alarm.plan(at: at(31, 6, 40), calendar: calendar).first == at(32, 6, 30))
        let again = alarm.up(at: at(31, 6, 41), calendar: calendar); #expect(again == nil)
    }

    @Test func theDaysOffDoNotBreakARow() {
        var alarm = set
        for day in [31, 32, 35] { _ = alarm.up(at: at(day, 6, 31), calendar: calendar) }
        #expect(alarm.streak(calendar: calendar) == 3)
        _ = alarm.up(at: at(37, 6, 31), calendar: calendar)
        #expect(alarm.streak(calendar: calendar) == 1)
        #expect(PocketAlarm().streak() == 0)
    }

    @Test func itSaysWhen() {
        let now = at(30, 21, 40)
        let hero = PocketAlarmPresentation.hero(set, now: now, calendar: calendar); #expect(hero == ("Up at 06.30.", "8 h 50 min from now."))
        #expect(PocketAlarmPresentation.hero(PocketAlarm(), now: now, calendar: calendar).bold == "No alarm tonight.")
        #expect(PocketAlarmPresentation.caption(set, now: now, calendar: calendar) == "06.30 tomorrow"); #expect(PocketAlarmPresentation.caption(set, now: at(32, 9), calendar: calendar) == "06.30, Monday")
        #expect(PocketAlarmPresentation.hero(set, now: at(32, 9), calendar: calendar).rest == "On Monday.")
    }

    @Test func itWarnsBeforeTheAppRunsOut() {
        #expect(PocketAlarmPresentation.warning(set, appExpiresAt: at(31, 12), now: at(30, 21), calendar: calendar) != nil)
        #expect(PocketAlarmPresentation.warning(set, appExpiresAt: at(35, 12), now: at(30, 21), calendar: calendar) == nil)
        #expect(PocketAlarmPresentation.warning(PocketAlarm(), appExpiresAt: at(31, 1), now: at(30, 21), calendar: calendar) == nil)
    }

    @Test func theDialGoesOnPastTwelve() {
        #expect(PocketAlarmPresentation.snapped(PocketAlarmPresentation.turn(715, by: 5)) == 725); #expect(PocketAlarmPresentation.snapped(-8) == 1430); #expect(PocketAlarmPresentation.snapped(1441) == 0)
    }

    @Test func theSkyFollowsTheHour() {
        for minute in stride(from: 0, to: 1440, by: 5) { let sky = PocketAlarmPresentation.sky(minute); #expect((sky.top + sky.bottom).allSatisfy { (0...1).contains($0) }) }
        #expect(PocketAlarmPresentation.sky(390).top.map { Int(($0 * 255).rounded()) } == [0x86, 0xA3, 0xDB])
    }
}
