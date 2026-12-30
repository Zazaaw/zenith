// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The motorbike: its odometer, oil, fuel, tyres, battery and plate. Only
/// what someone noted counts; nothing is made up in between.
public struct PocketMotor: Codable, Hashable, Sendable {
    public enum Part: String, CaseIterable, Sendable, Identifiable {
        case plate, fuel, battery, oil, tyres
        public var id: String { rawValue }
    }
    public struct Mark: Codable, Hashable, Sendable {
        public var at: Date, km: Int
        public init(at: Date, km: Int) { self.at = at; self.km = km }
    }
    public struct Fill: Codable, Hashable, Sendable {
        public var at: Date, litres: Double
        public init(at: Date, litres: Double) { self.at = at; self.litres = litres }
    }

    /// Oldest first, all of them.
    public private(set) var readings: [Mark] = []
    public private(set) var oil: [Mark] = []
    public private(set) var fills: [Fill] = []
    /// When the tyres' air was last checked, and the battery put in.
    public var air: Date?
    public var battery: Date?
    /// The first day of the month the plate is due.
    public var plate: Date?
    /// Told about the plate two months before instead of one.
    public var plateEarly = false
    /// Litres that usually go in.
    public var usual = 4.0

    public static let oilEvery = 4000, oilMonths = 4, airDays = 30, batteryYears = 3
    static let kept = 200

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        readings = try c.decodeIfPresent([Mark].self, forKey: .readings) ?? []
        oil = try c.decodeIfPresent([Mark].self, forKey: .oil) ?? []
        fills = try c.decodeIfPresent([Fill].self, forKey: .fills) ?? []
        air = try c.decodeIfPresent(Date.self, forKey: .air)
        battery = try c.decodeIfPresent(Date.self, forKey: .battery)
        plate = try c.decodeIfPresent(Date.self, forKey: .plate)
        plateEarly = try c.decodeIfPresent(Bool.self, forKey: .plateEarly) ?? false
        usual = min(20, max(1, try c.decodeIfPresent(Double.self, forKey: .usual) ?? 4))
    }

    public var km: Int? { readings.last?.km }

    // MARK: Writing down

    /// An odometer only goes up: a lower number read later corrects the ones above it.
    public mutating func read(_ km: Int, at: Date) {
        readings.removeAll { $0.at >= at || $0.km > km || abs($0.at.timeIntervalSince(at)) < 60 }
        readings.append(Mark(at: at, km: km))
        if readings.count > Self.kept { readings.removeFirst(readings.count - Self.kept) }
    }

    /// New oil at the last reading. Nothing to count from without one.
    @discardableResult
    public mutating func changedOil(at: Date) -> Bool {
        guard let km else { return false }
        oil.removeAll { $0.km == km || $0.at >= at }
        oil.append(Mark(at: at, km: km))
        return true
    }

    public mutating func filled(_ litres: Double, at: Date) {
        fills.append(Fill(at: at, litres: (litres * 10).rounded() / 10))
        fills.sort { $0.at < $1.at }
        if fills.count > Self.kept { fills.removeFirst(fills.count - Self.kept) }
    }

    public mutating func undoFill() { if !fills.isEmpty { fills.removeLast() } }

    // MARK: Working out

    /// Kilometres a day, once two readings lie far enough apart to say.
    public func pace(now: Date) -> Double? {
        guard let last = readings.last, let first = readings.first(where: { now.timeIntervalSince($0.at) < 120 * 86_400 }) else { return nil }
        let days = last.at.timeIntervalSince(first.at) / 86_400
        return days >= 3 && last.km > first.km ? Double(last.km - first.km) / days : nil
    }

    /// Kilometres until the oil is due, from the last reading. Nil while it isn't counted.
    public var oilLeft: Int? { oil.last.flatMap { mark in km.map { mark.km + Self.oilEvery - $0 } } }

    /// The day the oil is due: 4 months after the change, or sooner by kilometres.
    public func oilDue(now: Date, calendar: Calendar = .current) -> Date? {
        guard let changed = oil.last, let late = calendar.date(byAdding: .month, value: Self.oilMonths, to: changed.at) else { return nil }
        guard let left = oilLeft, let last = readings.last else { return late }
        if left <= 0 { return min(late, last.at) }
        guard let pace = pace(now: now) else { return late }
        return min(late, last.at + Double(left) / pace * 86_400)
    }

    /// Days a full tank lasts, from the gaps between fills. A week until there are some.
    public var tankDays: Double {
        let gaps = zip(fills, fills.dropFirst()).suffix(6).map { $1.at.timeIntervalSince($0.at) / 86_400 }.filter { $0 > 1 }.sorted()
        return gaps.isEmpty ? 7 : min(30, max(2, gaps[gaps.count / 2]))
    }

    /// How full it probably is, 0 to 1. A guess by days, never a measure. Nil before the first fill.
    public func fuel(now: Date) -> Double? {
        guard let last = fills.last else { return nil }
        let start = last.litres >= usual * 0.9 ? 1 : max(0.2, last.litres / usual)
        return max(0, start - max(0, now.timeIntervalSince(last.at)) / 86_400 / tankDays)
    }

    public func airDue(calendar: Calendar = .current) -> Date? { air.flatMap { calendar.date(byAdding: .day, value: Self.airDays, to: $0) } }
    public func batteryDue(calendar: Calendar = .current) -> Date? { battery.flatMap { calendar.date(byAdding: .year, value: Self.batteryYears, to: $0) } }
    public func plateNudge(calendar: Calendar = .current) -> Date? { plate.flatMap { calendar.date(byAdding: .month, value: plateEarly ? -2 : -1, to: $0) } }

    // MARK: Reminders

    public func nudges(now: Date, calendar: Calendar = .current) -> [PocketNudge] {
        func at(_ day: Date) -> Date { PocketNudge.morning(day, now: now, calendar: calendar) }
        var all: [PocketNudge] = []
        if let day = oilDue(now: now, calendar: calendar) {
            all.append(.init(id: "oil", title: "Time for new oil", body: "Read the odometer first, then press Oil changed when it's done.", at: at(day), route: .motor))
        }
        if let day = airDue(calendar: calendar) { all.append(.init(id: "air", title: "Check the tyre air", body: "It has been a month.", at: at(day), route: .motor)) }
        if let day = batteryDue(calendar: calendar) { all.append(.init(id: "battery", title: "The battery is \(Self.batteryYears) years old", body: "They usually last about that long.", at: at(day), route: .motor)) }
        // Past its month, a plate reminder would only nag about something done.
        if let day = plateNudge(calendar: calendar), let plate, now < plate {
            all.append(.init(id: "plate", title: "New plate in \(PocketMotorPresentation.month(plate, calendar))", body: "The plate and the 5 year tax, together.", at: at(day), route: .motor))
        }
        return all
    }
}

