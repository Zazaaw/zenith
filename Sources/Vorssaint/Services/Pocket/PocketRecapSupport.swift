// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: what Pocket's recaps count, day by day: the languages
// WakaTime named and the turns Claude Code finished in each folder. Pure and
// compiled into the tests; `PocketRecapPart` keeps it. Coding time itself
// comes from WakaTime's own history. It stays on this Mac (never backed up)
// and goes to the paired phone sealed.

struct PocketDayLog: Codable, Equatable {
    struct Folder: Codable, Equatable { var tasks = 0; var files = 0 }
    struct Day: Codable, Equatable {
        var folders: [String: Folder] = [:]
        /// Seconds by language, as last read that day.
        var languages: [String: Double] = [:]
        var tasks: Int { folders.values.reduce(0) { $0 + $1.tasks } }
    }

    static let key = "zenithPocketDayLog"
    static let kept = 15

    /// The day counting began: days before it have no count, not zero.
    var since = ""
    var days: [String: Day] = [:]

    mutating func finished(_ folder: String, files: Int, on day: String) {
        open(day)
        days[day]?.folders[folder, default: Folder()].tasks += 1
        days[day]?.folders[folder]?.files += max(0, files)
    }

    mutating func read(_ languages: [(name: String, seconds: Double)], on day: String) {
        guard !languages.isEmpty else { return }
        open(day)
        days[day]?.languages = Dictionary(languages.prefix(12).map { ($0.name, $0.seconds) }, uniquingKeysWith: +)
    }

    private mutating func open(_ day: String) {
        if since.isEmpty { since = day }
        guard days[day] == nil else { return }
        days[day] = Day()
        for old in days.keys.sorted().dropLast(Self.kept) { days[old] = nil }
    }

    /// The state's part: two weeks of days with a number, today's folders,
    /// and each week's main language when the log saw most of its time.
    func recap(history: [String: Double], goalMinutes: Int, now: Date, calendar: Calendar) -> PocketRecap {
        let start = calendar.startOfDay(for: now)
        let dates = (0..<14).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
        let countingSince = since.isEmpty ? PocketRecapPresentation.key(now, calendar: calendar) : since
        var weeks: [String: (seconds: Double, languages: [String: Double])] = [:]
        let days = dates.compactMap { date -> PocketRecap.Day? in
            let key = PocketRecapPresentation.key(date, calendar: calendar)
            let seconds = history[key].flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let back = (calendar.component(.weekday, from: date) + 5) % 7
            if let monday = calendar.date(byAdding: .day, value: -back, to: date) {
                let week = PocketRecapPresentation.key(monday, calendar: calendar)
                weeks[week, default: (0, [:])].seconds += seconds ?? 0
                weeks[week]?.languages.merge(self.days[key]?.languages ?? [:], uniquingKeysWith: +)
            }
            let tasks = key >= countingSince ? self.days[key]?.tasks ?? 0 : nil
            guard seconds != nil || tasks != nil else { return nil }
            return PocketRecap.Day(key: key, seconds: Int(seconds ?? 0), tasks: tasks)
        }
        let today = self.days[PocketRecapPresentation.key(now, calendar: calendar)]?.folders ?? [:]
        let projects = today.map { PocketRecap.Project(name: $0.key, tasks: $0.value.tasks, files: $0.value.files) }
            .sorted { ($0.tasks, $1.name) > ($1.tasks, $0.name) }
        let languages = weeks.compactMapValues { week -> PocketRecap.Language? in
            let seen = week.languages.values.reduce(0, +)
            guard seen > 0, seen >= week.seconds * 0.7, let top = week.languages.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return nil }
            return PocketRecap.Language(name: top.key, percent: Int((top.value / seen * 100).rounded()))
        }
        return PocketRecap(goalSeconds: goalMinutes > 0 ? goalMinutes * 60 : nil, days: days,
                           projects: Array(projects.prefix(6)), languages: languages)
    }
}

enum PocketIdleRules {
    /// Untouched this long, the person is away from the Mac.
    static let after: TimeInterval = 120
    /// How often it's looked at, only while Claude Code waits.
    static let check: TimeInterval = 30
}
