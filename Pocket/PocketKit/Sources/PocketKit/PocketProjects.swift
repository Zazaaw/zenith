// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

/// Everything the person has online, from their Vercel account: is it up,
/// when did it last change, what's still only on the Mac, the ideas saved for
/// it, and their year on GitHub. It travels in a box of its own; the state
/// carries only its hash.
public struct PocketProjects: Codable, Hashable, Sendable {
    public struct Idea: Codable, Hashable, Sendable, Identifiable {
        public var id: Int { number }
        /// The issue's number on GitHub.
        public var number: Int
        public var title: String
        public init(number: Int, title: String) { self.number = number; self.title = title }
    }

    public struct Site: Codable, Hashable, Sendable, Identifiable {
        /// Vercel's id for the project.
        public var id: String
        public var name: String
        public var url: String
        public var status: PocketSites.Site.Status
        public var latencyMs: Int?
        /// When it stopped answering.
        public var since: Date?
        public var deployedAt: Date?
        public var deployState: String?
        /// Its own address doesn't answer from the Mac's network, while the
        /// same site does at its vercel.app one.
        public var addressBlocked: Bool?
        /// The last day in half hours, oldest first: milliseconds to answer,
        /// 0 when the Mac wasn't looking, -1 when nothing answered.
        public var pulse: [Int]
        /// "owner/name" on GitHub.
        public var repo: String?
        public var isPublic: Bool?
        public var ideas: [Idea]
        /// The Kickoff folder it lives in on the Mac (`PocketClaude.Project`).
        public var folderID: String?
        /// Its place on the Mac under the scanned folder, for `PocketCommand.pushProject`.
        public var path: String?
        public var unpushed: Int
        public var changedCount: Int
        /// The first changed files, relative to the project.
        public var changed: [String]

        public init(id: String, name: String, url: String, status: PocketSites.Site.Status = .unknown, latencyMs: Int? = nil, since: Date? = nil,
                    deployedAt: Date? = nil, deployState: String? = nil, addressBlocked: Bool? = nil, pulse: [Int] = [], repo: String? = nil,
                    isPublic: Bool? = nil, ideas: [Idea] = [], folderID: String? = nil, path: String? = nil, unpushed: Int = 0,
                    changedCount: Int = 0, changed: [String] = []) {
            self.id = id; self.name = name; self.url = url; self.status = status; self.latencyMs = latencyMs; self.since = since
            self.deployedAt = deployedAt; self.deployState = deployState; self.addressBlocked = addressBlocked; self.pulse = pulse
            self.repo = repo; self.isPublic = isPublic; self.ideas = ideas; self.folderID = folderID; self.path = path
            self.unpushed = unpushed; self.changedCount = changedCount; self.changed = changed
        }

        public var isDown: Bool { status == .down || status == .paused }
    }

    /// Work that is on the Mac and nowhere else.
    public struct Local: Codable, Hashable, Sendable, Identifiable {
        public var id: String { path }
        public var path: String
        public var name: String
        public var commits: Int
        public var hasRemote: Bool
        public init(path: String, name: String, commits: Int, hasRemote: Bool) {
            self.path = path; self.name = name; self.commits = commits; self.hasRemote = hasRemote
        }
    }

    /// A year of contributions on GitHub, a number a day.
    public struct Year: Codable, Hashable, Sendable {
        public var total: Int
        /// The first day, "2025-12-28": a Sunday, as GitHub draws it.
        public var from: String
        public var days: [Int]
        public init(total: Int, from: String, days: [Int]) { self.total = total; self.from = from; self.days = days }
    }

    public enum Trouble: String, Codable, Sendable {
        /// No Vercel token on the Mac.
        case noToken
        /// Vercel didn't answer, or didn't take the token.
        case noAnswer
    }

    public var sites: [Site]
    public var locals: [Local]
    public var year: Year?
    public var trouble: Trouble?
    public var checkedAt: Date?
    public init(sites: [Site] = [], locals: [Local] = [], year: Year? = nil, trouble: Trouble? = nil, checkedAt: Date? = nil) {
        self.sites = sites; self.locals = locals; self.year = year; self.trouble = trouble; self.checkedAt = checkedAt
    }

    /// Half hours in `Site.pulse`.
    public static let pulseSlots = 48
    public static let maxIdea = 200

