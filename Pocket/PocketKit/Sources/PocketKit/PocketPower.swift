// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The prepaid electricity meter: what it said, when, and how long the
/// AC runs at night. Kept on the phone and nowhere else.
public struct PocketPower: Codable, Hashable, Sendable {
    public struct Reading: Codable, Hashable, Sendable {
        public var at: Date
        public var kwh: Double
        public init(at: Date, kwh: Double) { self.at = at; self.kwh = kwh }
    }
    /// A number that is only true for the moment it was read: watts, volts, amps.
    public struct Glance: Codable, Hashable, Sendable {
        public var at: Date
        public var value: Double
        public init(at: Date, value: Double) { self.at = at; self.value = value }
    }

    /// Oldest first.
    public private(set) var readings: [Reading]
    public private(set) var glances: [String: Glance]
    /// Hours the AC runs on a night before a workday, up to 08.00.
    public var acHours: Int
    public var people: Int

    public static let acRange = 6...14, peopleRange = 2...6
    static let kept = 200

    public init(readings: [Reading] = [], glances: [String: Glance] = [:], acHours: Int = 14, people: Int = 3) {
        self.readings = readings.sorted { $0.at < $1.at }; self.glances = glances
        self.acHours = min(max(acHours, Self.acRange.lowerBound), Self.acRange.upperBound)
        self.people = min(max(people, Self.peopleRange.lowerBound), Self.peopleRange.upperBound)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(readings: try c.decodeIfPresent([Reading].self, forKey: .readings) ?? [], glances: try c.decodeIfPresent([String: Glance].self, forKey: .glances) ?? [:],
                  acHours: try c.decodeIfPresent(Int.self, forKey: .acHours) ?? 14, people: try c.decodeIfPresent(Int.self, forKey: .people) ?? 3)
    }

    public var last: Reading? { readings.last }
    public func glance(_ screen: PocketMeterReader.Screen) -> Glance? { glances[screen.rawValue] }

    /// Writes a number down. The same few minutes read twice is one reading, the later one.
    public mutating func note(_ screen: PocketMeterReader.Screen, _ value: Double, at: Date) {
        guard screen == .left else {
            if at >= glances[screen.rawValue]?.at ?? .distantPast { glances[screen.rawValue] = Glance(at: at, value: value) }
            return
        }
        readings.removeAll { abs($0.at.timeIntervalSince(at)) < 5 * 60 }
        readings.append(Reading(at: at, kwh: value))
        readings.sort { $0.at < $1.at }
        if readings.count > Self.kept { readings.removeFirst(readings.count - Self.kept) }
    }

    // MARK: When the AC is on

    /// Public holidays that fall on the same date every year; the ones that move aren't known here.
    static let holidays: Set<Int> = [101, 501, 601, 817, 1225]

    static func isDayOff(_ date: Date, _ calendar: Calendar) -> Bool {
        let c = calendar.dateComponents([.weekday, .month, .day], from: date)
        return c.weekday == 1 || c.weekday == 7 || holidays.contains((c.month ?? 0) * 100 + (c.day ?? 0))
    }

    /// Off from 08.00 on a workday, on nearly all day on a day off.
    func acOn(_ date: Date, _ calendar: Calendar) -> Bool {
        let c = calendar.dateComponents([.hour, .minute], from: date), h = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60, hours = Double(acHours)
        if Self.isDayOff(date, calendar) { return h < 8 || h >= 8 + (14 - hours) * 1.25 }
        return hours <= 8 ? h >= 8 - hours && h < 8 : h < 8 || h >= 32 - hours
    }

    // MARK: What it uses

    /// Kilowatts without the AC (fridge and lamps), and what the AC adds.
    public struct Rates: Hashable, Sendable {
        public var base: Double, ac: Double
        /// A 3/4 PK AC beside a fridge and two lamps: where the guess starts before the readings say better.
        public static let start = Rates(base: 0.12, ac: 0.6)
    }

    /// The two rates that explain the readings best. With one kind of night
    /// only, they can't be told apart, so they stay near where they started.
    public func rates(calendar: Calendar) -> Rates {
        let pull = 6.0
        var taught = false
        var bb = pull, ba = 0.0, aa = pull, by = pull * Rates.start.base, ay = pull * Rates.start.ac
        for (from, to) in zip(readings, readings.dropFirst()).suffix(30) {
            let used = from.kwh - to.kwh, hours = to.at.timeIntervalSince(from.at) / 3600
            // More than before means a top up came in between; days apart says little about either.
            guard used > 0, hours >= 1, hours <= 72 else { continue }
            taught = true
            var on = 0.0, at = from.at
            while at < to.at { if acOn(at, calendar) { on += min(0.25, to.at.timeIntervalSince(at) / 3600) }; at += Self.step }
            bb += hours * hours; ba += hours * on; aa += on * on; by += hours * used; ay += on * used
        }
        let det = bb * aa - ba * ba
        guard taught, det > 0 else { return .start }
        return Rates(base: min(max((by * aa - ay * ba) / det, 0.03), 1.2), ac: min(max((ay * bb - by * ba) / det, 0.1), 1.5))
    }

