// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
@testable import PocketKit
import Testing

struct PocketPowerTests {
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }()
    /// December 2026: the 28th is a Monday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func theACKnowsTheWeek() {
        let power = PocketPower()
        #expect(power.acOn(at(28, 7, 45), calendar) && !power.acOn(at(28, 8), calendar) && !power.acOn(at(28, 17, 45), calendar) && power.acOn(at(28, 18), calendar))
        #expect(power.acOn(at(27, 12), calendar) && power.acOn(at(1, 12, month: 1, year: 2027), calendar))
        // Shorter nights: seven hours is 01.00 to 08.00, and a day off gets a late start.
        let less = PocketPower(acHours: 7)
        #expect(!less.acOn(at(29, 0, 45), calendar) && less.acOn(at(29, 1), calendar) && !less.acOn(at(29, 20), calendar))
        #expect(!less.acOn(at(27, 12), calendar) && less.acOn(at(27, 17), calendar))
        #expect(PocketPower(acHours: 40).acHours == 14)
    }

    @Test func itRunsOutWhenItSaysSo() throws {
        let now = at(28, 8), power = PocketPower(readings: [.init(at: now, kwh: 10)]), forecast = try #require(power.forecast(calendar: calendar))
        // 10 hours at 0.12, then 0.72 from 18.00: 8.8 left lasts 12 h 13 m.
        let empty = try #require(forecast.empty)
        #expect(abs(empty.timeIntervalSince(at(29, 6, 13))) < 60)
        #expect(abs(forecast.left(at: at(28, 18)) - 8.8) < 0.001 && forecast.left(at: now - 60) == 10 && forecast.left(at: at(30, 1)) == 0)
        #expect(abs(forecast.left(at: at(28, 9, 7)) - (10 - 0.12 * 67 / 60)) < 0.001)
        #expect(PocketPowerPresentation.hero(power, forecast, now: now, calendar: calendar) == .init("Runs out Tuesday morning.", "The AC decides most of it."))
        #expect(PocketPowerPresentation.caption(power, now: now, calendar: calendar) == "until Tuesday morning")
        #expect(PocketPowerPresentation.hero(power, forecast, now: at(29, 9), calendar: calendar).bold == "It should be empty by now.")
        #expect(PocketPower(readings: [.init(at: now, kwh: 900)]).forecast(calendar: calendar)?.empty == nil)
        #expect(PocketPower().forecast(calendar: calendar) == nil && PocketPowerPresentation.caption(PocketPower(), now: now, calendar: calendar) == "read the meter once")
        // Fewer AC hours only ever last longer.
        let ends = PocketPower.acRange.map { PocketPower(readings: [.init(at: now, kwh: 30)], acHours: $0).forecast(calendar: calendar)!.empty! }
        #expect(ends == ends.sorted(by: >) && ends.first! > ends.last!)
    }

    @Test func theReadingsTeachIt() {
        #expect(PocketPower().rates(calendar: calendar) == .start)
        // A house that really uses 0.2 and 0.9, read at 08.00 and 18.00 for four days.
        var left = 60.0, readings = [PocketPower.Reading(at: at(28, 8), kwh: left)]
        for day in 28...31 { left -= 2; readings.append(.init(at: at(day, 18), kwh: left)); if day < 31 { left -= 14 * 1.1; readings.append(.init(at: at(day + 1, 8), kwh: left)) } }
        let learned = PocketPower(readings: readings).rates(calendar: calendar)
        #expect(abs(learned.base - 0.2) < 0.02 && abs(learned.ac - 0.9) < 0.03)
        // A top up in between teaches nothing and hides what came before it.
        let topped = PocketPower(readings: [.init(at: at(28, 8), kwh: 5), .init(at: at(28, 18), kwh: 71)])
        #expect(topped.rates(calendar: calendar) == .start && topped.forecast(calendar: calendar)?.before.isEmpty == true)
        #expect(PocketPower(readings: Array(readings.prefix(3))).forecast(calendar: calendar)?.before.map(\.kwh) == [60, 58])
    }

    @Test func itWritesDownOnce() throws {
        var power = PocketPower()
        power.note(.left, 40, at: at(28, 8)); power.note(.left, 39.9, at: at(28, 8, 3)); power.note(.left, 45, at: at(27, 8))
        #expect(power.readings.map(\.kwh) == [45, 39.9])
        power.note(.watts, 0.7, at: at(28, 8)); power.note(.watts, 0.2, at: at(27, 8))
        #expect(power.glance(.watts)?.value == 0.7 && power.glance(.volts) == nil)
        #expect(try JSONDecoder().decode(PocketPower.self, from: JSONEncoder().encode(power)) == power)
        #expect(try JSONDecoder().decode(PocketPower.self, from: Data("{}".utf8)) == PocketPower())
    }

    @Test func itsWords() {
        typealias P = PocketPowerPresentation
        let now = at(30, 8)
        func when(_ d: Date) -> String { P.when(d, now: now, calendar: calendar) }
        #expect(when(at(30, 12)) == "today" && when(at(30, 22)) == "tonight" && when(at(31, 3)) == "Thursday before dawn" && when(at(2, 13, month: 1, year: 2027)) == "Saturday at midday")
        #expect(when(at(31, 16)) == "Thursday afternoon" && when(at(31, 20)) == "Thursday night" && when(at(7, 9, month: 1, year: 2027)) == "next Thursday" && when(at(14, 9, month: 1, year: 2027)) == "in 2 weeks")
        #expect(P.each(3) == "Rp33.334" && P.each(2) == "Rp50.000" && P.each(4) == "Rp25.000")
        #expect(P.buys(PocketPower(), now: now, calendar: calendar) == "It buys 67.6 kWh, about five days.")
        #expect(P.saved(43.6, expected: 44) == "Saved. The guess was close" && P.saved(41, expected: 44) == "Saved" && P.saved(71.6, expected: 4) == "Saved. 68 kWh came in" && P.saved(4, expected: nil) == "Saved")
        #expect(P.typed("38,16") == 38.16 && P.typed(" 38.16 ") == 38.16 && P.typed("") == nil && P.typed("-1") == nil && P.typed("abc") == nil)
        #expect(P.moment(at(1, 14, 20, month: 1, year: 2027), now: now, calendar: calendar) == "Friday, 14.00" && P.moment(at(30, 9), now: now, calendar: calendar) == "Today, 09.00")
        #expect(P.days(from: now, to: at(2, 11, month: 1, year: 2027), calendar: calendar).map(\.name) == ["Thu", "Fri", "Sat"])
        #expect(P.days(from: now, to: at(12, 11, month: 1, year: 2027), calendar: calendar).count <= 6)
        var power = PocketPower(readings: [.init(at: now, kwh: 40)])
        #expect(P.caption(.watts, power, now: now, calendar: calendar) == "Type 47 on the meter, then read it here.")
        power.note(.watts, 0.528, at: now)
        #expect(P.caption(.watts, power, now: now, calendar: calendar) == "Being used at 08.00." && P.caption(.watts, power, now: at(31, 9), calendar: calendar) == "Being used on Wednesday at 08.00.")
        #expect(P.hero(power, power.forecast(calendar: calendar), now: at(1, 9, month: 1, year: 2027), calendar: calendar).rest == "A guess from 2 days ago. Read the meter to sharpen it.")
        #expect(P.celengan(3)?.absoluteString == "celengan://patungan?untuk=listrik&total=100000&orang=3")
    }
}

