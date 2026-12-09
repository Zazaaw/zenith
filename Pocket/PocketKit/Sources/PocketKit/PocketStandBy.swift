// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The pages of Pocket's StandBy, top to bottom.
public enum PocketStandByPage: String, CaseIterable, Hashable, Sendable, Identifiable {
    case clock, split, music, mac, focus, prayer, batteries

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clock: return "Clock"
        case .split: return "Clock and music"
        case .music: return "Now Playing"
        case .mac: return "Your Mac"
        case .focus: return "Focus"
        case .prayer: return "Prayer"
        case .batteries: return "Batteries"
        }
    }
}

/// StandBy's rules on plain values: which pages have something to show,
/// when news moves it to a page, and when it goes back to the chosen one.
public enum PocketStandBy {
    /// The pages worth a swipe: the clock, the split and the Mac always,
    /// the rest only while they have something on them.
    public static func pages(_ state: PocketMacState?, batteries: Int) -> [PocketStandByPage] {
        PocketStandByPage.allCases.filter { page in
            switch page {
            case .clock, .split, .mac:
                return true
            case .music:
                return state?.nowPlaying != nil
            case .focus:
                guard let state else { return false }
                return (state.coding?.seconds ?? 0) > 0 || !state.sessions.isEmpty || !state.questions.isEmpty
            case .prayer:
                return state?.nextPrayer != nil
            case .batteries:
                return batteries > 0
            }
        }
    }

    /// The page to open on: the one chosen last if it has something, else the clock.
    public static func start(chosen: String?, pages: [PocketStandByPage]) -> PocketStandByPage {
        chosen.flatMap(PocketStandByPage.init(rawValue:)).flatMap { pages.contains($0) ? $0 : nil } ?? .clock
    }

    /// The page news asks for, between two states the phone heard: Focus
    /// when Claude asks something new, Now Playing when music starts (not
    /// on every next song). Nothing without an earlier state to compare.
    public static func jump(from old: PocketMacState?, to new: PocketMacState?) -> PocketStandByPage? {
        guard let old, let new else { return nil }
        let asked = Set(old.questions.map(\.id))
        if new.questions.contains(where: { !asked.contains($0.id) }) { return .focus }
        if new.nowPlaying?.playing == true, old.nowPlaying?.playing != true { return .music }
        return nil
    }

    /// Whether what moved StandBy to `page` has passed: no question left,
    /// the music stopped. Pages it never jumps to are always settled.
    public static func settled(_ page: PocketStandByPage, state: PocketMacState?) -> Bool {
        switch page {
        case .focus: return state?.questions.isEmpty ?? true
        case .music: return state?.nowPlaying?.playing != true
        default: return true
        }
    }

    /// How long after it settles StandBy goes back to the chosen page, so a
    /// short pause doesn't send it away and back.
    public static let settleDelay: TimeInterval = 20

    /// Where `date` falls in its day: 0 at midnight, towards 1 at the next.
    public static func dayFraction(_ date: Date, calendar: Calendar = .current) -> Double {
        let start = calendar.startOfDay(for: date)
        return min(1, max(0, date.timeIntervalSince(start) / 86_400))
    }

    /// Where `now` sits on a line with `times` (today's, in order) spaced
    /// evenly, each at the middle of its own slot: between two of them in
    /// proportion to the time between, from midnight before the first and
    /// to midnight after the last. Even slots keep close names (Maghrib and
    /// Isha) apart, which a line to scale would pile up.
    public static func timeline(_ now: Date, times: [Date], calendar: Calendar = .current) -> Double {
        guard !times.isEmpty else { return dayFraction(now, calendar: calendar) }
        let count = Double(times.count)
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let stops = [(start, 0.0)] + times.enumerated().map { ($0.element, (Double($0.offset) + 0.5) / count) } + [(end, 1.0)]
        for (from, to) in zip(stops, stops.dropFirst()) where now <= to.0 {
            let span = to.0.timeIntervalSince(from.0)
            let part = span > 0 ? min(1, max(0, now.timeIntervalSince(from.0)) / span) : 0
            return from.1 + (to.1 - from.1) * part
        }
        return 1
    }

    /// A wait in words: "2 hours 9 minutes", "1 hour", "45 minutes", "a minute".
    public static func spelled(seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded(.up)))
        let hours = minutes / 60, rest = minutes % 60
        func unit(_ value: Int, _ name: String) -> String { "\(value) \(name)\(value == 1 ? "" : "s")" }
        if hours == 0 { return minutes <= 1 ? "a minute" : unit(minutes, "minute") }
        return rest == 0 ? unit(hours, "hour") : unit(hours, "hour") + " " + unit(rest, "minute")
    }
}
