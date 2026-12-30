// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketAlertsTests {
    private let calendar = PocketRecapPresentation.calendar(TimeZone(identifier: "Asia/Jakarta")!)
    /// Tuesday 29 December 2026, 15.00.
    private var now: Date { at(29, 15) }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func state() -> PocketMacState {
        var mac = PocketMacState(macName: "MacBook Pro")
        mac.recap = PocketRecap(goalSeconds: 6 * 3600, days: [
            .init(key: "2026-12-22", seconds: 100), .init(key: "2026-12-24", seconds: 6 * 3600 + 300, tasks: 4),
            .init(key: "2026-12-28", seconds: 3600, tasks: 2), .init(key: "2026-12-29", seconds: 5 * 3600 + 12 * 60, tasks: 3),
        ], projects: [.init(name: "swift", tasks: 3, files: 4)], languages: ["2026-12-28": .init(name: "Swift", percent: 71)])
        mac.safety = PocketSafety(repos: [.init(name: "swift", path: "p/swift", unpushed: 2, uncommitted: 0, hasRemote: true)])
        return mac
    }

    @Test func theNightInWords() {
        let words = PocketRecapPresentation.night(state(), now: now, calendar: calendar)
        #expect(words?.title == "5h 12m of coding today")
        #expect(words?.body == "48m short of your goal. Claude finished 3 tasks, and 2 commits still need a push.")
        // Yesterday's numbers don't stand in for today's.
        #expect(PocketRecapPresentation.night(state(), now: at(30, 15), calendar: calendar) == nil)
        #expect(PocketRecapPresentation.goalLine(7 * 3600, goal: 6 * 3600) == "1h past your goal.")
    }

    @Test func theWeek() throws {
        let week = try #require(PocketRecapPresentation.week(state().recap, now: now, calendar: calendar))
        #expect(!week.isLast && week.bars.count == 7 && week.tasks == 5)
        let words = PocketRecapPresentation.weekly(week)
        #expect(words.title == "6h 12m of coding this week")
        #expect(words.body == "Tuesday was your longest day at 5h 12m. Mostly Swift.")
        // On a Monday it's the week that just ended; its uncounted days keep the tasks out.
        let last = try #require(PocketRecapPresentation.week(state().recap, now: at(28, 8), calendar: calendar))
        #expect(last.isLast && last.tasks == nil && last.longest?.seconds == 6 * 3600 + 300)
    }

    @Test func whatIsPlanned() {
        var mac = state()
        mac.prayers = [.init(name: "Asar", at: at(29, 15, 5)), .init(name: "Maghrib", at: at(29, 18, 21))]
        mac.prayersAhead = [.init(name: "Subuh", at: at(30, 4, 13))]
        var settings = PocketAlertSettings()
        settings.on.remove(.meter)
        let expires = at(31, 9)
        func plan() -> [PocketAlert] {
            PocketAlerts.planned(mac, heardAt: now, settings: settings, appExpiresAt: expires, now: now, calendar: calendar)
        }
        #expect(plan().map(\.route) == [.today, .week, .prayers, .prayers, .settings])
        #expect(plan()[0].at == at(29, 21, 30))
        #expect(plan()[1].at == calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 20)))
        #expect(plan()[2].title == "Maghrib is in 10 minutes" && plan()[2].body == "At 18.21 today." && plan()[2].at == at(29, 18, 11))
        #expect(plan()[4].at == at(30, 19))
        settings.hidesDetails = true
        settings.prayer = 0
        #expect(plan()[0].title == "Your day is ready" && plan()[0].picture == nil)
        #expect(plan()[2].title == "It's time for Asar")
        settings.on = []
        #expect(plan().isEmpty)
        // Without numbers from today there is no night recap.
        settings = PocketAlertSettings()
        #expect(PocketAlerts.planned(mac, heardAt: at(28, 20), settings: settings, appExpiresAt: nil, now: now, calendar: calendar)
            .allSatisfy { $0.kind != .night })
    }

    @Test func theMeterTwiceADay() {
        var settings = PocketAlertSettings()
        settings.on = [.meter]
        // It needs nothing from the Mac.
        func plan(_ now: Date) -> [PocketAlert] {
            PocketAlerts.planned(nil, heardAt: nil, settings: settings, appExpiresAt: nil, now: now, calendar: calendar)
        }
        let first = plan(now)
        #expect(first.count == 2 * PocketAlerts.meterDays - 1 && Set(first.map(\.id)).count == first.count)
        #expect(first[0].at == at(29, 18, 30) && first[1].at == at(30, 7, 45) && first[2].at == at(30, 18, 30))
        #expect(first[0].route == .power)
        // The same reading keeps its id, so planning again replaces it.
        #expect(plan(at(30, 6))[0].id == first[1].id)
        settings.meterMorning = 7 * 60
        #expect(plan(now)[1].at == at(30, 7) && settings.summary(.meter) == "every day at 07.00 and 18.30")
        settings.on = []
        #expect(plan(now).isEmpty)
    }

    @Test func aKindAddedLaterStartsOn() throws {
        // Kept by a Pocket that had five kinds, with the prayers turned off.
        let old = Data(#"{"on":["night","week","look","claude"],"night":1230}"#.utf8)
        var settings = try JSONDecoder().decode(PocketAlertSettings.self, from: old)
        #expect(settings.on == [.night, .week, .look, .claude, .meter] && settings.night == 1230 && settings.meterMorning == 465)
        // Turned off now, it stays off.
        settings.on.remove(.meter)
        let again = try JSONDecoder().decode(PocketAlertSettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings && !again.on.contains(.meter))
    }

    @Test func claudeTellsOnceAndOnlyWhenAway() {
        var mac = state()
        mac.questions = [.init(id: "q", project: "swift", tool: "Bash", detail: "./build.sh --test", askedAt: now, answerable: true)]
        let settings = PocketAlertSettings()
        #expect(PocketAlerts.news(mac, told: [], settings: settings, now: now, calendar: calendar).post.isEmpty)
        mac.idle = true
        let first = PocketAlerts.news(mac, told: [], settings: settings, now: now, calendar: calendar)
        #expect(first.post.first?.body == "It wants to run ./build.sh --test in swift." && first.post.first?.questionID == "q")
        #expect(PocketAlerts.news(mac, told: first.told, settings: settings, now: now, calendar: calendar).post.isEmpty)
        mac.questions = []
        let answered = PocketAlerts.news(mac, told: first.told, settings: settings, now: now, calendar: calendar)
        #expect(answered.withdraw == ["ask q"] && answered.told.isEmpty)
    }

    @Test func aFinishedTurn() {
        var mac = state()
        mac.locked = true
        func turn(_ minutes: Double, ended: TimeInterval = -30) -> [PocketAlert] {
            let end = now.addingTimeInterval(ended)
            mac.claude = PocketClaude(sessions: [.init(id: "s", project: "swift", state: .waiting, turnStartedAt: end.addingTimeInterval(-minutes * 60),
                                                       waitingSince: end, filesChanged: 4)])
            return PocketAlerts.news(mac, told: [], settings: PocketAlertSettings(), now: now, calendar: calendar).post
        }
        #expect(turn(12).first?.title == "Claude finished in swift" && turn(12).first?.body == "12 minutes, 4 files changed.")
        #expect(turn(0.5).isEmpty)
        #expect(turn(12, ended: -3600).isEmpty)
    }

    @Test func sitesTellDownThenBack() {
        var mac = PocketMacState(macName: "Mac")
        func site(_ status: PocketSites.Site.Status) {
            mac.sites = PocketSites(sites: [.init(url: "https://z", name: "zenith-site", status: status, httpStatus: 503, checkedAt: at(29, 15), since: at(29, 14, 2))])
        }
        let settings = PocketAlertSettings()
        func news(_ told: Set<String>) -> PocketAlerts.News { PocketAlerts.news(mac, told: told, settings: settings, now: now, calendar: calendar) }
        site(.down)
        let down = news([])
        #expect(down.post.first?.body == "It hasn't answered since 14.02. The last reply was error 503.")
        #expect(news(down.told).post.isEmpty)
        site(.up)
        let up = news(down.told)
        #expect(up.post.first?.title == "zenith-site is back" && up.withdraw == ["down https://z"] && up.told.isEmpty)
        #expect(news([]).post.isEmpty)
    }

    @Test func aLowBatteryTellsOncePerCharge() {
        var mac = PocketMacState(macName: "Mac")
        func at(_ percent: Int, charging: Bool = false) -> PocketMacState {
            mac.accessories = [.init(id: "a", name: "AirPods", kind: "airpods", percent: percent, charging: charging)]
            return mac
        }
        let settings = PocketAlertSettings()
        let low = PocketAlerts.news(at(12), told: [], settings: settings, now: now, calendar: calendar)
        #expect(low.post.first?.title == "AirPods is at 12%")
        // Hovering at the line doesn't tell again; charging starts over.
        let hover = PocketAlerts.news(at(23), told: low.told, settings: settings, now: now, calendar: calendar)
        #expect(PocketAlerts.news(at(19), told: hover.told, settings: settings, now: now, calendar: calendar).post.isEmpty)
        #expect(PocketAlerts.news(at(40, charging: true), told: low.told, settings: settings, now: now, calendar: calendar).told.isEmpty)
    }

    @Test func settingsKeepDefaultsForWhatIsMissing() throws {
        let read = try JSONDecoder().decode(PocketAlertSettings.self, from: Data(#"{"night":1200}"#.utf8))
        #expect(read.night == 1200 && read.on.count == 6 && read.week == .sunday)
        #expect(read.summary(.night) == "every day at 20.00" && read.summary(.look) == "sites, batteries, backup")
        #expect(try JSONDecoder().decode(PocketAlertSettings.self, from: JSONEncoder().encode(read)) == read)
    }

    // MARK: The terminal

    private func text(_ lines: [PocketTerminal.Line]) -> [String] {
        lines.map { $0.map { part in
            switch part {
            case .text(let text, _): return text
            case .clock: return "<clock>"
            case .since: return "<since>"
            }
        }.joined() }
    }

    @Test func theTerminalFitsAndReads() {
        let phone = PocketTerminal.Phone(percent: 29, freeBytes: 29_600_000_000, openedAt: at(25, 9, 36))
        #expect(text(PocketTerminal.phone(phone, now: now, calendar: calendar)) == [
            "Last login: Fri 25 Dec at 09.36", "p441z ~ % date", "Tue 29 Dec 2026, <clock>", "p441z ~ % batt",
            "iPhone 29%, on battery", "p441z ~ % df -h", "29.6 GB free"])
        var mac = state()
        mac.battery = .init(percent: 78, charging: true)
        mac.prayers = [.init(name: "Asar", at: at(29, 14)), .init(name: "Maghrib", at: at(29, 18, 21))]
        mac.claude = PocketClaude(sessions: [.init(id: "s", project: "swift", state: .working, turnStartedAt: now,
                                                   steps: [.init(id: "1", tool: "Bash", target: "python3", phase: .running, startedAt: now)])])
        let snapshot = PocketWidgetSnapshot().with(mac, sentAt: now, heardAt: now)
        let lines = text(PocketTerminal.mac(snapshot, paired: true, now: now, calendar: calendar))
        #expect(lines == ["p441z ~ % ssh mac batt", "MacBook Pro 78%, charging", "p441z ~ % git status", "swift: 2 commits to push",
                          "p441z ~ % next", "Maghrib at 18.21", "heard from the Mac at 15.00"])
        let claude = text(PocketTerminal.claude(snapshot, paired: true, now: now, calendar: calendar))
        #expect(claude[1] == "working in swift, <since>" && claude.last == "today  3 tasks finished" && claude.count == 4)
        #expect(PocketTerminal.canFollow(snapshot, now: now))
        #expect(!PocketTerminal.canFollow(snapshot, now: now.addingTimeInterval(86_400)))
        #expect(PocketTerminal.mac(nil, paired: false, now: now).count == 2)
    }
}