/// A meter drawn here, seen from a slant: its print where it really is, and any number on its display.
struct PocketMeterReaderTests {
    typealias Reader = PocketMeterReader
    typealias Point = PocketMeterReader.Point

    /// From the photo's pixels back to the meter, so each pixel knows what it shows.
    private static let from = [Point(0, 0), Point(1, 0), Point(1, 1), Point(0, 1), Point(0.5, 0.5)]
    private static func to(_ lean: Double) -> [Point] {
        let corners = [Point(260, 240 + lean), Point(900, 240 - lean), Point(880, 860 - lean / 2), Point(280, 850 + lean / 2)]
        let view = Reader.View(Array(from.prefix(4)), corners)!
        return corners + [view(from[4])]
    }

    private static let lit: [Character: String] = ["0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg"]
    private static let bars: [Character: (Double, Double, Double, Double)] = [
        "a": (0.003, -0.0555, 0.025, 0.006), "b": (0.0285, -0.027, 0.006, 0.022), "c": (0.0215, 0.028, 0.006, 0.022), "d": (-0.004, 0.0545, 0.025, 0.006),
        "e": (-0.030, 0.028, 0.006, 0.022), "f": (-0.023, -0.027, 0.006, 0.022), "g": (0, 0, 0.022, 0.006),
    ]

