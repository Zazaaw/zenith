// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The terminal widget's text: a prompt, commands and what they answer, on
/// plain values. The widget draws the parts that tick by themselves (the
/// clock, a turn's length); the rest is as of the last reload.
public enum PocketTerminal {
    public enum Tab: String, CaseIterable, Sendable {
        case phone, mac, claude
        public var title: String {
            switch self {
            case .phone: return "iPhone"
            case .mac: return "Mac"
            case .claude: return "Claude"
            }
        }
    }

    public enum Tone: Hashable, Sendable { case plain, dim, good, attention, progress }

    public enum Part: Hashable, Sendable {
        case text(String, Tone)
        /// The time now, ticking.
        case clock
        /// How long since, ticking.
        case since(Date, Tone)
    }

    public typealias Line = [Part]

    /// What this iPhone knows of itself.
    public struct Phone: Hashable, Sendable {
        public var percent: Int?
        public var charging: Bool
        public var freeBytes: Int64?
        /// When Pocket was last opened: the terminal's last login.
        public var openedAt: Date?
        public init(percent: Int? = nil, charging: Bool = false, freeBytes: Int64? = nil, openedAt: Date? = nil) {
            self.percent = percent; self.charging = charging; self.freeBytes = freeBytes; self.openedAt = openedAt
        }
    }

    static let prompt = "p441z ~ %"

    static func command(_ text: String, short: Bool = false) -> Line {
        [.text(short ? "% " : prompt + " ", .dim), .text(text, .plain)]
    }

