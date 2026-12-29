// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The apps a free Apple ID signs for 7 days at a time (Pocket, and any
/// other whose install script left a note on the Mac), and what Zenith is
/// doing about them right now.
public struct PocketRenew: Codable, Hashable, Sendable {
    public struct App: Codable, Hashable, Sendable, Identifiable {
        /// The bundle identifier; what the phone names in `PocketCommand.renew`.
        public var id: String
        public var name: String
        public var expiresAt: Date?
        public var installedAt: Date?
        public init(id: String, name: String, expiresAt: Date? = nil, installedAt: Date? = nil) {
            self.id = id; self.name = name; self.expiresAt = expiresAt; self.installedAt = installedAt
        }
    }

    public enum Phase: String, Codable, Sendable { case reaching, signing, installing }

    /// Apps being renewed, in turn.
    public struct Job: Codable, Hashable, Sendable {
        public var apps: [String]
        public var current: String
        public var phase: Phase
        public var startedAt: Date
        public init(apps: [String], current: String, phase: Phase, startedAt: Date) {
            self.apps = apps; self.current = current; self.phase = phase; self.startedAt = startedAt
        }
    }

    public enum Reason: String, Codable, Sendable {
        /// The Mac can't reach the iPhone.
        case away
        /// Signed, but the iPhone didn't take it: locked, or gone halfway.
        case locked
        /// Xcode on the Mac has no Apple ID to sign with.
        case signedOut
        /// The build or the signing failed.
        case failed
    }

    /// A renewal asked for that stopped.
    public struct Failure: Codable, Hashable, Sendable {
        public var apps: [String]
        public var app: String
        public var reason: Reason
        public var at: Date
        public init(apps: [String], app: String, reason: Reason, at: Date) {
            self.apps = apps; self.app = app; self.reason = reason; self.at = at
        }
    }

    public var apps: [App]
    public var job: Job?
    public var failure: Failure?
    /// Zenith renews on its own in an app's last two days.
    public var auto: Bool

    public init(apps: [App], job: Job? = nil, failure: Failure? = nil, auto: Bool = true) {
        self.apps = apps; self.job = job; self.failure = failure; self.auto = auto
    }

    /// Pocket itself: renewed last, since installing closes it.
    public static let pocket = "id.satuvisual.zenith.pocket"
}

/// What the Renew page says, from what the Mac last told it.
public enum PocketRenewPresentation {
    public static let life = 7
    /// Zenith starts on its own this long before the end.
    public static let window: TimeInterval = 2 * 86_400
    /// A job the Mac stopped talking about, or a failure nobody needs anymore.
    public static let jobStale: TimeInterval = 25 * 60
    public static let failureStale: TimeInterval = 10 * 60

    /// Whole days left; an app signed in the last couple of hours has all 7.
    public static func days(_ app: PocketRenew.App, now: Date) -> Int? {
        app.expiresAt.map { max(0, Int(($0.timeIntervalSince(now) / 86_400 + 0.1).rounded(.down))) }
    }

    public static func left(_ app: PocketRenew.App, now: Date) -> String {
        guard let end = app.expiresAt, let days = days(app, now: now) else { return "date unknown" }
        if end <= now { return "expired" }
        if days == 0 { return count(max(1, Int(end.timeIntervalSince(now) / 3600)), "hour") + " left" }
        return count(days, "day") + " left"
    }

    /// The app that runs out first.
    public static func first(_ apps: [PocketRenew.App]) -> PocketRenew.App? {
        apps.filter { $0.expiresAt != nil }.min { $0.expiresAt! < $1.expiresAt! }
    }

    public static func isFresh(_ app: PocketRenew.App, now: Date) -> Bool { (days(app, now: now) ?? 0) >= life }

    /// The Shelf's line.
    public static func caption(_ renew: PocketRenew?, now: Date) -> String {
        guard let renew else { return "waiting for your Mac" }
        if job(renew, now: now) != nil { return "renewing now" }
        return first(renew.apps).map { left($0, now: now) } ?? "nothing to renew"
    }

    public static func sentence(_ renew: PocketRenew?, now: Date, calendar: Calendar = .current) -> PocketSentence {
        guard let renew else {
            return PocketSentence(lead: "", value: "Waiting", after: " for your Mac.", rest: "It knows how long each app has left.", tone: .plain)
        }
        guard let app = first(renew.apps), let end = app.expiresAt, let days = days(app, now: now) else {
            return PocketSentence(lead: "", value: "Nothing", after: " to renew.", rest: "Apps you install from this Mac show up here.", tone: .plain)
        }
        let start = weekday(end.addingTimeInterval(-window), calendar)
        if days >= life {
            let who = renew.apps.count == 1 ? "\(app.name) is" : renew.apps.count == 2 ? "Both apps are" : "All apps are"
            return PocketSentence(lead: "\(who) good for ", value: count(days, "day"), after: ".",
                                  rest: renew.auto ? "Zenith takes over from \(start)." : "", tone: .good)
        }
        if end <= now {
            return PocketSentence(lead: "\(app.name) has ", value: "expired", after: ".", rest: "Renew it to open it again.", tone: .alert)
        }
        let rest: String
        if !renew.auto { rest = "Renew it before \(weekday(end, calendar))." }
        else if now >= end.addingTimeInterval(-window) { rest = "Zenith renews it by itself as soon as this iPhone is near." }
        else { rest = "Zenith renews it by itself from \(start)." }
        let value = days == 0 ? String(left(app, now: now).dropLast(5)) : count(days, "day")
        return PocketSentence(lead: "\(app.name) has ", value: value, after: " left.", rest: rest, tone: days < 2 ? .attention : .good)
    }