    private func photo(_ number: String, code: String? = nil, lean: Double = 12, paper: Double = 190, ink: Double = 70, shift: Double = 0.006) -> (Reader.Gray, [Reader.Line]) {
        let back = Reader.View(Self.to(lean), Self.from)!, view = Reader.View(Self.from, Self.to(lean))!
        var dark: [(Double, Double, Double, Double)] = []
        func write(_ text: String, _ row: Reader.Row) {
            for (index, name) in text.reversed().enumerated() { for bar in Self.lit[name] ?? "" { let b = Self.bars[bar]!, c = row.center(index)
                dark.append((c.x + shift + b.0 * row.wide, c.y - shift + b.1 * row.tall, b.2 * row.wide, b.3 * row.tall)) } }
        }
        write(number, .big); if let code { write(code, .code) }
        var pixels = [UInt8](repeating: 0, count: 1200 * 1000), seed: UInt64 = 7
        for y in 0..<1000 { for x in 0..<1200 {
            let p = back(Point(Double(x), Double(y)))
            var v = 215.0
            // The display, its last bit hidden by the bezel.
            if (0.12...0.92).contains(p.x), (0.05...0.285).contains(p.y) { v = dark.contains { abs(p.x - $0.0) < $0.2 && abs(p.y - $0.1) < $0.3 } ? ink : paper }
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            pixels[y * 1200 + x] = UInt8(max(0, min(255, v + Double(seed >> 60) - 7)))
        } }
        let words = ["SEGEL": "AWAS!!! MERUSAK SEGEL & METER DIDENDA", "^Status Kredit": "Status Kredit Tamper", "imp/k": "1000 imp/kWh", "^MILIK": "MILIK PLN", "Fase Tunggal": "kWh Meter Fase Tunggal 2 Kawat",
                     "Cukup$": "-Hijau: Cukup", "Sedikit$": "-Merah Berkedip:Sedikit", "IP54$": "Fungsi Kelas 1.0 IP54", "2014$": "LMK 2014"]
        return (Reader.Gray(width: 1200, height: 1000, pixels: pixels), Reader.print.map { print in
            .init(words[print.pattern]!, left: view(print.left ?? Point(0.2, 0.5)), right: view(print.right ?? Point(0.4, 0.5)))
        })
    }

    @Test(arguments: [("3816", nil, "38.16", Reader.Screen.left), ("6052", nil, "60.52", .left), ("12389", nil, "123.89", .left), ("0528", "47", "0.528", .watts), ("2194", "41", "219.4", .volts), ("2643", "44", "2.643", .amps)] as [(String, String?, String, Reader.Screen)])
    func itReads(_ number: String, _ code: String?, _ text: String, _ screen: Reader.Screen) throws {
        for (lean, paper, ink) in [(0.0, 190.0, 70.0), (40, 190, 70), (-35, 100, 66)] {
            let (image, lines) = photo(number, code: code, lean: lean, paper: paper, ink: ink)
            let reading = try Reader.read(image, lines: lines).get()
            #expect(reading.text == text && reading.screen == screen && reading.value == Double(text) && reading.boxes.count == number.count)
        }
    }

    @Test func itWouldRatherNotGuess() {
        let (image, lines) = photo("3816")
        #expect(Reader.read(image, lines: Array(lines.prefix(1))) == .failure(.noMeter))
        #expect(Reader.read(photo("3816", paper: 100, ink: 98).0, lines: lines) == .failure(.unclear))
        #expect(Reader.read(photo("8888", code: "59").0, lines: lines) == .failure(.otherScreen("59")))
        // 990 volts isn't in any wall.
        #expect(Reader.read(photo("9901", code: "41").0, lines: lines) == .failure(.unclear))
        // One line read in the wrong place doesn't move the rest.
        var moved = lines; moved[5].right.x += 200
        #expect(try! Reader.read(image, lines: moved).get().text == "38.16")
    }
}