    // MARK: Until it's empty

    static let step: TimeInterval = 15 * 60
    static let horizon: TimeInterval = 21 * 86_400

    public struct Forecast: Hashable, Sendable {
        /// Every quarter of an hour from the last reading until nothing is left.
        public var points: [Reading]
        /// Read before that, since the last top up.
        public var before: [Reading]
        public var rates: Rates
        /// nil: not within three weeks.
        public var empty: Date?

        /// What should be left at a moment.
        public func left(at date: Date) -> Double {
            guard let first = points.first, date > first.at else { return points.first?.kwh ?? 0 }
            let i = Int(date.timeIntervalSince(first.at) / PocketPower.step)
            guard i + 1 < points.count else { return points.last?.kwh ?? 0 }
            let a = points[i], b = points[i + 1], gap = b.at.timeIntervalSince(a.at)
            return gap > 0 ? a.kwh + (b.kwh - a.kwh) * date.timeIntervalSince(a.at) / gap : b.kwh
        }
    }

    public func forecast(calendar: Calendar = .current) -> Forecast? {
        guard let last else { return nil }
        let rates = rates(calendar: calendar)
        var points = [last], left = last.kwh, at = last.at
        let stop = last.at + Self.horizon
        while left > 0, at < stop {
            let use = (rates.base + (acOn(at, calendar) ? rates.ac : 0)) * Self.step / 3600
            // The last quarter ends when it's empty, not after.
            at += left < use ? Self.step * left / use : Self.step
            left = max(0, left - use)
            points.append(Reading(at: at, kwh: left))
        }
        var before: [Reading] = []
        for reading in readings.dropLast().reversed() {
            guard reading.kwh >= (before.last ?? last).kwh, last.at.timeIntervalSince(reading.at) < 3 * 86_400 else { break }
            before.append(reading)
        }
        return Forecast(points: points, before: before.reversed(), rates: rates, empty: left <= 0 ? at : nil)
    }

    /// Kilowatts right now, by the hour of the day.
    public func load(at date: Date, rates: Rates, calendar: Calendar = .current) -> Double { rates.base + (acOn(date, calendar) ? rates.ac : 0) }

    /// How many days so much electricity lasts in an ordinary week.
    public func days(_ kwh: Double, from now: Date, calendar: Calendar = .current) -> Double {
        let rates = rates(calendar: calendar)
        var used = 0.0, at = calendar.startOfDay(for: now)
        for _ in 0..<(7 * 96) { used += load(at: at, rates: rates, calendar: calendar) / 4; at += Self.step }
        return used > 0 ? kwh / (used / 7) : 0
    }
}

/// Power's words.
public enum PocketPowerPresentation {
    /// What Rp100.000 buys at 1.300 VA, taxes included.
    public static let topUp = 100_000, topUpKwh = 67.6

    static let english = Locale(identifier: "en_US_POSIX")

    static func weekday(_ date: Date, _ calendar: Calendar, short: Bool = false) -> String {
        let f = DateFormatter(); f.locale = english; f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = short ? "EEE" : "EEEE"
        return f.string(from: date)
    }