    /// SHA-256 of its JSON, hex: the state's `projectsHash`.
    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: (try? encoder.encode(self)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
}

public struct PocketProjectsBox: Codable, Hashable, Sendable {
    public var hash: String
    public var projects: PocketProjects
    public init(_ projects: PocketProjects) { self.hash = projects.hash; self.projects = projects }
}

/// How a push ended, and the line that says so.
public struct PocketPushed: Codable, Hashable, Sendable {
    public var path: String
    public var ok: Bool
    public var line: String
    public init(path: String, ok: Bool, line: String) { self.path = path; self.ok = ok; self.line = line }
}

extension PocketPairing {
    public var projectsBoxID: String { derive("box/projects") }
}

/// An idea marked for tonight, kept on the phone until Good night.
public struct PocketNightIdea: Codable, Hashable, Sendable, Identifiable {
    public var id: String { siteID + "#\(number)" }
    public var siteID: String
    public var site: String
    public var folderID: String
    public var number: Int
    public var title: String
    public init(siteID: String, site: String, folderID: String, number: Int, title: String) {
        self.siteID = siteID; self.site = site; self.folderID = folderID; self.number = number; self.title = title
    }

    /// What Claude Code is asked to do with it.
    public var task: String {
        """
        \(title)

        This is issue #\(number) of this repository. The person is asleep, so work it out on your own.
        Work in a separate git worktree on a new branch named idea/\(number), so what is open here stays as it is.
        Build it and check that it works, then commit it on that branch.
        Don't push, don't merge, don't deploy and don't close the issue. End with two sentences: what you made, and anything you need answered.
        """
    }
}

/// What the Projects page says, from what the Mac last told it.
public enum PocketProjectsPresentation {
    public enum Filter: String, CaseIterable, Sendable {
        case all, live, mac
        public var title: String {
            switch self {
            case .all: "All"
            case .live: "Live"
            case .mac: "Only on this Mac"
            }
        }
    }

    /// The bold half and the grey half of a sentence.
    public struct Words: Hashable, Sendable {
        public var bold: String
        public var rest: String
        public init(_ bold: String, _ rest: String) { self.bold = bold; self.rest = rest }
    }

    /// Down first, then the newest change.
    public static func sorted(_ sites: [PocketProjects.Site]) -> [PocketProjects.Site] {
        sites.sorted {
            if $0.isDown != $1.isDown { return $0.isDown }
            return ($0.deployedAt ?? .distantPast, $1.name) > ($1.deployedAt ?? .distantPast, $0.name)
        }
    }

    public static func hero(_ projects: PocketProjects?, filter: Filter, now: Date, calendar: Calendar = .current) -> Words {
        guard let projects else { return Words("Waiting for your Mac.", "Your sites show up here once it answers.") }
        if filter == .mac {
            let count = projects.locals.count
            if count == 0 { return Words("Everything is online.", "Nothing lives only on this Mac.") }
            return count == 1 ? Words("\(projects.locals[0].name) isn't all online.", "Some of its work is only on this Mac.")
                : Words("\(count) projects aren't all online.", "Some of their work is only on this Mac.")
        }
        if projects.sites.isEmpty {
            switch projects.trouble {
            case .noToken: return Words("Your Mac needs a Vercel token.", "Paste one in Zenith's Settings, under Watchtower.")
            case .noAnswer: return Words("Vercel didn't answer.", "Your Mac tries again on its own.")
            case nil: return Words("Nothing online yet.", "What you deploy to Vercel shows up here.")
            }
        }
        let down = projects.sites.filter(\.isDown), up = projects.sites.filter { $0.status == .up || $0.status == .slow }
        if up.isEmpty, down.isEmpty { return Words("\(sites(projects.sites.count)).", "Your Mac hasn't been able to check them yet.") }
        if down.count == 1 {
            return Words("\(down[0].name) is \(down[0].status == .paused ? "paused" : "down").",
                         up.isEmpty ? "Your Mac keeps checking." : up.count == 1 ? "Your other site is up." : "Your other \(up.count) sites are up.")
        }
        if down.count > 1 { return Words("\(down.count) sites are down.", up.count == 1 ? "The other one is up." : up.isEmpty ? "None of them answer." : "The other \(up.count) are up.") }
        if filter == .live, let slowest = up.compactMap(\.latencyMs).max() {
            return Words(up.count == 1 ? "1 site is up." : "\(up.count) sites are up.", "The slowest answers in \(seconds(slowest)).")
        }
        let last = up.compactMap(\.deployedAt).max().map { "The last change was \(day($0, now: now, calendar: calendar))." } ?? ""
        return Words(up.count == 1 ? "Your site is up." : "All \(up.count) sites are up.", last)
    }

