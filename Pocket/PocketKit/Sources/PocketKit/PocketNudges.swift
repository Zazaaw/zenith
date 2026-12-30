// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// A reminder a module plans ahead on its own (new oil, a place, something
/// saved for later). Kept apart from `PocketAlerts`, which tells what the Mac says.
public struct PocketNudge: Hashable, Sendable, Identifiable {
    /// The same id takes the place of the one before it.
    public var id: String
    public var title: String
    public var body: String
    public var at: Date
    public var route: PocketAlert.Route
    public init(id: String, title: String, body: String, at: Date, route: PocketAlert.Route) {
        self.id = id; self.title = title; self.body = body; self.at = at; self.route = route
    }

    /// The day at 09.00, or the next one when that has passed.
    static func morning(_ day: Date, now: Date, calendar: Calendar) -> Date {
        let first = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        guard first <= now else { return first }
        return calendar.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime) ?? now
    }
}
