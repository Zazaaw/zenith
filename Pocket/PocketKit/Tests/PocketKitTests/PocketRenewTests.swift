// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketRenewTests {
    private let jakarta: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }()
    /// December 2026, Jakarta (the 29th is a Tuesday); days past 31 run into January.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        jakarta.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func celengan(_ end: Date?) -> PocketRenew.App { .init(id: "id.satuvisual.celengan", name: "Celengan", expiresAt: end) }
    private func pocket(_ end: Date?) -> PocketRenew.App { .init(id: PocketRenew.pocket, name: "Pocket", expiresAt: end) }
    private var now: Date { at(29, 21, 40) }
    private var both: PocketRenew { PocketRenew(apps: [celengan(at(35, 1, 55)), pocket(at(36, 9, 29))]) }

    @Test func says() {
        func says(_ renew: PocketRenew?, _ now: Date) -> String { PocketRenewPresentation.sentence(renew, now: now, calendar: jakarta).text }
        #expect(says(both, now) == "Celengan has 5 days left. Zenith renews it by itself from Saturday.")
        #expect(says(both, at(33, 9)) == "Celengan has 1 day left. Zenith renews it by itself as soon as this iPhone is near.")
        #expect(says(both, at(34, 20)).hasPrefix("Celengan has 5 hours left."))
        #expect(says(both, at(35, 2)) == "Celengan has expired. Renew it to open it again.")
        let end = now.addingTimeInterval(7 * 86_400 - 60)
        #expect(says(PocketRenew(apps: [celengan(end), pocket(end)]), now) == "Both apps are good for 7 days. Zenith takes over from Sunday.")
        var manual = both; manual.auto = false
        #expect(says(manual, now) == "Celengan has 5 days left. Renew it before Monday.")
        #expect(says(nil, now).hasPrefix("Waiting for your Mac.") && says(PocketRenew(apps: []), now).hasPrefix("Nothing to renew."))
    }

    @Test func whatIsDue() {
        let due = PocketRenewPresentation.due(PocketRenew(apps: [pocket(at(36, 9)), celengan(at(35, 1))]), now: now)
        #expect(due.map(\.name) == ["Celengan", "Pocket"] && PocketRenewPresentation.button(due, of: 2) == "Renew both")
        let one = PocketRenewPresentation.due(PocketRenew(apps: [celengan(now.addingTimeInterval(7 * 86_400 - 3600)), pocket(at(36, 9))]), now: now)
        #expect(PocketRenewPresentation.button(one, of: 2) == "Renew Pocket")
        #expect(PocketRenewPresentation.caption(both, now: now) == "5 days left")
    }

    @Test func week() throws {
        let days = PocketRenewPresentation.week(now: now, calendar: jakarta)
        #expect(days.count == 8 && days[0] == .init(name: "Tue", number: "29") && days[7] == .init(name: "Tue", number: "5"))
        let bar = try #require(PocketRenewPresentation.bar(both.apps[0], now: now, calendar: jakarta))
        #expect(abs(bar.from - 0.113) < 0.002 && abs(bar.turns - 0.51) < 0.002 && abs(bar.ends - 0.76) < 0.002)
        #expect(PocketRenewPresentation.bar(celengan(at(29, 8)), now: now, calendar: jakarta) == nil)
        #expect(PocketRenewPresentation.until(both.apps[0], now: now, calendar: jakarta, locale: Locale(identifier: "id_ID")) == "until Mon 1.55")
    }

    @Test func steps() {
        let ids = both.apps.map(\.id), names = Dictionary(uniqueKeysWithValues: both.apps.map { ($0.id, $0.name) })
        func marks(_ current: String?, _ phase: PocketRenew.Phase?, _ stopped: Bool = false) -> [PocketRenewPresentation.Mark] {
            PocketRenewPresentation.steps(ids, names: names, current: current, phase: phase, stopped: stopped).map(\.mark)
        }
        #expect(marks(nil, nil) == [.now, .next, .next, .next])
        #expect(marks(ids[0], .signing) == [.done, .now, .next, .next])
        #expect(marks(ids[1], .signing) == [.done, .done, .now, .next])
        #expect(marks(ids[1], .installing, true) == [.done, .done, .done, .stopped])
        #expect(PocketRenewPresentation.steps(ids, names: names, current: nil, phase: nil, stopped: false).map(\.text)
            == ["Reaching your Mac", "Signing and installing Celengan", "Signing Pocket", "Installing Pocket, it closes now"])
    }

    @Test func forgetsWhatIsOld() {
        var renew = both
        renew.failure = .init(apps: [PocketRenew.pocket], app: PocketRenew.pocket, reason: .locked, at: now)
        #expect(PocketRenewPresentation.failure(renew, now: now.addingTimeInterval(60)) != nil && PocketRenewPresentation.failure(renew, now: now.addingTimeInterval(700)) == nil)
        renew.job = .init(apps: [PocketRenew.pocket], current: PocketRenew.pocket, phase: .signing, startedAt: now)
        #expect(PocketRenewPresentation.failure(renew, now: now.addingTimeInterval(60)) == nil && PocketRenewPresentation.job(renew, now: now.addingTimeInterval(3600)) == nil)
    }

    @Test func travels() throws {
        var state = PocketMacState(macName: "Mac")
        state.renew = both
        let back = try JSONDecoder().decode(PocketMacState.self, from: JSONEncoder().encode(state))
        #expect(back.renew == both)
        let command = PocketCommand.renew(apps: [PocketRenew.pocket])
        #expect(try JSONDecoder().decode(PocketCommand.self, from: JSONEncoder().encode(command)) == command)
    }
}

@Suite struct PocketEmoneyTests {
    private let jakarta: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }()

    @Test func readsWhatCelenganLeaves() throws {
        let json = #"{"balance":42000,"checked":"2026-12-26T12:00:00Z","hidden":false,"number":"1234567890123456","tops":[{"amount":15000,"cash":false,"date":"2026-12-29T00:10:00Z","from":"Mandiri"},{"amount":50000,"cash":true,"date":"2026-12-21T02:00:00Z","from":"Tunai"}]}"#
        let card = try #require(PocketEmoney.read(Data(json.utf8)))
        let now = ISO8601DateFormatter().date(from: "2026-12-29T14:00:00Z")!
        #expect(PocketEmoneyPresentation.sentence(card, now: now, calendar: jakarta).text == "Rp42.000 left on the card. Topped up this morning.")
        #expect(card.tops.map(PocketEmoneyPresentation.source) == ["From Mandiri", "From cash"])
        #expect(PocketEmoneyPresentation.when(card.tops[1].date, now: now, calendar: jakarta) == "21 Dec")
        #expect(PocketEmoneyPresentation.groups(card.number) == ["1234", "5678", "9012", "3456"] && PocketEmoneyPresentation.tail(card.number) == "3456")
        var hidden = card; hidden.hidden = true
        #expect(PocketEmoneyPresentation.caption(hidden) == "Rp•••• left" && PocketEmoneyPresentation.caption(nil) == "set up in Celengan")
        #expect(PocketEmoney.read(Data("{}".utf8)) == nil)
    }

    @Test func rupiah() {
        #expect([0, 500, 1_000, 42_000, 1_250_000].map { PocketEmoneyPresentation.rupiah($0) } == ["Rp0", "Rp500", "Rp1.000", "Rp42.000", "Rp1.250.000"])
    }
}
