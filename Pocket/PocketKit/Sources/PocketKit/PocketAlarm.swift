// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// An alarm that keeps coming back until you've proved you're up.
public struct PocketAlarm: Codable, Equatable, Sendable {
    /// What stops it for good.
    public enum Mission: String, Codable, CaseIterable, Sendable { case meter, walk, sink }
    public struct Morning: Codable, Equatable, Sendable {
        /// When it was meant to ring.
        public var due: Date
        public var up: Date
        public var rings: Int
        public init(due: Date, up: Date, rings: Int) { self.due = due; self.up = up; self.rings = rings }
    }

    /// Minutes since midnight.
    public var minute = 390
    /// 1 is Monday, 7 is Sunday.
    public var days: Set<Int> = [1, 2, 3, 4, 5]
    public var on = false
    public var mission: Mission = .meter
    public private(set) var mornings: [Morning] = []
    /// The rings of the morning at hand have moved to here, while you're on your way.
    public private(set) var held: Date?

    public static let steps = 40
    /// Minutes between two rings.
    public static let gap = 2
    /// How long after it was due a morning still waits for you.
    public static let patience: TimeInterval = 3 * 3600
    /// Rings handed to iOS for one morning, and mornings ahead.
    public static let rings = 10, ahead = 5

    public init() {}

    /// The next `count` mornings it's meant to ring, the one still ringing not among them.
    public func next(_ count: Int = 1, after now: Date, calendar: Calendar = .current) -> [Date] {
        guard on, !days.isEmpty, count > 0 else { return [] }
        var found: [Date] = []
        let today = calendar.startOfDay(for: now)
        for ahead in 0...(7 * count + 7) {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: today), days.contains((calendar.component(.weekday, from: day) + 5) % 7 + 1),
                  let ring = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day), ring > now else { continue }
            found.append(ring)
            if found.count == count { break }
        }
        return found
    }

    /// The morning that has rung and still waits for its proof.
    public func waiting(at now: Date, calendar: Calendar = .current) -> Date? {
        guard on, let due = next(after: now - Self.patience, calendar: calendar).first, due <= now else { return nil }
        return mornings.contains { $0.due == due } ? nil : due
    }

    /// Every ring iOS should hold: the morning at hand first, then the first
    /// ring of each morning ahead, then their repeats. That order counts when
    /// iOS won't take them all.
    public func plan(at now: Date, calendar: Calendar = .current) -> [Date] {
        guard on else { return [] }
        let step = Double(Self.gap) * 60
        var rings: [Date] = []
        if let due = waiting(at: now, calendar: calendar) {
            // From the next even step on, or from when you should have been done.
            let from: Date
            if let held, held > now { from = held } else { from = due + (floor(now.timeIntervalSince(due) / step) + 1) * step }
            rings += (0..<Self.rings).map { from + Double($0) * step }
        }
        let ahead = next(Self.ahead, after: now, calendar: calendar)
        rings += ahead
        for repeatRing in 1..<Self.rings { rings += ahead.map { $0 + Double(repeatRing) * step } }
        return rings
    }

    /// Which ring this is, counting from one.
    public func ring(at now: Date, calendar: Calendar = .current) -> Int {
        guard let due = waiting(at: now, calendar: calendar) else { return 1 }
        return Int(now.timeIntervalSince(due) / Double(Self.gap * 60)) + 1
    }

    /// You said you're up: quiet for three minutes, enough to get there.
    public mutating func setOut(at now: Date) { held = now + 180 }

    /// Proved. Gives back the morning, for the good morning page.
    @discardableResult
    public mutating func up(at now: Date, calendar: Calendar = .current) -> Morning? {
        guard let due = waiting(at: now, calendar: calendar) else { return nil }
        let morning = Morning(due: due, up: now, rings: ring(at: held.map { min($0 - 180, now) } ?? now, calendar: calendar))
        held = nil
        mornings.append(morning)
        mornings = Array(mornings.suffix(120))
        return morning
    }

    /// Mornings in a row that ended with you up, today included.
    public func streak(calendar: Calendar = .current) -> Int {
        var count = 0, last: Date?
        for morning in mornings.reversed() {
            if let last {
                // A missed one in between ends it. Days it wasn't set for don't count.
                let between = next(after: morning.due, calendar: calendar).first
                if let between, between < last - 60 { break }
            }
            count += 1; last = morning.due
        }
        return count
    }
}

public enum PocketAlarmPresentation {
    public static func hour(_ minute: Int) -> String { String(format: "%02d.%02d", minute / 60 % 24, minute % 60) }
    public static func hour(_ date: Date, calendar: Calendar = .current) -> String { let c = calendar.dateComponents([.hour, .minute], from: date); return hour((c.hour ?? 0) * 60 + (c.minute ?? 0)) }

