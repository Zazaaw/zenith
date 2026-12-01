// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: the reminder before Pocket on the paired iPhone expires. A
// Pocket signed by a free Apple ID's Personal Team stops opening 7 days
// after each install; the phone reads the date from its own profile
// (PocketProvision) and sends it with its battery report. Everything here is
// pure and compiled into the tests: which date the Mac keeps, when the
// island says so ("expires tomorrow", once a day before, and "has expired",
// once after), each notice once per date, and the words Settings shows.
// PocketExpiryReminder keeps the timer; the notice center shows the notice.

extension PocketDefaults {
    /// The island's reminder before Pocket expires. On by default: a phone
    /// app that stops opening is worth a word ahead of time.
    static let expiryReminder = "zenithPocketExpiryReminder"   // Bool, default true
    /// The last expiry the paired iPhone reported, with the notices already
    /// shown for it (JSON PocketExpiryRecord). This Mac's own state, like
    /// `lastSeen`: never in settings backups, gone with the pairing.
    static let expiry = "zenithPocketExpiry"
}

/// The two notices, each shown once per expiry date.
enum PocketExpiryNotice: String, Codable, CaseIterable {
    /// About a day ahead: "Zenith Pocket expires tomorrow".
    case tomorrow
    /// Once the date has passed: "Zenith Pocket has expired".
    case expired
}

/// What the Mac knows of the paired iPhone's Pocket: when it expires, the
/// iPhone's name as its report gives it, and the notices already shown.
struct PocketExpiryRecord: Codable, Equatable {
    var expiresAt: Date
    var phone: String?
    var noticed: Set<PocketExpiryNotice> = []
}

// MARK: - Keeping the date

enum PocketExpiryRules {
    /// The first notice, this long before the date.
    static let lead: TimeInterval = 24 * 3600
    /// A date further out than this, or this far gone, is a clock gone
    /// wrong rather than a profile (a paid team's profile lasts a year).
    static let plausibleAhead: TimeInterval = 400 * 24 * 3600
    static let plausibleBehind: TimeInterval = 365 * 24 * 3600

    /// Whether the reminder runs: Pocket on, and the reminder's switch.
    static func remindersOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: PocketDefaults.enabled)
            && (defaults.object(forKey: PocketDefaults.expiryReminder) as? Bool ?? true)
    }

    /// What the Mac keeps after a report read at `readAt`. A new date
    /// (a reinstall) starts afresh; the same date keeps the notices shown.
    /// A report without one (an older Pocket, or an App Store or TestFlight
    /// install) leaves the kept date alone, unless the report was read past
    /// that date: the app evidently still opens, so the date no longer applies.
    static func merged(_ current: PocketExpiryRecord?, reported: Date?, phone: String?, readAt: Date,
                       now: Date) -> PocketExpiryRecord? {
        let name = phone.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        guard let reported else {
            guard var kept = current else { return nil }
            if readAt > kept.expiresAt { return nil }
            if let name { kept.phone = name }
            return kept
        }
        guard reported.timeIntervalSince(now) < plausibleAhead, now.timeIntervalSince(reported) < plausibleBehind else {
            return current
        }
        if var kept = current, sameDate(kept.expiresAt, reported) {
            if let name { kept.phone = name }
            return kept
        }
        return PocketExpiryRecord(expiresAt: reported, phone: name ?? current?.phone)
    }

    /// Dates travel through JSON; a second either way is the same profile.
    static func sameDate(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 1 }

    static func load(in defaults: UserDefaults = .standard) -> PocketExpiryRecord? {
        guard let data = defaults.data(forKey: PocketDefaults.expiry) else { return nil }
        return try? JSONDecoder().decode(PocketExpiryRecord.self, from: data)
    }

    static func save(_ record: PocketExpiryRecord?, in defaults: UserDefaults = .standard) {
        guard let record, let data = try? JSONEncoder().encode(record) else {
            defaults.removeObject(forKey: PocketDefaults.expiry)
            return
        }
        defaults.set(data, forKey: PocketDefaults.expiry)
    }
}

// MARK: - When the island says so