    /// What the main button renews, Pocket last; empty when all are fresh.
    public static func due(_ renew: PocketRenew, now: Date) -> [PocketRenew.App] {
        inTurn(renew.apps.filter { !isFresh($0, now: now) })
    }

    public static func inTurn(_ apps: [PocketRenew.App]) -> [PocketRenew.App] {
        apps.filter { $0.id != PocketRenew.pocket } + apps.filter { $0.id == PocketRenew.pocket }
    }

    public static func button(_ due: [PocketRenew.App], of all: Int) -> String {
        due.count == 1 ? "Renew \(due[0].name)" : due.count == 2 && all == 2 ? "Renew both" : "Renew all"
    }

    // MARK: The week

    public struct Day: Hashable, Sendable { public let name: String, number: String }

    /// Today and the seven days after it.
    public static func week(now: Date, calendar: Calendar = .current) -> [Day] {
        (0...life).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }
            .map { Day(name: format("EEE", $0, calendar), number: format("d", $0, calendar)) }
    }

    /// Where an app's bar starts to be Zenith's, and where it ends, as shares
    /// of the week's width; nil without a date.
    public static func bar(_ app: PocketRenew.App, now: Date, calendar: Calendar = .current) -> (from: Double, turns: Double, ends: Double)? {
        guard let end = app.expiresAt else { return nil }
        let start = calendar.startOfDay(for: now), width = Double(life + 1) * 86_400
        func at(_ date: Date) -> Double { min(1, max(0, date.timeIntervalSince(start) / width)) }
        let from = at(now), ends = at(end)
        guard ends > from else { return nil }
        return (from, max(from, at(end.addingTimeInterval(-window))), ends)
    }

    public static func until(_ app: PocketRenew.App, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let end = app.expiresAt else { return "date unknown" }
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        time.timeZone = calendar.timeZone
        return (end <= now ? "ended " : "until ") + format("EEE", end, calendar) + " " + end.formatted(time)
    }

    // MARK: Going through it

    public enum Mark: Hashable, Sendable { case done, now, stopped, next }
    public struct Step: Hashable, Sendable, Identifiable {
        public let id: Int
        public let text: String
        public let mark: Mark
    }

    /// The job, unless the Mac went quiet on it long ago.
    public static func job(_ renew: PocketRenew?, now: Date) -> PocketRenew.Job? {
        renew?.job.flatMap { now.timeIntervalSince($0.startedAt) < jobStale ? $0 : nil }
    }

    public static func failure(_ renew: PocketRenew?, now: Date) -> PocketRenew.Failure? {
        guard let renew, job(renew, now: now) == nil else { return nil }
        // Signed out doesn't mend itself: it stays until the next try.
        return renew.failure.flatMap { $0.reason == .signedOut || now.timeIntervalSince($0.at) < failureStale ? $0 : nil }
    }

    /// Every step of renewing `apps`, up to where it is. `current` nil: the
    /// Mac hasn't answered yet.
    public static func steps(_ ids: [String], names: [String: String], current: String?, phase: PocketRenew.Phase?, stopped: Bool) -> [Step] {
        var texts = ["Reaching your Mac"]
        var at = 0
        for id in ids {
            let name = names[id] ?? id
            let first = texts.count
            if id == PocketRenew.pocket { texts += ["Signing \(name)", "Installing \(name), it closes now"] } else { texts.append("Signing and installing \(name)") }
            if id == current { at = id == PocketRenew.pocket && phase == .installing ? first + 1 : first }
        }
        return texts.enumerated().map { index, text in
            Step(id: index, text: text, mark: index < at ? .done : index > at ? .next : stopped ? .stopped : .now)
        }
    }

    public static func trouble(_ reason: PocketRenew.Reason?) -> (title: String, detail: String) {
        switch reason {
        case nil: ("Your Mac didn't answer.", "Wake it up and put both on the same Wi-Fi. Nothing has changed yet.")
        case .away: ("Your Mac can't reach this iPhone.", "Put both on the same Wi-Fi and keep this iPhone unlocked, then try again.")
        case .locked: ("This iPhone locked halfway.", "Unlock it and keep the screen on. The app you have still works.")
        case .signedOut: ("Xcode is signed out on your Mac.", "Add your Apple ID in Xcode, Settings, Accounts, then try again. The app you have still works.")
        case .failed: ("The signing failed on your Mac.", "Zenith keeps the log on your Mac. The app you have still works.")
        }
    }

    // MARK: Words

    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    private static func weekday(_ date: Date, _ calendar: Calendar) -> String { format("EEEE", date, calendar) }

    private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
