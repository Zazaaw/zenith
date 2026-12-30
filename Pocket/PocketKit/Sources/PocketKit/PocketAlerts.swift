// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Pocket's own notifications. A free Apple ID has no push, so all of them
// are local: the recaps, prayer times, the meter readings and the reinstall
// reminder are planned ahead and wait in iOS; the rest are posted when the Mac's signal
// (PocketWake) or a background refresh brings news. What to say, and
// whether, is decided here on plain values.

/// What the person chose in Settings → Notifications.
public struct PocketAlertSettings: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case night, week, prayer, look, claude, meter }
    public enum WeekTime: String, Codable, CaseIterable, Sendable {
        case friday, sunday, monday
        /// Calendar's weekday (1 = Sunday) and the hour.
        public var moment: (weekday: Int, hour: Int) {
            switch self {
            case .friday: return (6, 17)
            case .sunday: return (1, 20)
            case .monday: return (2, 8)
            }
        }
        public var title: String {
            switch self {
            case .friday: return "Friday 17.00"
            case .sunday: return "Sunday 20.00"
            case .monday: return "Monday 08.00"
            }
        }
    }
    public enum Look: String, Codable, CaseIterable, Sendable { case sites, batteries, backup }

    public static let nightChoices = [20 * 60, 21 * 60 + 30, 22 * 60 + 30]
    public static let prayerChoices = [0, 5, 10]
    public static let meterMorningChoices = [7 * 60, 7 * 60 + 45, 8 * 60 + 30]
    public static let meterEveningChoices = [18 * 60, 18 * 60 + 30, 19 * 60]

    public var on: Set<Kind> = Set(Kind.allCases)
    /// Minutes after midnight.
    public var night = 21 * 60 + 30
    public var week = WeekTime.sunday
    /// Minutes before; 0 is on time.
    public var prayer = 10
    public var look: Set<Look> = Set(Look.allCases)
    /// Claude tells even while the person is at the Mac.
    public var claudeAlways = false
    /// When to read the electricity meter, minutes after midnight.
    public var meterMorning = 7 * 60 + 45
    public var meterEvening = 18 * 60 + 30
    public var hidesDetails = false

    /// The kinds this Pocket had when the choices were kept, so one added
    /// later starts on instead of looking turned off.
    private var known = Set(Kind.allCases)

    public init() {}

    /// A setting an older or newer Pocket didn't write keeps its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        if let kept = try c.decodeIfPresent(Set<Kind>.self, forKey: .on) {
            let before = try c.decodeIfPresent(Set<Kind>.self, forKey: .known) ?? [.night, .week, .prayer, .look, .claude]
            on = kept.union(known.subtracting(before))
        }
        night = try c.decodeIfPresent(Int.self, forKey: .night) ?? night
        week = try c.decodeIfPresent(WeekTime.self, forKey: .week) ?? week
        prayer = try c.decodeIfPresent(Int.self, forKey: .prayer) ?? prayer
        look = try c.decodeIfPresent(Set<Look>.self, forKey: .look) ?? look
        claudeAlways = try c.decodeIfPresent(Bool.self, forKey: .claudeAlways) ?? claudeAlways
        meterMorning = try c.decodeIfPresent(Int.self, forKey: .meterMorning) ?? meterMorning
        meterEvening = try c.decodeIfPresent(Int.self, forKey: .meterEvening) ?? meterEvening
        hidesDetails = try c.decodeIfPresent(Bool.self, forKey: .hidesDetails) ?? hidesDetails
    }

    public static func time(_ minutes: Int) -> String { String(format: "%02d.%02d", minutes / 60, minutes % 60) }

    public func summary(_ kind: Kind) -> String {
        guard on.contains(kind) else { return "off" }
        switch kind {
        case .night: return "every day at " + Self.time(night)
        case .week: return week.title
        case .prayer: return prayer == 0 ? "on time" : "\(prayer) min before"
        case .look:
            let picked = Look.allCases.filter(look.contains).map(\.rawValue)
            return picked.isEmpty ? "nothing picked" : picked.joined(separator: ", ")
        case .claude: return claudeAlways ? "always" : "when you're away from the Mac"
        case .meter: return "every day at \(Self.time(meterMorning)) and \(Self.time(meterEvening))"
        }
    }

    /// "five things", "one thing", "nothing".
    public var count: String {
        ["nothing", "one thing", "two things", "three things", "four things", "five things", "six things"][on.count]
    }
}

public struct PocketAlert: Hashable, Sendable {
    public enum Picture: String, Sendable { case ring, week }
    public enum Route: String, Codable, Sendable { case today, week, prayers, sites, devices, safety, claude, settings, home, power, motor, places, alarm, meetings, wifi }

    public var id: String
    public var kind: PocketAlertSettings.Kind
    public var title: String
    public var body: String
    /// nil: now.
    public var at: Date?
    public var picture: Picture?
    public var route: Route
    /// The question its Allow and Deny answer.
    public var questionID: String?

