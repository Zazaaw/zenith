// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketMotorTests {
    typealias Words = PocketMotorPresentation
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }()
    private func day(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "T10:00:00+07:00")! }

    @Test func nothingIsMadeUp() {
        let now = day("2026-12-30"), m = PocketMotor()
        #expect(Words.hero(m, now: now, calendar: calendar).bold == "How far has it gone?" && m.nudges(now: now, calendar: calendar).isEmpty && m.fuel(now: now) == nil && Words.bars(nil) == 0)
        #expect(Words.next(m, now: now, calendar: calendar).map(\.when) == ["Not checked here yet", "Counts from your next change", "Pick the month"])
        var none = m
        let counted = none.changedOil(at: now)
        #expect(!counted && none.oil.isEmpty)
    }

    @Test func oilCountsFromTheChange() {
        var m = PocketMotor(); let now = day("2027-01-10")
        m.read(48_215, at: day("2026-12-30"))
        #expect(Words.hero(m, now: now, calendar: calendar) == .init(bold: "48,215 km so far.", rest: "Oil counts from your next change."))
        m.changedOil(at: day("2026-12-30"))
        m.read(48_515, at: day("2027-01-09"))
        #expect(m.oilLeft == 3700 && Words.hero(m, now: now, calendar: calendar).bold == "Oil in 3,700 km.")
        // 30 km a day: 3,700 km is 123 days, past the four months.
        #expect(abs(m.pace(now: now)! - 30) < 0.01 && m.oilDue(now: now, calendar: calendar) == day("2027-04-30"))
        m.read(49_715, at: day("2027-01-19"))
        #expect(m.oilDue(now: now, calendar: calendar)! < day("2027-02-25"))
        m.read(52_271, at: day("2027-02-10"))
        #expect(Words.hero(m, now: day("2027-02-10"), calendar: calendar) == .init(bold: "Time for new oil.", rest: "It has done its 4,000 km."))
        m.changedOil(at: day("2027-02-11"))
        #expect(m.oilLeft == 4000 && m.oil.count == 2)
        #expect(Words.hero(m, now: day("2027-06-20"), calendar: calendar).rest == "It has been 4 months.")
    }

    @Test func aLowerReadingCorrects() {
        var m = PocketMotor()
        m.read(48_215, at: day("2026-12-30")); m.read(66_215, at: day("2027-01-05")); m.read(48_371, at: day("2027-01-06"))
        #expect(m.readings.map(\.km) == [48_215, 48_371])
    }

    @Test func fuelIsAGuessByDays() {
        var m = PocketMotor(); m.usual = 4.8
        m.filled(4.8, at: day("2026-12-26"))
        #expect(abs(m.fuel(now: day("2026-12-30"))! - 3.0 / 7) < 0.001 && Words.card(.fuel, m, now: day("2026-12-30"), calendar: calendar) == .init(bold: "About half", rest: "Filled 4 days ago. It lasts you about a week."))
        #expect(Words.bars(1) == 6 && Words.bars(0.01) == 1 && Words.bars(0) == 0 && m.fuel(now: day("2027-02-01")) == 0)
        for date in ["2026-12-31", "2027-01-05", "2027-01-10"] { m.filled(4.8, at: day(date)) }
        #expect(m.tankDays == 5)
        m.filled(2.4, at: day("2027-01-15"))
        #expect(m.fuel(now: day("2027-01-15")) == 0.5)
        m.undoFill()
        #expect(m.fills.count == 4)
    }

    @Test func remindsOnTheDay() {
        var m = PocketMotor(); let now = day("2026-12-30")
        m.plate = day("2027-08-01"); m.air = day("2026-11-20"); m.read(48_215, at: now); m.changedOil(at: now)
        let all = Dictionary(uniqueKeysWithValues: m.nudges(now: now, calendar: calendar).map { ($0.id, $0) })
        #expect(calendar.dateComponents([.year, .month, .day, .hour], from: all["plate"]!.at) == DateComponents(year: 2027, month: 7, day: 1, hour: 9))
        // Air was due already: tomorrow morning, not in the past.
        #expect(calendar.dateComponents([.month, .day, .hour], from: all["air"]!.at) == DateComponents(month: 12, day: 31, hour: 9))
        m.plateEarly = true
        #expect(calendar.component(.month, from: m.plateNudge(calendar: calendar)!) == 6)
        #expect(!m.nudges(now: day("2027-10-01"), calendar: calendar).contains { $0.id == "plate" })
        let next = Words.next(m, now: now, calendar: calendar)
        #expect(next.map(\.title) == ["Tyre air", "New oil", "New plate"] && next[0].due && next.map(\.when) == ["Now", "At 52,215 km", "August 2027"])
        #expect(Words.hero(m, now: now, calendar: calendar).rest == "The tyres could use a look.")
    }

    @Test func readsTheOdometer() {
        // What text recognition really made of a photo of one.
        #expect(Words.odometer(["48215.8 km"], after: nil) == 48_215 && Words.odometer(["482158 km"], after: nil) == 48_215)
        #expect(Words.odometer(["48215,8 k"], after: 48_000) == 48_215 && Words.odometer(["4 82158"], after: 48_000) == 48_215 && Words.odometer(["482155"], after: 48_215) == 48_215)
        #expect(Words.odometer(["12158 L"], after: nil) == nil && Words.odometer(["$12158 L"], after: 48_000) == nil && Words.odometer(["140", "160", "8hhELS"], after: nil) == nil)
        // Two different numbers: neither.
        #expect(Words.odometer(["482158", "483158"], after: 48_000) == nil)
        #expect(Words.typed("48.215") == 48_215 && Words.typed("48,215 km") == 48_215 && Words.typed("48215.8") == 48_215 && Words.typed("") == nil && Words.typed("abc") == nil)
    }

    @Test func survivesAnOlderFile() throws {
        let m = try JSONDecoder().decode(PocketMotor.self, from: Data(#"{"usual":4.8}"#.utf8))
        #expect(m.usual == 4.8 && m.km == nil && m.plate == nil)
        var full = m; full.read(100, at: day("2027-01-01")); full.changedOil(at: day("2027-01-01")); full.filled(4, at: day("2027-01-01"))
        #expect(try JSONDecoder().decode(PocketMotor.self, from: JSONEncoder().encode(full)) == full)
    }
}