    public static func hero(_ site: PocketProjects.Site) -> Words {
        switch site.status {
        case .paused: return Words("\(site.name) is paused.", "Vercel stopped serving it.")
        case .down: return Words("\(site.name) is down.", "Its address doesn't answer.")
        case .unknown: return Words("\(site.name).", "Your Mac hasn't been able to check it yet.")
        case .up, .slow:
            if site.addressBlocked == true { return Words("\(site.name) is up.", "Your Mac's network blocks its address.") }
            return Words("\(site.name) is up.", site.latencyMs.map { "It answers in \(seconds($0))." } ?? "")
        }
    }

    public static func seconds(_ ms: Int) -> String {
        ms < 1000 ? String(format: "%.2f s", Double(max(10, ms)) / 1000) : String(format: "%.1f s", Double(ms) / 1000)
    }

    /// "today", "yesterday", "on 19 November", and the year once it isn't this one.
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) { return "yesterday" }
        return "on " + plainDay(date, now: now, calendar: calendar)
    }

    public static func plainDay(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        let words = "\(parts.day ?? 1) \(months[(parts.month ?? 1) - 1])"
        return parts.year == calendar.component(.year, from: now) ? words : words + " \(parts.year ?? 0)"
    }

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The last deploy, as its row says it.
    public static func deployed(_ site: PocketProjects.Site, now: Date, calendar: Calendar = .current) -> String {
        let when = site.deployedAt.map { day($0, now: now, calendar: calendar) }.map { $0.hasPrefix("on ") ? String($0.dropFirst(3)) : $0.capitalized }
        switch site.deployState {
        case "error": return (when.map { $0 + ", it failed" }) ?? "It failed"
        case "building", "queued": return "Building now"
        default: return when ?? "Unknown"
        }
    }

    /// The work left on the Mac; `push` when a push is what it needs.
    public static func onMac(_ site: PocketProjects.Site) -> (line: String, push: Bool)? {
        if site.unpushed > 0 { return ("\(count(site.unpushed, "commit")) not pushed", true) }
        if site.changedCount > 0 { return ("\(count(site.changedCount, "file")) changed, not committed", false) }
        return nil
    }

    public static func note(_ local: PocketProjects.Local) -> String {
        (local.commits == 1 ? "commit" : "commits") + (local.hasRemote ? " not pushed" : ", nowhere else")
    }

    /// How tall each half hour stands, 0 to 1; nil where the Mac wasn't
    /// looking. Slow ones stand taller, and one very slow answer doesn't
    /// flatten the rest.
    public static func bars(_ pulse: [Int]) -> [Double?] {
        let seen = pulse.filter { $0 > 0 }.sorted()
        guard let middle = seen.isEmpty ? nil : seen[seen.count / 2] else { return pulse.map { $0 < 0 ? 0.22 : nil } }
        let top = Double(max(middle * 3, 1))
        return pulse.map { ms in
            if ms == 0 { return nil }
            if ms < 0 { return 0.22 }
            return 0.24 + 0.76 * min(1, Double(ms) / top)
        }
    }

    public static func pulseLine(_ site: PocketProjects.Site) -> String {
        guard let last = site.pulse.last else { return "Now" }
        if last < 0 { return site.pulse.contains(where: { $0 > 0 }) ? "No answer now" : "No answer all day" }
        return "Now"
    }

    /// The contributions grid's five shades.
    public static func level(_ count: Int) -> Int { count > 60 ? 4 : count > 25 ? 3 : count > 8 ? 2 : count > 0 ? 1 : 0 }

    /// "Thursday, 19 November" for the `index`-th day of the year.
    public static func dayName(_ year: PocketProjects.Year, _ index: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = year.from.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let date = calendar.date(byAdding: .day, value: index, to: start) else { return "" }
        let bits = calendar.dateComponents([.weekday, .day, .month], from: date)
        return "\(weekdays[(bits.weekday ?? 1) - 1]), \(bits.day ?? 1) \(months[(bits.month ?? 1) - 1])"
    }

    public static func grouped(_ number: Int) -> String {
        var out = "", digits = String(abs(number))
        while digits.count > 3 { out = "," + digits.suffix(3) + out; digits.removeLast(3) }
        return (number < 0 ? "-" : "") + digits + out
    }

    public static func caption(_ projects: PocketProjects?) -> String {
        guard let projects, !projects.sites.isEmpty else { return projects?.trouble == .noToken ? "needs a Vercel token" : "your sites and code" }
        let down = projects.sites.filter(\.isDown).count
        return down > 0 ? "\(down) down" : "\(sites(projects.sites.count)) up"
    }

    /// An idea as an issue's title: one line, not too long; nil when empty.
    public static func idea(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count <= PocketProjects.maxIdea ? line : String(line.prefix(PocketProjects.maxIdea - 1)) + "…"
    }

    static func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }
    private static func sites(_ number: Int) -> String { count(number, "site") }
}