    public init(id: String, kind: PocketAlertSettings.Kind, title: String, body: String, at: Date? = nil,
                picture: Picture? = nil, route: Route, questionID: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.body = body; self.at = at
        self.picture = picture; self.route = route; self.questionID = questionID
    }
}

public enum PocketAlerts {
    /// A turn shorter than this finishes without an alert.
    public static let shortTurn: TimeInterval = 60
    /// A finished turn or a question older than this is old news.
    public static let fresh: TimeInterval = 15 * 60
    public static let backupDays = 7
    /// Days of meter readings handed to iOS at once: it holds 64 in all.
    public static let meterDays = 5

    // MARK: Planned ahead

    /// Everything iOS can hold already: replaced whenever the numbers or the
    /// choices change.
    public static func planned(_ state: PocketMacState?, heardAt: Date?, settings: PocketAlertSettings, appExpiresAt: Date?,
                               now: Date, calendar: Calendar = PocketRecapPresentation.calendar()) -> [PocketAlert] {
        var alerts: [PocketAlert] = []
        let hides = settings.hidesDetails
        if settings.on.contains(.night), let heardAt, calendar.isDate(heardAt, inSameDayAs: now),
           let at = calendar.date(bySettingHour: settings.night / 60, minute: settings.night % 60, second: 0, of: now), at > now,
           let words = PocketRecapPresentation.night(state, now: now, calendar: calendar) {
            alerts.append(PocketAlert(id: "night", kind: .night, title: hides ? "Your day is ready" : words.title,
                                      body: hides ? hidden : words.body, at: at, picture: hides ? nil : .ring, route: .today))
        }
        if settings.on.contains(.week) {
            let (weekday, hour) = settings.week.moment
            if let at = calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, weekday: weekday), matchingPolicy: .nextTime),
               // The week as it stands belongs to that moment only.
               let week = PocketRecapPresentation.week(state?.recap, now: at, calendar: calendar) {
                let words = PocketRecapPresentation.weekly(week)
                alerts.append(PocketAlert(id: "week", kind: .week, title: hides ? "Your week is ready" : words.title,
                                          body: hides ? hidden : words.body, at: at, picture: hides ? nil : .week, route: .week))
            }
        }
        if settings.on.contains(.prayer) {
            var seen: Set<String> = []
            for prayer in (state?.prayers ?? []) + (state?.prayersAhead ?? []) {
                let at = prayer.at.addingTimeInterval(TimeInterval(-settings.prayer * 60))
                let id = "prayer \(PocketRecapPresentation.key(prayer.at, calendar: calendar)) \(prayer.name)"
                guard at > now, seen.insert(id).inserted else { continue }
                alerts.append(PocketAlert(id: id, kind: .prayer,
                                          title: settings.prayer == 0 ? "It's time for \(prayer.name)" : "\(prayer.name) is in \(settings.prayer) minutes",
                                          body: "At \(clock(prayer.at, calendar)) today.", at: at, route: .prayers))
            }
        }
        if settings.on.contains(.look), let appExpiresAt,
           let before = calendar.date(byAdding: .day, value: -1, to: appExpiresAt),
           let at = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: before), at > now {
            alerts.append(PocketAlert(id: "expires", kind: .look, title: "Pocket stops opening tomorrow",
                                      body: "Leave your Mac on and on this Wi-Fi tonight, so Zenith can renew it.", at: at, route: .settings))
        }
        if settings.on.contains(.meter) {
            for day in 0..<meterDays {
                guard let date = calendar.date(byAdding: .day, value: day, to: now) else { continue }
                for (name, minutes) in [("morning", settings.meterMorning), ("evening", settings.meterEvening)] {
                    guard let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date), at > now else { continue }
                    alerts.append(PocketAlert(id: "meter \(PocketRecapPresentation.key(at, calendar: calendar)) \(name)", kind: .meter,
                                              title: "Time to read the electricity meter",
                                              body: "Tap here and point the camera at it.", at: at, route: .power))
                }
            }
        }
        return alerts
    }

    static let hidden = "Open Pocket to see it."

    // MARK: News

    public struct News: Equatable, Sendable {
        public var post: [PocketAlert] = []
        /// Alerts whose reason is gone: a question answered elsewhere.
        public var withdraw: [String] = []
        /// What was told, for next time.
        public var told: Set<String> = []
    }

    /// What this state is worth telling now, given what was already told.
    public static func news(_ state: PocketMacState, told: Set<String>, settings: PocketAlertSettings, now: Date,
                            calendar: Calendar = PocketRecapPresentation.calendar()) -> News {
        var news = News()
        let hides = settings.hidesDetails
        func tell(_ alert: PocketAlert, _ hiddenTitle: String? = nil) {
            news.told.insert(alert.id)
            guard !told.contains(alert.id), settings.on.contains(alert.kind) else { return }
            var alert = alert
            if hides, let hiddenTitle { alert.title = hiddenTitle; alert.body = hidden }
            news.post.append(alert)
        }

        // Claude. At the Mac nothing is told, nor marked as told: it is once the person leaves.
        let away = settings.claudeAlways || state.locked || state.idle == true
        for question in state.questions {
            let id = "ask \(question.id)"
            if !away, !told.contains(id) { continue }
            tell(PocketAlert(id: id, kind: .claude, title: "Claude needs your answer",
                             body: askBody(question), route: .claude,
                             questionID: question.answerable == true ? question.id : nil), "Claude needs your answer")
        }
        for session in state.claude?.sessions ?? [] where session.state == .waiting || session.state == .done {
            guard let started = session.turnStartedAt, let ended = session.waitingSince else { continue }
            let id = "done \(session.id) \(Int(started.timeIntervalSince1970))"
            let took = ended.timeIntervalSince(started)
            if !told.contains(id) {
                guard away, took >= shortTurn, now.timeIntervalSince(ended) < fresh else { continue }
            }
            let files = session.filesChanged == 0 ? "no files changed" : PocketRecapPresentation.count(session.filesChanged, "file changed", "files changed")
            tell(PocketAlert(id: id, kind: .claude, title: "Claude finished in \(session.project)",
                             body: "\(minutes(took)), \(files).", route: .claude), "Claude finished")
        }

        // Needs a look.
        if settings.look.contains(.sites) {
            for site in state.sites?.sites ?? [] {
                let id = "down \(site.url)"
                if site.status == .down {
                    var body = site.since.map { "It hasn't answered since \(clock($0, calendar))." } ?? "It isn't answering."
                    if let code = site.httpStatus { body += " The last reply was error \(code)." }
                    tell(PocketAlert(id: id, kind: .look, title: "\(site.name) is down", body: body, route: .sites), "Something needs a look")
                } else if site.status == .unknown {
                    if told.contains(id) { news.told.insert(id) }
                } else if told.contains(id), settings.on.contains(.look) {
                    news.withdraw.append(id)
                    news.post.append(PocketAlert(id: "up \(site.url)", kind: .look, title: hides ? "All good again" : "\(site.name) is back",
                                                 body: hides ? hidden : "It answers again as of \(clock(site.checkedAt ?? now, calendar)).", route: .sites))
                }
            }
        }
        if settings.look.contains(.batteries) {
            func low(_ key: String, _ name: String, _ percent: Int, charging: Bool) {
                let id = "low \(key)"
                if charging || percent > PocketWake.lowBattery + 10 { return }
                if percent > PocketWake.lowBattery {
                    if told.contains(id) { news.told.insert(id) }
                    return
                }
                tell(PocketAlert(id: id, kind: .look, title: "\(name) is at \(percent)%", body: "Charge it when you can.", route: .devices),
                     "Something needs a look")
            }
            if let battery = state.battery { low("mac", state.macName, battery.percent, charging: battery.charging || battery.pluggedIn == true) }
            for accessory in state.accessories {
                if let percent = accessory.percent { low(accessory.id, accessory.name, percent, charging: accessory.charging) }
            }
        }
        if settings.look.contains(.backup), let safety = state.safety, safety.timeMachineConfigured == true, let last = safety.lastBackup,
           let days = calendar.dateComponents([.day], from: last, to: now).day {
            let id = "backup \(Int(last.timeIntervalSince1970))"
            if days >= backupDays {
                tell(PocketAlert(id: id, kind: .look, title: "Your Mac hasn't backed up in \(days) days",
                                 body: "Connect the Time Machine disk when you're back at it.", route: .safety), "Something needs a look")
            }
        }
        // An answered question's alert has nothing left to ask.
        news.withdraw += told.filter { $0.hasPrefix("ask ") && !news.told.contains($0) }.sorted()
        return news
    }

    static func askBody(_ question: PocketMacState.AgentQuestion) -> String {
        let what = question.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty else { return "It wants to use \(question.tool) in \(question.project)." }
        let verb: String
        switch question.tool {
        case "Bash": verb = "run"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": verb = "change"
        case "Read": verb = "read"
        case "WebFetch": verb = "open"
        case "AskUserQuestion": return "\(what) In \(question.project)."
        default: return "It wants to use \(question.tool) in \(question.project)."
        }
        return "It wants to \(verb) \(what) in \(question.project)."
    }

    static func minutes(_ interval: TimeInterval) -> String {
        let minutes = max(1, Int((interval / 60).rounded()))
        return minutes < 60 ? PocketRecapPresentation.count(minutes, "minute", "minutes") : PocketPresentation.duration(minutes: minutes)
    }

    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        PocketWidgetPresentation.clock(date, timeZone: calendar.timeZone)
    }
}