    public static func hero(_ alarm: PocketAlarm, now: Date, calendar: Calendar = .current) -> (bold: String, rest: String) {
        guard alarm.on else { return ("No alarm tonight.", "Sleep as long as you like.") }
        guard let next = alarm.next(after: now, calendar: calendar).first else { return ("No alarm set.", "Pick a day below.") }
        return ("Up at \(hour(alarm.minute)).", away(next, now: now, calendar: calendar))
    }

    static func away(_ next: Date, now: Date, calendar: Calendar) -> String {
        let minutes = max(0, Int((next.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes >= 1440 {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: next)).day ?? 1
            var words = calendar; words.locale = Locale(identifier: "en_GB")
            return days == 1 ? "Tomorrow morning." : "On \(words.weekdaySymbols[calendar.component(.weekday, from: next) - 1])."
        }
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m) min from now." : m == 0 ? "\(h) h from now." : "\(h) h \(m) min from now."
    }

    public static func caption(_ alarm: PocketAlarm, now: Date, calendar: Calendar = .current) -> String {
        guard alarm.on, let next = alarm.next(after: now, calendar: calendar).first else { return "Off" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: next)).day ?? 0
        var words = calendar; words.locale = Locale(identifier: "en_GB")
        return hour(alarm.minute) + (days == 0 ? " today" : days == 1 ? " tomorrow" : ", " + words.weekdaySymbols[calendar.component(.weekday, from: next) - 1])
    }

    public static func words(_ mission: PocketAlarm.Mission) -> (title: String, detail: String, order: String, find: String) {
        switch mission {
        case .meter: ("Photo of the electricity meter", "It also saves the reading", "photo of the electricity meter", "Find the electricity meter")
        case .walk: ("Walk \(PocketAlarm.steps) steps", "Counted by the iPhone", "walk \(PocketAlarm.steps) steps", "Keep walking")
        case .sink: ("Photo of the bathroom sink", "Wash your face while you're there", "photo of the bathroom sink", "Find the bathroom sink")
        }
    }

    public static func ringing(_ alarm: PocketAlarm, ring: Int) -> String {
        ring > 1 ? "Still in bed? It comes back until you do it." : "To stop it for good: \(words(alarm.mission).order)."
    }

    public static func morning(_ morning: PocketAlarm.Morning) -> String {
        morning.rings <= 1 ? "One ring, and you were up." : "It took \(morning.rings) rings today."
    }

    /// The app stops working when its week is over, and its alarm with it.
    public static func warning(_ alarm: PocketAlarm, appExpiresAt: Date?, now: Date, calendar: Calendar = .current) -> String? {
        guard let appExpiresAt, let last = alarm.next(2, after: now, calendar: calendar).last, last + 1200 > appExpiresAt else { return nil }
        return "Pocket's week ends first. Renew it, or this alarm won't ring."
    }

    /// The dial goes round twice a day. Turning it over twelve goes on into the
    /// other half instead of jumping back.
    public static func turn(_ minute: Int, by degrees: Double) -> Double { Double(minute) + degrees * 2 }
    public static func snapped(_ minute: Double) -> Int { ((Int((minute / 5).rounded()) * 5) % 1440 + 1440) % 1440 }

    // MARK: The sky

    /// Colours of the sky by the minute, top and bottom, as 0 to 1.
    public static func sky(_ minute: Int) -> (top: [Double], bottom: [Double]) {
        let index = max(1, sky.firstIndex { $0.0 > Double(minute) } ?? sky.count - 1), a = sky[index - 1], b = sky[index], part = (Double(minute) - a.0) / (b.0 - a.0)
        func mix(_ x: UInt32, _ y: UInt32) -> [Double] { [16, 8, 0].map { shift in let p = Double((x >> UInt32(shift)) & 255), q = Double((y >> UInt32(shift)) & 255); return (p + (q - p) * part) / 255 } }
        return (mix(a.1, b.1), mix(a.2, b.2))
    }
    private static let sky: [(Double, UInt32, UInt32)] = [
        (0, 0x0B1030, 0x1D2452), (285, 0x141A44, 0x3B3468), (345, 0x2C3270, 0xB5646A), (390, 0x86A3DB, 0xF8C79B), (480, 0x6FB0E6, 0xD6ECF8), (720, 0x4C9AE6, 0xBFE0F7),
        (1000, 0x5E92D2, 0xF1D3A4), (1095, 0x3D3F84, 0xC05F46), (1170, 0x1B2050, 0x584177), (1440, 0x0B1030, 0x1D2452),
    ]
    /// The sky is light enough for dark words.
    public static func bright(_ minute: Int) -> Bool { minute > 368 && minute < 1050 }
    public static func sunUp(_ minute: Int) -> Bool { minute > 340 && minute < 1120 }
}
