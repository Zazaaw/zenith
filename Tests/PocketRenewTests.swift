// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: renewing apps installed with a free Apple ID, on fixed
/// inputs: an install script's note read (and refused when it could reach
/// outside its project), when an app falls due, when to look again after an
/// attempt, what an attempt ended in, the command it runs, and the words
/// Settings and the island show. Nothing here runs a script or sets a timer.
enum PocketRenewTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-renew-note") { note(suite) }
        suite.run("pocket-renew-schedule") { schedule(suite) }
        suite.run("pocket-renew-outcome") { outcome(suite) }
        suite.run("pocket-renew-words") { words(suite) }
        suite.run("pocket-renew-asked") { asked(suite) }
    }

    private static let jakarta: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }()

    /// A moment in Jakarta in December 2026 (the 30th is a Wednesday).
    private static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        jakarta.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private static let text = ZenithStrings.pocketExpiry(.enUS)
    private static let locale = Locale(identifier: "en_GB")

    private static func record(expires: Date? = at(30, 10), installed: Date? = at(23, 10)) -> SideloadRecord {
        SideloadRecord(bundle: "id.satuvisual.zenith.pocket", name: "Pocket", project: "/Users/faiz/Developer/personal/Swift/Pocket",
                       script: "install.sh", device: "00008110-000E553E36B9401E", deviceName: "paiz",
                       expiresAt: expires, installedAt: installed)
    }

    // MARK: Asked from the phone

    private static func asked(_ suite: TestSuite) {
        var celengan = record()
        celengan.bundle = "id.satuvisual.celengan"
        celengan.name = "Celengan"
        let records = [record(), celengan]
        suite.expect(SideloadRenewRules.turn([PocketRenew.pocket, celengan.bundle, "com.evil"], records: records) == [celengan.bundle, PocketRenew.pocket],
                     "Pocket goes last, and an app without a note isn't renewed")
        suite.expect(SideloadRenewRules.turn(["com.evil"], records: records).isEmpty, "nothing known, nothing runs")
        suite.expect(SideloadRenewRules.phase(log: "") == .reaching && SideloadRenewRules.phase(log: "▸ Team\n▸ iPhone paiz") == .reaching,
                     "before the build it is reaching the iPhone")
        suite.expect(SideloadRenewRules.phase(log: "▸ Building (signed)") == .signing, "building is signing")
        suite.expect(SideloadRenewRules.phase(log: "▸ Building (signed)\n✓ Built\n▸ Installing on paiz") == .installing, "then installing")
        suite.expect(SideloadRenewRules.reason(.away, phase: .reaching) == .away && SideloadRenewRules.reason(.away, phase: .installing) == .locked,
                     "away while installing means it locked halfway")
        suite.expect(SideloadRenewRules.reason(.failed(4), phase: .signing) == .signedOut, "no Apple ID in Xcode is said as such")
        suite.expect(SideloadText.status(record(), renewing: false, last: .failed(4), auto: true, now: at(29, 9), locale: locale, text: text) == text.signedOut,
                     "Settings says it too")
        suite.expect(SideloadRenewRules.reason(.failed(1), phase: .signing) == .failed && SideloadRenewRules.reason(.renewed(nil), phase: .installing) == nil,
                     "a failed build says so, a renewal has no reason")
    }

    // MARK: Note

    private static func note(_ suite: TestSuite) {
        let json = """
            {"bundle": "id.satuvisual.zenith.pocket", "name": "Pocket",
             "project": "/Users/faiz/Developer/personal/Swift/Pocket", "script": "install.sh",
             "device": "00008110-000E553E36B9401E", "deviceName": "paiz",
             "expiresAt": "2026-12-30T03:00:00Z", "installedAt": "2026-12-23T03:00:00Z"}
            """
        let read = SideloadRenewRules.decode(Data(json.utf8))
        suite.expect(read == record(), "the script's note reads back as written")

        let noDate = json.replacingOccurrences(of: "\"2026-12-30T03:00:00Z\"", with: "null")
        suite.expect(SideloadRenewRules.decode(Data(noDate.utf8))?.expiresAt == nil
                        && SideloadRenewRules.decode(Data(noDate.utf8)) != nil,
                     "a profile the script couldn't read leaves the date out, not the note")
        let fractional = json.replacingOccurrences(of: "2026-12-30T03:00:00Z", with: "2026-12-30T03:00:00.000Z")
        suite.expect(SideloadRenewRules.decode(Data(fractional.utf8))?.expiresAt == at(30, 10),
                     "fractional seconds read too")

        for (bad, why) in [("\"script\": \"install.sh\"", "\"script\": \"../evil.sh\""),
                           ("\"script\": \"install.sh\"", "\"script\": \"/bin/sh\""),
                           ("\"project\": \"/Users/faiz/Developer/personal/Swift/Pocket\"", "\"project\": \"Pocket\""),
                           ("\"project\": \"/Users/faiz/Developer/personal/Swift/Pocket\"", "\"project\": \"/Users/faiz/../root\""),
                           ("\"name\": \"Pocket\"", "\"name\": \"\"")] {
            suite.expect(SideloadRenewRules.decode(Data(json.replacingOccurrences(of: bad, with: why).utf8)) == nil,
                         "a note that could reach outside its project is refused: \(why)")
        }
        suite.expect(SideloadRenewRules.decode(Data("not json".utf8)) == nil, "junk is no note")

        let home = URL(fileURLWithPath: "/Users/faiz")
        suite.expect(SideloadRenewRules.folder(home: home).path == "/Users/faiz/Library/Application Support/Zenith/Sideloads",
                     "the notes live where the scripts write them, for every Zenith build")
        suite.expect(SideloadRenewRules.log(for: record(), home: home).path
                        == "/Users/faiz/Library/Logs/Zenith/renew-id.satuvisual.zenith.pocket.log",
                     "each app has its own log")
        let command = SideloadRenewRules.command(record())
        suite.expect(command.executable.path == "/bin/zsh"
                        && command.arguments == ["/Users/faiz/Developer/personal/Swift/Pocket/install.sh", "--renew"]
                        && command.directory.path == "/Users/faiz/Developer/personal/Swift/Pocket",
                     "the script runs with --renew in its own folder")
    }

    // MARK: Schedule

    private static func schedule(_ suite: TestSuite) {
        let pocket = record()
        suite.expect(!SideloadRenewRules.due(pocket, now: at(28, 9)), "not due before the last two days")
        suite.expect(SideloadRenewRules.due(pocket, now: at(28, 10)) && SideloadRenewRules.due(pocket, now: at(31, 9)),
                     "due from two days ahead, and after the date too")
        suite.expect(!SideloadRenewRules.due(record(expires: nil), now: at(31, 9)), "no date, nothing to go by")

        suite.expect(SideloadRenewRules.nextCheck(pocket, last: nil, now: at(24, 8)) == at(28, 10),
                     "ahead of the window, the next look is its start")
        suite.expect(SideloadRenewRules.nextCheck(pocket, last: nil, now: at(29, 8)) == at(29, 8),
                     "in the window with nothing tried, now")
        suite.expect(SideloadRenewRules.nextCheck(pocket, last: (at(29, 8), .away), now: at(29, 8, 10)) == at(29, 8, 30),
                     "the iPhone away: again in half an hour")
        suite.expect(SideloadRenewRules.nextCheck(pocket, last: (at(29, 8), .failed(1)), now: at(29, 8, 10)) == at(29, 10),
                     "a failed build: again in two hours")
        suite.expect(SideloadRenewRules.nextCheck(pocket, last: (at(29, 8), .away), now: at(29, 9)) == at(29, 9),
                     "an overdue retry is now, not in the past")
        suite.expect(SideloadRenewRules.nextCheck(pocket, last: (at(29, 8), .renewed(at(5, 8))), now: at(29, 9)) == nil,
                     "renewed: the new note decides")
        suite.expect(SideloadRenewRules.nextCheck(record(expires: nil), last: nil, now: at(29, 9)) == nil,
                     "no date, no timer")
    }

    // MARK: Outcome

    private static func outcome(_ suite: TestSuite) {
        let before = record()
        suite.expect(SideloadRenewRules.outcome(status: 3, before: before, after: before) == .away,
                     "exit 3: the iPhone couldn't be reached")
        suite.expect(SideloadRenewRules.outcome(status: 1, before: before, after: before) == .failed(1), "any other failure")
        let renewed = record(expires: at(30, 10).addingTimeInterval(6 * 86_400))
        suite.expect(SideloadRenewRules.outcome(status: 0, before: before, after: renewed) == .renewed(renewed.expiresAt),
                     "exit 0 with a later date: renewed until then")
        suite.expect(SideloadRenewRules.outcome(status: 0, before: before, after: before) == .failed(0),
                     "exit 0 but the same date: it didn't take")
        suite.expect(SideloadRenewRules.outcome(status: 0, before: record(expires: nil), after: record(expires: nil)) == .renewed(nil),
                     "no dates either side: taken at its word")
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        let pocket = record()
        func status(_ last: SideloadOutcome? = nil, renewing: Bool = false, auto: Bool = true, now: Date = at(24, 9)) -> String {
            SideloadText.status(pocket, renewing: renewing, last: last, auto: auto, now: now, locale: locale,
                                calendar: jakarta, text: text)
        }
        suite.expect(status() == "Renews itself from Mon 28 Dec, when paiz is around", "ahead: when it starts")
        suite.expect(status(now: at(29, 9)) == "Waiting for paiz: connect it to this Mac or put it on the same Wi-Fi",
                     "in the window: waiting for the phone")
        suite.expect(status(renewing: true) == "Renewing Pocket on paiz…", "while the script runs")
        suite.expect(status(.away) == "Waiting for paiz: connect it to this Mac or put it on the same Wi-Fi", "after a miss")
        suite.expect(status(.failed(1)) == "The last attempt to renew Pocket failed. Zenith tries again in a while.", "after a failure")
        suite.expect(status(auto: false) == "Renewing on its own is off: use Renew Now before it expires.", "switched off")
        suite.expect(SideloadText.status(record(expires: nil), renewing: false, last: nil, auto: true, now: at(24, 9),
                                         locale: locale, calendar: jakarta, text: text)
                        == "Pocket’s install didn’t say when it expires: run its install script again.", "no date")

        let renewed = SideloadText.renewed(pocket, until: at(30, 10).addingTimeInterval(7 * 86_400), locale: locale,
                                           calendar: jakarta, text: text)
        suite.expect(renewed.title == "Pocket renewed" && renewed.subtitle == "Signed until Wed 6 Jan on paiz",
                     "the island once renewed: \(renewed.subtitle)")
        let unnamed = SideloadRecord(bundle: "x", name: "Celengan", project: "/p", script: "install.sh")
        suite.expect(SideloadText.renewed(unnamed, until: nil, locale: locale, calendar: jakarta, text: text).subtitle
                        == "Installed again on your iPhone", "no date, no phone name")
    }
}