/// What Motor says.
public enum PocketMotorPresentation {
    public struct Hero: Hashable, Sendable { public var bold: String, rest: String }
    public struct Next: Hashable, Sendable, Identifiable {
        public var part: PocketMotor.Part, title: String, when: String, due: Bool
        public var id: PocketMotor.Part { part }
    }

    public static func number(_ value: Int) -> String { value.formatted(.number.locale(Locale(identifier: "en_US"))) }

    static func month(_ date: Date, _ calendar: Calendar) -> String { named(date, "LLLL", calendar) }
    static func named(_ date: Date, _ format: String, _ calendar: Calendar) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = format
        return f.string(from: date)
    }

    /// "This week", "In 3 weeks", "April", "August 2027".
    static func when(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days <= 0 { return "Now" }
        if days < 7 { return "This week" }
        if days < 14 { return "Next week" }
        if days < 42 { return "In \(days / 7) weeks" }
        return named(date, calendar.component(.year, from: date) == calendar.component(.year, from: now) || days < 120 ? "LLLL" : "LLLL yyyy", calendar)
    }

    public static func hero(_ m: PocketMotor, now: Date, calendar: Calendar = .current) -> Hero {
        guard let km = m.km else { return Hero(bold: "How far has it gone?", rest: "Point the camera at the odometer once.") }
        let other = next(m, now: now, calendar: calendar).first { $0.due && $0.part != .oil }
        let rest = other.map { ["Tyre air": "The tyres could use a look.", "New battery": "The battery is getting old."][$0.title] ?? "The plate is due." }
        guard let left = m.oilLeft, let due = m.oilDue(now: now, calendar: calendar) else {
            return Hero(bold: "\(number(km)) km so far.", rest: rest ?? "Oil counts from your next change.")
        }
        if left <= 0 || due <= now { return Hero(bold: "Time for new oil.", rest: rest ?? (left <= 0 ? "It has done its \(number(PocketMotor.oilEvery)) km." : "It has been \(PocketMotor.oilMonths) months.")) }
        return Hero(bold: "Oil in \(number(left)) km.", rest: rest ?? "Nothing else needs you.")
    }

    public static func next(_ m: PocketMotor, now: Date, calendar: Calendar = .current) -> [Next] {
        var dated: [(Date, Next)] = [], open: [Next] = []
        func add(_ part: PocketMotor.Part, _ title: String, _ date: Date?, said: String? = nil, missing: String?) {
            if let date { dated.append((date, Next(part: part, title: title, when: said ?? when(date, now: now, calendar), due: date <= now))) }
            else if let missing { open.append(Next(part: part, title: title, when: missing, due: false)) }
        }
        add(.tyres, "Tyre air", m.airDue(calendar: calendar), missing: "Not checked here yet")
        let left = m.oilLeft ?? 1
        add(.oil, "New oil", m.oilDue(now: now, calendar: calendar), said: left > 0 ? m.oil.last.map { "At \(number($0.km + PocketMotor.oilEvery)) km" } : nil, missing: "Counts from your next change")
        add(.battery, "New battery", m.batteryDue(calendar: calendar), missing: nil)
        if let plate = m.plate { add(.plate, "New plate", plate, said: named(plate, "LLLL yyyy", calendar), missing: nil) } else { open.append(Next(part: .plate, title: "New plate", when: "Pick the month", due: false)) }
        return dated.sorted { $0.0 < $1.0 }.map(\.1) + open
    }

    /// The card a spot on the bike opens: a big word and a line.
    public static func card(_ part: PocketMotor.Part, _ m: PocketMotor, now: Date, calendar: Calendar = .current) -> Hero {
        func ago(_ date: Date) -> String {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
            return days <= 0 ? "today" : days == 1 ? "yesterday" : days < 14 ? "\(days) days ago" : days < 60 ? "\(days / 7) weeks ago" : named(date, "'in' LLLL yyyy", calendar)
        }
        switch part {
        case .oil:
            guard let mark = m.oil.last, let left = m.oilLeft, let due = m.oilDue(now: now, calendar: calendar) else {
                return m.km == nil ? Hero(bold: "Not counting yet", rest: "Read the odometer once, then press this at your next oil change.")
                    : Hero(bold: "Not counting yet", rest: "Press this at your next oil change. Pocket counts \(number(PocketMotor.oilEvery)) km from there.")
            }
            let line = "Changed \(ago(mark.at)), at \(number(mark.km)) km. The next one is at \(number(mark.km + PocketMotor.oilEvery))."
            return Hero(bold: left <= 0 || due <= now ? "Time for new oil" : "\(number(left)) km left", rest: line)
        case .fuel:
            guard let level = m.fuel(now: now), let last = m.fills.last else { return Hero(bold: "Not counting yet", rest: "Hold Hold to fill the next time you're at the pump.") }
            let word = level > 0.8 ? "Full" : level > 0.55 ? "Plenty" : level > 0.3 ? "About half" : level > 0.1 ? "Getting low" : "Probably empty"
            let days = Int(m.tankDays.rounded())
            return Hero(bold: word, rest: "Filled \(ago(last.at)). It lasts you about \(days == 7 ? "a week" : "\(days) days").")
        case .tyres:
            guard let air = m.air, let due = m.airDue(calendar: calendar) else { return Hero(bold: "Not checked yet", rest: "Check the air, then press this. Pocket asks again in a month.") }
            return due <= now ? Hero(bold: "Check the air", rest: "The last time was \(ago(air)).") : Hero(bold: "Good", rest: "Checked \(ago(air)). Pocket asks again in a month.")
        case .battery:
            guard let since = m.battery, let due = m.batteryDue(calendar: calendar) else { return Hero(bold: "No date yet", rest: "Press this when you put in a new one. They usually last about \(PocketMotor.batteryYears) years.") }
            return Hero(bold: due <= now ? "Getting old" : "Good", rest: "Put in \(ago(since)). They usually last about \(PocketMotor.batteryYears) years.")
        case .plate:
            guard let plate = m.plate else { return Hero(bold: "When is it due?", rest: "The month is on the plate itself, under the number.") }
            return Hero(bold: named(plate, "LLLL yyyy", calendar), rest: "New plate and the 5 year tax. Pocket reminds you \(m.plateEarly ? "two months" : "a month") before.")
        }
    }

    /// Six bars; the last one goes out only when it's probably empty.
    public static func bars(_ level: Double?) -> Int { level.map { min(6, max(0, Int(($0 * 6).rounded(.up)))) } ?? 0 }

    public static func caption(_ m: PocketMotor, now: Date) -> String {
        guard let km = m.km else { return "read the odometer" }
        if let due = next(m, now: now).first(where: \.due) { return due.part == .oil ? "new oil" : due.title.lowercased() }
        return m.oilLeft.map { "oil in \(number($0)) km" } ?? "\(number(km)) km"
    }

    // MARK: The odometer

    /// The kilometres in what text recognition made of an odometer: "48215.8 km",
    /// or "482158 km" when it lost the dot. The last digit is tenths. With a
    /// reading to go by, only a number that could follow it counts.
    public static func odometer(_ lines: [String], after last: Int?) -> Int? {
        let reach = 6000
        var found: [Int] = []
        for line in lines {
            for run in line.split(whereSeparator: { !($0.isASCII && $0.isNumber) && $0 != "." && $0 != "," && $0 != " " }) {
                let digits = run.filter(\.isNumber)
                guard (5...7).contains(digits.count), let whole = Int(digits) else { continue }
                if let last { found += [whole / 10, whole].filter { $0 >= last && $0 <= last + reach } }
                // Nothing to go by yet: only the full six digits of an odometer, tenths and all.
                else if digits.count == 6 { found.append(whole / 10) }
            }
        }
        return Set(found).count == 1 ? found[0] : nil
    }

    /// Typed by hand: "48215", "48.215", "48,215 km", "48215.8".
    public static func typed(_ text: String) -> Int? {
        var parts = text.replacingOccurrences(of: "km", with: "").split(whereSeparator: { $0 == "." || $0 == "," || $0 == " " }).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        if parts.count > 1, parts[parts.count - 1].count == 1 { parts.removeLast() }
        guard let km = Int(parts.joined()), km > 0, km < 1_000_000 else { return nil }
        return km
    }
}
