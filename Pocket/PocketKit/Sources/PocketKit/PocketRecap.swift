// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The day and the week in numbers, from what Zenith counts on the Mac: the
/// coding time WakaTime gave it and the turns Claude Code finished.
public struct PocketRecap: Codable, Hashable, Sendable {
    public struct Day: Codable, Hashable, Sendable {
        /// The Mac's calendar day, `yyyy-MM-dd`.
        public var key: String
        public var seconds: Int
        /// Turns Claude Code finished; nil for a day Zenith didn't count.
        public var tasks: Int?
        public init(key: String, seconds: Int, tasks: Int? = nil) { self.key = key; self.seconds = seconds; self.tasks = tasks }
    }

    /// What Claude Code finished today in one folder.
    public struct Project: Codable, Hashable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var tasks: Int
        public var files: Int
        public init(name: String, tasks: Int, files: Int) { self.name = name; self.tasks = tasks; self.files = files }
    }

    public struct Language: Codable, Hashable, Sendable {
        public var name: String
        public var percent: Int
        public init(name: String, percent: Int) { self.name = name; self.percent = percent }
    }

    public var goalSeconds: Int?
    /// The last two weeks, oldest first, ending today; days without a number are left out.
    public var days: [Day]
    public var projects: [Project]
    /// The week's main language by the Monday it starts on, when Zenith saw
    /// enough of the week to say.
    public var languages: [String: Language]

    public init(goalSeconds: Int? = nil, days: [Day] = [], projects: [Project] = [], languages: [String: Language] = [:]) {
        self.goalSeconds = goalSeconds; self.days = days; self.projects = projects; self.languages = languages
    }
}

/// A week as the Recap page and its notification show it.
public struct PocketWeek: Hashable, Sendable {
    public struct Bar: Hashable, Sendable {
        public var date: Date
        public var seconds: Int
        public var longest: Bool
    }
    public var monday: Date
    /// Monday to Sunday.
    public var bars: [Bar]
    public var seconds: Int
    public var longest: Bar?
    public var language: PocketRecap.Language?
    /// nil unless every day so far was counted.
    public var tasks: Int?
    /// The week before the present one.
    public var isLast: Bool
}

/// What the recaps say, on plain values so they can be tested.
public enum PocketRecapPresentation {
    /// Gregorian, Monday first, in the phone's time zone.
    public static func calendar(_ timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        return calendar
    }

    public static func key(_ date: Date, calendar: Calendar = calendar()) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    static func monday(_ date: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: date)
        let back = (calendar.component(.weekday, from: start) + 5) % 7
        return calendar.date(byAdding: .day, value: -back, to: start) ?? start
    }

    /// "5h 12m", "6h", "48m".
    public static func hours(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// "swift and 2 more"-free: just how many commits wait on this Mac.
    public static func unpushed(_ state: PocketMacState?) -> Int {
        (state?.safety?.repos ?? []).reduce(0) { $0 + $1.unpushed }
    }

    public static func today(_ state: PocketMacState?, now: Date, calendar: Calendar = calendar()) -> PocketRecap.Day? {
        state?.recap?.days.last { $0.key == key(now, calendar: calendar) }
    }

    /// The week `now` is in; on a Monday the one that just ended, since the
    /// new one has nothing to say yet.
    public static func week(_ recap: PocketRecap?, now: Date, calendar: Calendar = calendar()) -> PocketWeek? {
        guard let recap else { return nil }
        let isLast = calendar.component(.weekday, from: now) == 2
        let start = monday(now, calendar: calendar)
        let monday = isLast ? calendar.date(byAdding: .day, value: -7, to: start) ?? start : start
        let byKey = Dictionary(recap.days.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
        let most = dates.compactMap { byKey[key($0, calendar: calendar)]?.seconds }.max() ?? 0
        var marked = false
        let bars = dates.map { date -> PocketWeek.Bar in
            let seconds = byKey[key(date, calendar: calendar)]?.seconds ?? 0
            let longest = !marked && most > 0 && seconds == most
            if longest { marked = true }
            return PocketWeek.Bar(date: date, seconds: seconds, longest: longest)
        }
        let passed = dates.filter { $0 <= now }
        let tasks = passed.map { byKey[key($0, calendar: calendar)]?.tasks }
        let total = bars.reduce(0) { $0 + $1.seconds }
        guard total > 0 else { return nil }
        return PocketWeek(monday: monday, bars: bars, seconds: total, longest: bars.first(where: \.longest),
                          language: recap.languages[key(monday, calendar: calendar)],
                          tasks: tasks.contains(where: { $0 == nil }) ? nil : tasks.compactMap { $0 }.reduce(0, +), isLast: isLast)
    }

    /// "Thursday".
    public static func weekday(_ date: Date, short: Bool = false, calendar: Calendar = calendar()) -> String {
        let names = short ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            : ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return names[calendar.component(.weekday, from: date) - 1]
    }

    /// "48m short of your goal.", "12m past your goal.", or nil without a goal.
    public static func goalLine(_ seconds: Int, goal: Int?) -> String? {
        guard let goal, goal > 0 else { return nil }
        let gap = seconds / 60 - goal / 60
        if gap == 0 { return "right on your goal." }
        return gap < 0 ? "\(hours(-gap * 60)) short of your goal." : "\(hours(gap * 60)) past your goal."
    }

    // MARK: The recap as a notification

    /// Tonight's title and text; nil when the day has nothing to say.
    public static func night(_ state: PocketMacState?, now: Date, calendar: Calendar = calendar()) -> (title: String, body: String)? {
        guard let state, let day = today(state, now: now, calendar: calendar) else { return nil }
        let tasks = day.tasks ?? 0
        guard day.seconds >= 60 || tasks > 0 else { return nil }
        let title = day.seconds >= 60 ? "\(hours(day.seconds)) of coding today" : "No coding today"
        var parts: [String] = []
        if day.seconds >= 60, let goal = goalLine(day.seconds, goal: state.recap?.goalSeconds) {
            parts.append(goal.prefix(1).uppercased() + goal.dropFirst())
        }
        let commits = unpushed(state)
        let push = "\(count(commits, "commit", "commits")) still \(commits == 1 ? "needs" : "need") a push"
        if tasks > 0 {
            parts.append("Claude finished \(count(tasks, "task", "tasks"))" + (commits > 0 ? ", and \(push)." : "."))
        } else if commits > 0 {
            parts.append(push.prefix(1).uppercased() + push.dropFirst() + ".")
        }
        return (title, parts.isEmpty ? "Open Pocket for the whole day." : parts.joined(separator: " "))
    }

    public static func weekly(_ week: PocketWeek) -> (title: String, body: String) {
        var parts: [String] = []
        if let longest = week.longest { parts.append("\(weekday(longest.date)) was your longest day at \(hours(longest.seconds)).") }
        if let language = week.language { parts.append("Mostly \(language.name).") }
        return ("\(hours(week.seconds)) of coding \(week.isLast ? "last week" : "this week")", parts.joined(separator: " "))
    }
}