enum PocketExpirySchedule {
    /// The notice due at `now`: "has expired" once the date has passed,
    /// "expires tomorrow" in the day before it; each once per date.
    static func due(_ record: PocketExpiryRecord, now: Date) -> PocketExpiryNotice? {
        if now >= record.expiresAt { return record.noticed.contains(.expired) ? nil : .expired }
        if now >= record.expiresAt.addingTimeInterval(-PocketExpiryRules.lead) {
            return record.noticed.contains(.tomorrow) ? nil : .tomorrow
        }
        return nil
    }

    /// The record once `notice` has shown. "Has expired" stands for both:
    /// a day before that went by unseen (the Mac asleep) is not announced late.
    static func marking(_ notice: PocketExpiryNotice, in record: PocketExpiryRecord) -> PocketExpiryRecord {
        var record = record
        record.noticed.insert(notice)
        if notice == .expired { record.noticed.insert(.tomorrow) }
        return record
    }

    /// The next moment a notice falls due after `now`; nil once both have
    /// shown. One timer waits for it; nothing polls.
    static func nextWake(_ record: PocketExpiryRecord, now: Date) -> Date? {
        let warning = record.expiresAt.addingTimeInterval(-PocketExpiryRules.lead)
        if now < warning, !record.noticed.contains(.tomorrow) { return warning }
        if now < record.expiresAt, !record.noticed.contains(.expired) { return record.expiresAt }
        return nil
    }
}

// MARK: - Words

enum PocketExpiryText {
    /// How Settings colours the line: the warning colour on the last day,
    /// the error colour once expired.
    enum Tone: Equatable { case normal, lastDay, expired }

    /// The notice's glyph and the Settings line's, in amber or red as the tone says.
    static let symbol = "iphone.badge.exclamationmark"

    static func tone(_ record: PocketExpiryRecord, now: Date) -> Tone {
        let left = record.expiresAt.timeIntervalSince(now)
        return left <= 0 ? .expired : left < PocketExpiryRules.lead ? .lastDay : .normal
    }

    /// The iPhone by its name, or "your iPhone" before a report names it.
    static func phone(_ record: PocketExpiryRecord, text: ZenithPocketExpiryStrings) -> String {
        record.phone ?? text.yourIPhone
    }

    /// Whole days left, rounded, so a fresh install reads "7 days" rather
    /// than "6 days" a minute after it.
    static func daysLeft(_ record: PocketExpiryRecord, now: Date) -> Int {
        max(1, Int((record.expiresAt.timeIntervalSince(now) / 86_400).rounded()))
    }

    /// Settings' line: "Pocket on Faiz’s iPhone expires in 3 days (Thu 4 Dec)",
    /// "… expires today at 14:05", "… expires tomorrow at 09:30" on the last
    /// day, "… expired on Thu 4 Dec" after.
    static func line(_ record: PocketExpiryRecord, now: Date, locale: Locale, calendar: Calendar = .current,
                     text: ZenithPocketExpiryStrings) -> String {
        let phone = phone(record, text: text)
        switch tone(record, now: now) {
        case .expired:
            return text.expired(phone, date: day(record.expiresAt, locale: locale, calendar: calendar))
        case .lastDay:
            let time = time(record.expiresAt, locale: locale, calendar: calendar)
            return calendar.isDate(record.expiresAt, inSameDayAs: now)
                ? text.expiresToday(phone, time: time) : text.expiresTomorrow(phone, time: time)
        case .normal:
            return text.expiresIn(phone, days: daysLeft(record, now: now),
                                  date: day(record.expiresAt, locale: locale, calendar: calendar))
        }
    }

    /// The notice's title and line. A day ahead it says "tomorrow", or
    /// "today" when the date falls on the same day (a Mac that woke late).
    static func notice(_ notice: PocketExpiryNotice, record: PocketExpiryRecord, now: Date,
                       calendar: Calendar = .current, text: ZenithPocketExpiryStrings) -> (title: String, subtitle: String) {
        let phone = phone(record, text: text)
        switch notice {
        case .expired:
            return (text.expiredTitle, text.useAgain(phone))
        case .tomorrow:
            let today = calendar.isDate(record.expiresAt, inSameDayAs: now)
            return (today ? text.todayTitle : text.tomorrowTitle, text.keepWorking(phone))
        }
    }

    /// "Thu 4 Dec" (en_GB), "Thu, Dec 4" (en_US): the locale's own order.
    static func day(_ date: Date, locale: Locale, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    /// The locale's short time: "14:05", "2:05 PM".
    static func time(_ date: Date, locale: Locale, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
