// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketProjectsTests {
    typealias P = PocketProjectsPresentation
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }()
    private func at(_ month: Int, _ day: Int, year: Int = 2026) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 10))! }
    private var now: Date { at(12, 30) }
    private func site(_ name: String, _ status: PocketSites.Site.Status = .up, _ day: Date? = nil, ms: Int? = 400) -> PocketProjects.Site {
        .init(id: name, name: name, url: "https://\(name).example", status: status, latencyMs: ms, deployedAt: day)
    }
    private func hero(_ sites: [PocketProjects.Site], _ filter: P.Filter = .all) -> P.Words {
        P.hero(PocketProjects(sites: sites), filter: filter, now: now, calendar: calendar)
    }

    @Test func theSentence() {
        let sites = [site("a", .up, at(11, 19)), site("b", .slow, at(8, 1), ms: 3480)]
        #expect(hero(sites) == .init("All 2 sites are up.", "The last change was on 19 November."))
        #expect(hero(sites, .live) == .init("2 sites are up.", "The slowest answers in 3.5 s."))
        #expect(hero(sites + [site("c", .down)]) == .init("c is down.", "Your other 2 sites are up."))
        #expect(hero([site("c", .paused)]) == .init("c is paused.", "Your Mac keeps checking."))
        #expect(hero(sites + [site("c", .down), site("d", .down)]).bold == "2 sites are down.")
        #expect(hero([site("a", .unknown)]).rest.contains("hasn't been able"))
        #expect(P.hero(PocketProjects(trouble: .noToken), filter: .all, now: now).bold.contains("token"))
        #expect(P.hero(nil, filter: .all, now: now).bold == "Waiting for your Mac.")
        #expect(P.hero(PocketProjects(), filter: .mac, now: now).bold == "Everything is online.")
    }

    @Test func aBlockedAddressIsNotDown() {
        var blocked = site("a"); blocked.addressBlocked = true
        #expect(!blocked.isDown && P.hero(blocked) == .init("a is up.", "Your Mac's network blocks its address."))
    }

    @Test func downComesFirstThenTheNewest() {
        #expect(P.sorted([site("old", .up, at(1, 1)), site("new", .up, at(12, 1)), site("x", .down, at(2, 1))]).map(\.id) == ["x", "new", "old"])
    }

    @Test func days() {
        #expect(P.day(now, now: now, calendar: calendar) == "today" && P.day(at(12, 29), now: now, calendar: calendar) == "yesterday")
        #expect(P.day(at(6, 15, year: 2025), now: now, calendar: calendar) == "on 15 June 2025")
        var failed = site("a", .up, at(12, 30)); failed.deployState = "error"
        #expect(P.deployed(failed, now: now, calendar: calendar) == "Today, it failed")
        #expect(P.deployed(site("a", .up, at(11, 15)), now: now, calendar: calendar) == "15 November")
        #expect(P.dayName(.init(total: 0, from: "2025-12-28", days: []), 367) == "Wednesday, 30 December")
    }

    @Test func thePulse() {
        let bars = P.bars([0, 200, -1, 200, 5000])
        #expect(bars[0] == nil && bars[2] == 0.22 && bars[4] == 1 && bars[1]! < 0.6)
        #expect(P.bars([0, -1]) == [nil, 0.22])
        var all = site("a"); all.pulse = [0, -1]
        #expect(P.pulseLine(all) == "No answer all day")
    }

    @Test func workOnTheMac() {
        var one = site("a"); #expect(P.onMac(one) == nil)
        one.changedCount = 5; #expect(P.onMac(one)?.line == "5 files changed, not committed" && P.onMac(one)?.push == false)
        one.unpushed = 1; #expect(P.onMac(one)?.line == "1 commit not pushed" && P.onMac(one)?.push == true)
    }

    @Test func wordsAndNumbers() {
        #expect(P.grouped(4007) == "4,007" && P.grouped(12) == "12" && P.grouped(1_234_567) == "1,234,567")
        #expect(P.seconds(964) == "0.96 s" && P.seconds(3480) == "3.5 s")
        #expect(P.idea("  Dark\n mode ") == "Dark mode" && P.idea(" \n") == nil && P.idea(String(repeating: "a", count: 300))?.count == 200)
        #expect([0, 1, 9, 26, 61].map(P.level) == [0, 1, 2, 3, 4])
    }

    @Test func aNightIdeaNeverGoesLive() {
        let task = PocketNightIdea(siteID: "a", site: "A", folderID: "f", number: 7, title: "Dark mode").task
        #expect(task.hasPrefix("Dark mode") && task.contains("idea/7") && task.contains("Don't push") && PocketPresentation.kickoffFits(task))
    }

    @Test func itFitsItsBox() throws {
        let sites = (0..<40).map { index in
            PocketProjects.Site(id: "prj_\(index)abcdefghijklmnopqrstuvwxyz", name: "A project with a name", url: "https://a-long-address-\(index).vercel.app", status: .up,
                                latencyMs: 1200, pulse: Array(repeating: 1234, count: 48), repo: "someone/some-repository",
                                ideas: (0..<20).map { .init(number: $0, title: String(repeating: "x", count: 200)) }, changed: Array(repeating: String(repeating: "p", count: 120), count: 12))
        }
        let projects = PocketProjects(sites: sites, year: .init(total: 1, from: "2025-12-28", days: Array(repeating: 100, count: 371)))
        let data = try JSONEncoder().encode(PocketProjectsBox(projects))
        #expect(data.count < 262_000)
        #expect(try JSONDecoder().decode(PocketProjectsBox.self, from: data).hash == projects.hash)
    }

    @Test func aStateWithoutProjectsStillReads() throws {
        var state = PocketMacState(macName: "Mac"); state.projectsHash = "abc"
        #expect(try JSONDecoder().decode(PocketMacState.self, from: JSONEncoder().encode(state)).projectsHash == "abc")
        let commands: [PocketCommand] = [.projectsLook, .projectIdea(siteID: "a", text: "b"), .pushProject(path: "c")]
        #expect(try JSONDecoder().decode([PocketCommand].self, from: JSONEncoder().encode(commands)) == commands)
    }
}