    /// "Saturday at midday", "today", "next Friday".
    public static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let c = calendar.dateComponents([.hour, .minute], from: date), h = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        let part = h < 5 ? " before dawn" : h < 11 ? " morning" : h < 15 ? " at midday" : h < 18.5 ? " afternoon" : " night"
        if days <= 0 { return h < 18.5 ? "today" : "tonight" }
        if days < 7 { return weekday(date, calendar) + part }
        return days < 14 ? "next " + weekday(date, calendar) : "in \(days / 7) weeks"
    }

    public struct Words: Hashable, Sendable {
        public var bold: String, rest: String
        public init(_ bold: String, _ rest: String) { self.bold = bold; self.rest = rest }
    }

    public static func hero(_ power: PocketPower, _ forecast: PocketPower.Forecast?, now: Date, calendar: Calendar = .current) -> Words {
        guard let forecast, let last = power.last else { return Words("How long will it last?", "Read the meter once. Pocket works out the day it runs empty.") }
        guard let empty = forecast.empty else { return Words("Good for three weeks.", "That's as far ahead as this looks.") }
        if empty <= now { return Words("It should be empty by now.", "Unless you topped up. Read the meter to be sure.") }
        let days = calendar.dateComponents([.day], from: last.at, to: now).day ?? 0
        return Words("Runs out \(when(empty, now: now, calendar: calendar)).", days >= 2 ? "A guess from \(days) days ago. Read the meter to sharpen it." : "The AC decides most of it.")
    }

    public static func number(_ value: Double, decimals: Int) -> String { String(format: "%.\(decimals)f", locale: english, value) }

    public static func unit(_ screen: PocketMeterReader.Screen) -> String {
        switch screen { case .left: "kWh"; case .watts: "kW"; case .volts: "V"; case .amps: "A" }
    }

    /// The line under the display.
    public static func caption(_ screen: PocketMeterReader.Screen, _ power: PocketPower, now: Date, calendar: Calendar = .current) -> String {
        guard screen != .left else { return power.last == nil ? "Nothing read yet." : "Left on the meter. The light blinks once per watt hour." }
        guard let glance = power.glance(screen) else { return "Type \(screen.rawValue) on the meter, then read it here." }
        let clock = clock(glance.at, calendar), at = calendar.isDate(glance.at, inSameDayAs: now) ? "at \(clock)" : "on \(weekday(glance.at, calendar)) at \(clock)"
        switch screen {
        case .watts, .left: return "Being used \(at)."
        case .volts: return "From the line \(at)."
        case .amps: return "Of your 6, \(at)."
        }
    }

    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d.%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "Friday, 14.00", over the chart.
    public static func moment(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        (calendar.isDate(date, inSameDayAs: now) ? "Today" : weekday(date, calendar)) + ", " + String(format: "%02d.00", calendar.component(.hour, from: date))
    }

    /// The days under the chart, each at its noon; every other one when there are many.
    public static func days(from: Date, to: Date, calendar: Calendar = .current) -> [(at: Date, name: String)] {
        var out: [(at: Date, name: String)] = [], day = calendar.startOfDay(for: from)
        while let next = calendar.date(byAdding: .day, value: 1, to: day), next < to { out.append((next + 12 * 3600, weekday(next, calendar, short: true))); day = next }
        let every = max(1, Int((Double(out.count) / 6).rounded(.up)))
        return out.enumerated().filter { $0.offset % every == 0 }.map(\.element)
    }

    /// "It buys 67.6 kWh, about five days."
    public static func buys(_ power: PocketPower, now: Date, calendar: Calendar = .current) -> String {
        let days = max(1, Int(power.days(topUpKwh, from: now, calendar: calendar).rounded()))
        let words = ["", "a day", "two days", "three days", "four days", "five days", "six days", "a week", "eight days", "nine days", "ten days"]
        return "It buys \(number(topUpKwh, decimals: 1)) kWh, about \(days < words.count ? words[days] : "\(days) days")."
    }

    /// Everybody's part, rounded up so it is never short.
    public static func each(_ people: Int) -> String { "Rp" + rupiah(Int((Double(topUp) / Double(max(1, people))).rounded(.up))) }

    static func rupiah(_ amount: Int) -> String {
        var out = "", digits = String(amount)
        while digits.count > 3 { out = "." + digits.suffix(3) + out; digits.removeLast(3) }
        return digits + out
    }

    /// What to say once a reading is kept.
    public static func saved(_ value: Double, expected: Double?) -> String {
        guard let expected else { return "Saved" }
        if value > expected + 5 { return "Saved. \(number(value - expected, decimals: 0)) kWh came in" }
        return abs(value - expected) < 1 ? "Saved. The guess was close" : "Saved"
    }

    /// What someone typed: "38,16" or "38.16"; nil when it can't be on a meter.
    public static func typed(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), value >= 0, value < 10_000 else { return nil }
        return value
    }

    public static func caption(_ power: PocketPower, now: Date, calendar: Calendar = .current) -> String {
        guard let forecast = power.forecast(calendar: calendar) else { return "read the meter once" }
        guard let empty = forecast.empty else { return "good for weeks" }
        if empty <= now { return "read the meter" }
        let words = when(empty, now: now, calendar: calendar)
        return words.hasPrefix("in ") ? "good for weeks" : "until " + words
    }

    /// Opens Celengan's shared cost with the top up filled in.
    public static func celengan(_ people: Int) -> URL? { URL(string: "celengan://patungan?untuk=listrik&total=\(topUp)&orang=\(people)") }
}