    /// "Tue 29 Dec 2026" or, short, "Tue 29 Dec".
    static func date(_ date: Date, short: Bool = false, calendar: Calendar) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let day = "\(PocketRecapPresentation.weekday(date, short: true, calendar: calendar)) \(p.day ?? 0) \(months[(p.month ?? 1) - 1])"
        return short ? day : day + " \(p.year ?? 0)"
    }

    static func battery(_ percent: Int?, charging: Bool, pluggedIn: Bool = false, name: String?) -> Line {
        guard let percent else { return [.text("no reading yet", .dim)] }
        let lead = name.map { "\($0) \(percent)%, " } ?? "\(percent)%, "
        if charging { return [.text(lead, .plain), .text(percent >= 100 ? "full" : "charging", .good)] }
        if pluggedIn { return [.text(lead, .plain), .text("plugged in", .good)] }
        return [.text(lead, .plain), .text("on battery", percent <= PocketWake.lowBattery ? .attention : .dim)]
    }

    public static func phone(_ phone: Phone, now: Date, calendar: Calendar = PocketRecapPresentation.calendar()) -> [Line] {
        var lines: [Line] = []
        if let opened = phone.openedAt {
            let at = PocketWidgetPresentation.clock(opened, timeZone: calendar.timeZone)
            lines.append([.text("Last login: \(date(opened, short: true, calendar: calendar)) at \(at)", .dim)])
        }
        lines += [command("date"), [.text(date(now, calendar: calendar) + ", ", .plain), .clock],
                  command("batt"), battery(phone.percent, charging: phone.charging, name: "iPhone")]
        if let free = phone.freeBytes { lines += [command("df -h"), [.text(gigabytes(free) + " free", .plain)]] }
        return lines
    }

    /// The small widget: the date, a large clock (drawn by the widget) and the battery.
    public static func small(_ phone: Phone, now: Date, calendar: Calendar = PocketRecapPresentation.calendar()) -> (above: [Line], below: [Line]) {
        ([command("date", short: true)],
         [[.text(date(now, short: true, calendar: calendar), .plain)], command("batt", short: true),
          battery(phone.percent, charging: phone.charging, name: nil)])
    }

    public static func mac(_ snapshot: PocketWidgetSnapshot?, paired: Bool, now: Date,
                           calendar: Calendar = PocketRecapPresentation.calendar()) -> [Line] {
        guard paired else { return [command("ssh mac"), [.text("not paired, open Pocket", .attention)]] }
        guard let mac = snapshot?.mac else { return [command("ssh mac"), [.text("waiting for your Mac", .dim)]] }
        let state = mac.state
        let reachable = PocketWidgetPresentation.reachable(mac, now: now)
        var lines: [Line] = [command("ssh mac batt")]
        if !reachable {
            lines.append([.text("asleep or offline", .attention)])
        } else if let battery = state.battery {
            lines.append(self.battery(battery.percent, charging: battery.charging, pluggedIn: battery.pluggedIn == true, name: state.macName))
        } else {
            lines.append([.text("\(state.macName), online", .plain)])
        }
        if let safety = state.safety {
            lines.append(command("git status"))
            let waiting = safety.repos.filter { $0.unpushed > 0 }
            if let first = waiting.first {
                let commits = PocketRecapPresentation.count(first.unpushed, "commit", "commits")
                let more = waiting.count > 1 ? ", \(waiting.count - 1) more" : ""
                lines.append([.text(first.name + ": ", .plain), .text("\(commits) to push\(more)", .attention)])
            } else {
                lines.append([.text("everything is pushed", .good)])
            }
        }
        if let prayer = nextPrayer(state, now: now) {
            lines += [command("next"), [.text("\(prayer.name) at \(PocketWidgetPresentation.clock(prayer.at, timeZone: calendar.timeZone))", .plain)]]
        }
        lines.append([.text("heard from the Mac at \(PocketWidgetPresentation.clock(mac.heardAt, timeZone: calendar.timeZone))", .dim)])
        return lines
    }

    static func nextPrayer(_ state: PocketMacState, now: Date) -> PocketMacState.Prayer? {
        let all = (state.prayers ?? []) + (state.prayersAhead ?? []) + (state.nextPrayer.map { [$0] } ?? [])
        return all.filter { $0.at > now }.min { $0.at < $1.at }
    }

    public static func claude(_ snapshot: PocketWidgetSnapshot?, paired: Bool, now: Date,
                              calendar: Calendar = PocketRecapPresentation.calendar()) -> [Line] {
        let ask = command("claude status")
        guard paired else { return [ask, [.text("not paired, open Pocket", .attention)]] }
        guard let mac = snapshot?.mac else { return [ask, [.text("waiting for your Mac", .dim)]] }
        guard PocketWidgetPresentation.reachable(mac, now: now) else { return [ask, [.text("your Mac is asleep or offline", .attention)]] }
        var lines: [Line] = [ask]
        let state = mac.state
        let session = PocketPresentation.claudeFocus(state.claude, chosen: nil)
        if let question = state.questions.first {
            lines.append([.text("needs you", .attention), .text(" in \(question.project)", .plain)])
            lines.append(field("asks", question.detail.isEmpty ? question.tool : question.detail))
        } else if let session, session.state == .working {
            var line: Line = [.text("working", .progress), .text(" in \(session.project)", .plain)]
            if let started = session.turnStartedAt { line += [.text(", ", .plain), .since(started, .plain)] }
            lines.append(line)
            if let step = session.steps.last { lines.append(field("now", PocketPresentation.claudeActivity(step))) }
        } else if let session, session.state == .waiting {
            lines.append([.text("done", .good), .text(" in \(session.project), your turn", .plain)])
        } else {
            lines.append([.text("idle", .dim)])
        }
        if let tasks = PocketRecapPresentation.today(state, now: now, calendar: calendar)?.tasks, tasks > 0 {
            lines.append(field("today", PocketRecapPresentation.count(tasks, "task finished", "tasks finished")))
        }
        return lines
    }

    /// What reloads the widget when it changes: not the step Claude is on,
    /// nor when the Mac was heard, which would spend iOS's reloads.
    static func glance(_ snapshot: PocketWidgetSnapshot?, now: Date) -> [String] {
        func plain(_ lines: [Line]) -> String {
            lines.map { line in
                line.map { part in
                    switch part {
                    case .text(let text, _): return text
                    case .clock: return ""
                    case .since(let date, _): return "\(Int(date.timeIntervalSince1970))"
                    }
                }.joined()
            }.filter { !$0.hasPrefix("heard from") && !$0.hasPrefix("now ") }.joined(separator: "/")
        }
        return [plain(mac(snapshot, paired: true, now: now)), plain(claude(snapshot, paired: true, now: now))]
    }

    /// Whether there is a turn to put on the Lock Screen.
    public static func canFollow(_ snapshot: PocketWidgetSnapshot?, now: Date) -> Bool {
        guard let mac = snapshot?.mac, PocketWidgetPresentation.reachable(mac, now: now) else { return false }
        return !mac.state.questions.isEmpty || PocketPresentation.claudeFocus(mac.state.claude, chosen: nil)?.state == .working
    }

    private static func field(_ name: String, _ value: String) -> Line {
        [.text(name + String(repeating: " ", count: max(1, 7 - name.count)), .dim), .text(value, .plain)]
    }

    /// "29.6 GB", decimal as iOS's Settings counts.
    static func gigabytes(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }
}
