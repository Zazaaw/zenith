// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the reminder before Pocket on the iPhone expires, on fixed
/// inputs: the date read out of a profile's bytes, the report carrying it
/// to the Mac and still reading without it, which date the Mac keeps, when
/// the "tomorrow" and "expired" notices fall due (each once per date), the
/// words Settings and the notice show, and where Settings search lands.
/// Nothing here shows a notice or sets a timer.
enum PocketExpiryTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-expiry-profile") { profile(suite) }
        suite.run("pocket-expiry-report") { report(suite) }
        suite.run("pocket-expiry-keeping") { keeping(suite) }
        suite.run("pocket-expiry-schedule") { schedule(suite) }
        suite.run("pocket-expiry-words") { words(suite) }
        suite.run("pocket-expiry-settings") { settings(suite) }
    }

    private static let jakarta: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }()

    /// A moment in Jakarta in December 2025 (the 4th is a Thursday).
    private static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        jakarta.date(from: DateComponents(year: 2025, month: 12, day: day, hour: hour, minute: minute))!
    }

    private static let expiry = at(4, 10)
    private static let text = ZenithStrings.pocketExpiry(.enUS)

    // MARK: Profile

    /// The XML a Personal Team's profile carries, shortened.
    private static let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AppIDName</key>
            <string>XC id satuvisual zenith pocket</string>
            <key>CreationDate</key>
            <date>2025-11-27T03:00:00Z</date>
            <key>ExpirationDate</key>
            <date>2025-12-04T03:00:00Z</date>
            <key>Name</key>
            <string>iOS Team Provisioning Profile: id.satuvisual.zenith.pocket</string>
            <key>TimeToLive</key>
            <integer>7</integer>
        </dict>
        </plist>
        """

    /// Binary junk on either side, as the CMS envelope puts it: DER headers,
    /// zero bytes, bytes that aren't UTF-8, and the signature after.
    private static func envelope(_ body: String) -> Data {
        var data = Data([0x30, 0x80, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02, 0xA0, 0x80,
                         0x00, 0x00, 0xFF, 0xFE, 0xC3, 0x28, 0x3C, 0x3F]) // ends in "<?" but no "xml"
        data.append(Data(body.utf8))
        data.append(Data([0xA0, 0x82, 0x0B, 0x00, 0x00, 0x30, 0x82, 0xFF, 0x80, 0x3C, 0x2F, 0x00, 0x3E]))
        data.append(Data((0..<512).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }))
        return data
    }

    private static func profile(_ suite: TestSuite) {
        let blob = envelope(plist)
        suite.expect(PocketProvision.expirationDate(inProfile: blob) == expiry,
                     "the ExpirationDate out of a profile wrapped in binary: \(String(describing: PocketProvision.expirationDate(inProfile: blob)))")
        let xml = PocketProvision.plist(inProfile: blob).flatMap { String(data: $0, encoding: .utf8) }
        suite.expect(xml?.hasPrefix("<?xml") == true && xml?.hasSuffix("</plist>") == true,
                     "exactly the plist, from its prolog through </plist>")
        let noProlog = plist.components(separatedBy: "\n").dropFirst(2).joined(separator: "\n")
        suite.expect(PocketProvision.expirationDate(inProfile: envelope(noProlog)) == expiry, "a plist without its prolog still reads")
        suite.expect(PocketProvision.expirationDate(inProfile: Data()) == nil, "no bytes, no date")
        suite.expect(PocketProvision.expirationDate(inProfile: Data((0..<4096).map { UInt8(truncatingIfNeeded: $0) })) == nil,
                     "junk alone has no date")
        let cut = String(plist.prefix(plist.count - 12))
        suite.expect(PocketProvision.expirationDate(inProfile: envelope(cut)) == nil, "a plist cut short reads as none")
        let undated = plist.replacingOccurrences(of: "<key>ExpirationDate</key>", with: "<key>Other</key>")
        suite.expect(PocketProvision.expirationDate(inProfile: envelope(undated)) == nil, "a profile without the key has no date")
        suite.expect(PocketProvision.expirationDate(of: Bundle(for: BundleMarker.self)) == nil,
                     "a bundle without embedded.mobileprovision (App Store, TestFlight, the simulator, a Mac) has none")
    }

    private final class BundleMarker {}

    // MARK: Report

    private static func report(_ suite: TestSuite) {
        let phone = PocketDeviceReport.Device(kind: .iphone, name: "Faiz’s iPhone", percent: 64, charging: false,
                                              readAt: at(1, 9))
        let encoder = JSONEncoder(), decoder = JSONDecoder()

        let withDate = PocketDeviceReport(devices: [phone], appExpiresAt: expiry)
        let round = (try? encoder.encode(withDate)).flatMap { try? decoder.decode(PocketDeviceReport.self, from: $0) }
        suite.expect(round == withDate && round?.appExpiresAt == expiry, "the date travels with the report")
        let live = (try? encoder.encode(PocketLive.report(withDate))).flatMap { try? decoder.decode(PocketLive.self, from: $0) }
        suite.expect(live == .report(withDate), "and over the live channel")

        // An older Pocket's report: no such key.
        let older = (try? encoder.encode(PocketDeviceReport(devices: [phone]))).flatMap { data -> PocketDeviceReport? in
            suite.expect(String(data: data, encoding: .utf8)?.contains("appExpiresAt") == false, "no date, no key")
            return try? decoder.decode(PocketDeviceReport.self, from: data)
        }
        suite.expect(older?.devices == [phone] && older?.appExpiresAt == nil, "a report from an older Pocket still reads")
        // An older Zenith reads the newer report as it always did.
        struct OlderReport: Decodable { var devices: [PocketDeviceReport.Device] }
        let read = (try? encoder.encode(withDate)).flatMap { try? decoder.decode(OlderReport.self, from: $0) }
        suite.expect(read?.devices == [phone], "an older Zenith reads the battery past the new field")

        suite.expect(PocketPresentation.deviceReport(phone: phone, watch: nil, now: at(1, 9), appExpiresAt: expiry)?
                        .appExpiresAt == expiry, "the phone's report carries it")
        suite.expect(PocketPresentation.deviceReport(phone: phone, watch: nil, now: at(1, 9))?.appExpiresAt == nil,
                     "and none without a profile")
        suite.expect(PocketPresentation.deviceReport(phone: nil, watch: nil, now: at(1, 9), appExpiresAt: expiry) == nil,
                     "no battery, no report, as before")
    }

    // MARK: Keeping

    private static func keeping(_ suite: TestSuite) {
        let now = at(1, 10)
        func merged(_ current: PocketExpiryRecord?, _ date: Date?, phone: String? = "Faiz’s iPhone",
                    readAt: Date = at(1, 10)) -> PocketExpiryRecord? {
            PocketExpiryRules.merged(current, reported: date, phone: phone, readAt: readAt, now: now)
        }
        let first = merged(nil, expiry)
        suite.expect(first == PocketExpiryRecord(expiresAt: expiry, phone: "Faiz’s iPhone"), "the first date is kept with the phone")
        suite.expect(merged(nil, nil) == nil, "no date, nothing kept")

        var shown = first!
        shown.noticed = [.tomorrow]
        suite.expect(merged(shown, expiry.addingTimeInterval(0.4))?.noticed == [.tomorrow],
                     "the same date (within a second, through JSON) keeps the notices shown")
        let reinstalled = merged(shown, at(11, 10))
        suite.expect(reinstalled == PocketExpiryRecord(expiresAt: at(11, 10), phone: "Faiz’s iPhone"),
                     "a reinstall's new date starts afresh, both notices to come")
        suite.expect(merged(shown, expiry, phone: "Pocket iPhone")?.phone == "Pocket iPhone", "a new name is taken")
        suite.expect(merged(shown, expiry, phone: "  ")?.phone == "Faiz’s iPhone" && merged(shown, expiry, phone: nil)?.phone == "Faiz’s iPhone",
                     "no name keeps the one known")
        suite.expect(merged(nil, expiry, phone: nil)?.phone == nil, "an unnamed phone stays unnamed")

        suite.expect(merged(shown, nil) == shown, "a report without a date (an older Pocket) leaves the date alone")
        suite.expect(merged(shown, nil, readAt: at(5, 9)) == nil,
                     "one read past the date: the app still opens, so the date no longer applies")
        suite.expect(merged(shown, nil, readAt: expiry) == shown, "read at the very moment, not past it")

        suite.expect(merged(nil, now.addingTimeInterval(PocketExpiryRules.plausibleAhead + 60)) == nil
                        && merged(shown, now.addingTimeInterval(-PocketExpiryRules.plausibleBehind - 60)) == shown,
                     "a date from a clock gone wrong is left out")
        suite.expect(merged(nil, at(1, 8))?.expiresAt == at(1, 8), "a date just gone is kept: it has expired")

        let name = "com.vorssaint.tests.pocket-expiry"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "test defaults")
            return
        }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        PocketExpiryRules.save(shown, in: defaults)
        suite.expect(PocketExpiryRules.load(in: defaults) == shown, "the record survives a relaunch")
        PocketExpiryRules.save(nil, in: defaults)
        suite.expect(PocketExpiryRules.load(in: defaults) == nil && defaults.object(forKey: PocketDefaults.expiry) == nil,
                     "forgetting removes it")
        defaults.set(Data("{".utf8), forKey: PocketDefaults.expiry)
        suite.expect(PocketExpiryRules.load(in: defaults) == nil, "a damaged record reads as none")
    }

    // MARK: Schedule

    private static func schedule(_ suite: TestSuite) {
        let fresh = PocketExpiryRecord(expiresAt: expiry, phone: "Faiz’s iPhone")
        let warning = expiry.addingTimeInterval(-PocketExpiryRules.lead)
        suite.expect(warning == at(3, 10), "the first notice comes a day ahead")
        suite.expect(PocketExpirySchedule.due(fresh, now: at(1, 10)) == nil, "days ahead, nothing")
        suite.expect(PocketExpirySchedule.nextWake(fresh, now: at(1, 10)) == warning, "the timer waits for the day before")
        suite.expect(PocketExpirySchedule.due(fresh, now: warning.addingTimeInterval(-1)) == nil, "not a second early")
        suite.expect(PocketExpirySchedule.due(fresh, now: warning) == .tomorrow, "“expires tomorrow” a day ahead")

        let warned = PocketExpirySchedule.marking(.tomorrow, in: fresh)
        suite.expect(PocketExpirySchedule.due(warned, now: at(3, 18)) == nil, "once")
        suite.expect(PocketExpirySchedule.nextWake(warned, now: at(3, 18)) == expiry, "then the timer waits for the date")
        suite.expect(PocketExpirySchedule.due(warned, now: expiry) == .expired, "“has expired” when it comes")
        let done = PocketExpirySchedule.marking(.expired, in: warned)
        suite.expect(PocketExpirySchedule.due(done, now: at(9, 10)) == nil && PocketExpirySchedule.nextWake(done, now: at(9, 10)) == nil,
                     "and nothing after: no timer left")

        // A week walked hour by hour, as the timer would wake: two notices.
        var record = fresh, said: [PocketExpiryNotice] = []
        var now = at(1, 10)
        while now < at(12, 10) {
            if let due = PocketExpirySchedule.due(record, now: now) {
                said.append(due)
                record = PocketExpirySchedule.marking(due, in: record)
            }
            now = now.addingTimeInterval(3600)
        }
        suite.expect(said == [.tomorrow, .expired], "a week: each notice once, in order: \(said)")

        // The Mac asleep through the day before: only the expired one, not a late "tomorrow".
        suite.expect(PocketExpirySchedule.due(fresh, now: at(5, 8)) == .expired, "woken after the date: “has expired”")
        let late = PocketExpirySchedule.marking(.expired, in: fresh)
        suite.expect(late.noticed == Set(PocketExpiryNotice.allCases) && PocketExpirySchedule.due(late, now: at(5, 9)) == nil,
                     "which stands for both")

        // A reinstall: the new date's notices come again.
        let next = PocketExpiryRules.merged(done, reported: at(11, 10), phone: nil, readAt: at(4, 12), now: at(4, 12))!
        suite.expect(PocketExpirySchedule.due(next, now: at(10, 10)) == .tomorrow && next.phone == "Faiz’s iPhone",
                     "a new date, its own notices")
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        let gb = Locale(identifier: "en_GB")
        let record = PocketExpiryRecord(expiresAt: expiry, phone: "Faiz’s iPhone")
        func line(_ now: Date, _ record: PocketExpiryRecord = record, locale: Locale = gb) -> String {
            PocketExpiryText.line(record, now: now, locale: locale, calendar: jakarta, text: text)
        }
        suite.expect(line(at(1, 10)) == "Pocket on Faiz’s iPhone expires in 3 days (Thu 4 Dec)", line(at(1, 10)))
        suite.expect(line(at(1, 16)) == "Pocket on Faiz’s iPhone expires in 3 days (Thu 4 Dec)", "rounded, not cut: \(line(at(1, 16)))")
        suite.expect(line(at(2, 9)) == "Pocket on Faiz’s iPhone expires in 2 days (Thu 4 Dec)", line(at(2, 9)))
        suite.expect(line(at(3, 8)) == "Pocket on Faiz’s iPhone expires in 1 day (Thu 4 Dec)", "one day, singular: \(line(at(3, 8)))")
        suite.expect(line(at(3, 12)) == "Pocket on Faiz’s iPhone expires tomorrow at 10:00", "the last day: \(line(at(3, 12)))")
        suite.expect(line(at(4, 8)) == "Pocket on Faiz’s iPhone expires today at 10:00", line(at(4, 8)))
        suite.expect(line(at(4, 10)) == "Pocket on Faiz’s iPhone expired on Thu 4 Dec", line(at(4, 10)))
        suite.expect(line(at(20, 10)) == "Pocket on Faiz’s iPhone expired on Thu 4 Dec", "and stays so")
        suite.expect(line(at(1, 10), PocketExpiryRecord(expiresAt: expiry)) == "Pocket on your iPhone expires in 3 days (Thu 4 Dec)",
                     "an unnamed phone is “your iPhone”")
        let us = line(at(1, 10), locale: Locale(identifier: "en_US"))
        suite.expect(us.contains("Dec 4") && us.contains("Thu"), "the locale's own order: \(us)")
        suite.expect(PocketExpiryText.daysLeft(record, now: expiry.addingTimeInterval(-7 * 86_400 + 60)) == 7,
                     "a fresh install reads 7 days")

        suite.expect(PocketExpiryText.tone(record, now: at(3, 9)) == .normal, "more than a day: plain")
        suite.expect(PocketExpiryText.tone(record, now: at(3, 10, 1)) == .lastDay, "the last day: the warning colour")
        suite.expect(PocketExpiryText.tone(record, now: expiry) == .expired, "expired: the error colour")

        let tomorrow = PocketExpiryText.notice(.tomorrow, record: record, now: at(3, 10), calendar: jakarta, text: text)
        suite.expect(tomorrow.title == "Zenith Pocket expires tomorrow"
                        && tomorrow.subtitle == "Reinstall it on Faiz’s iPhone to keep it working", "\(tomorrow)")
        let today = PocketExpiryText.notice(.tomorrow, record: record, now: at(4, 7), calendar: jakarta, text: text)
        suite.expect(today.title == "Zenith Pocket expires today", "a Mac that woke late says today: \(today.title)")
        let expired = PocketExpiryText.notice(.expired, record: record, now: expiry, calendar: jakarta, text: text)
        suite.expect(expired.title == "Zenith Pocket has expired" && expired.subtitle == "Reinstall it on Faiz’s iPhone to use it again",
                     "\(expired)")

        suite.expect(text.all.allSatisfy { !$0.isEmpty && !$0.contains("Vorssaint") }, "every string is set, none says Vorssaint")
        suite.expect(text.info.contains("7 days") && text.info.contains("install.sh"), "the ⓘ says why and how")
        suite.expect(!text.info.contains("/Users/"), "and names no one's folder")

        // The notice: one key, so "has expired" replaces a "tomorrow" still waiting.
        suite.expect(ZenithNotice.Kind.pocketExpiry.priority < ZenithNotice.Kind.batteryLow.priority
                        && ZenithNotice.Kind.pocketExpiry.priority < ZenithNotice.Kind.meeting.priority,
                     "below a low battery and a call about to start")
        suite.expect(ZenithNoticeQueue.lifetime(.pocketExpiry) >= 10 * 60 && ZenithNoticeTiming.duration(.pocketExpiry) >= 6,
                     "it waits out an open island, and stays long enough to read")
        var queue = ZenithNoticeQueue()
        let first = ZenithNotice(kind: .pocketExpiry, key: ZenithNoticeKey.pocketExpiry, title: tomorrow.title,
                                 subtitle: tomorrow.subtitle, glyph: .symbol(PocketExpiryText.symbol, .amber))
        let second = ZenithNotice(kind: .pocketExpiry, key: ZenithNoticeKey.pocketExpiry, title: expired.title,
                                  subtitle: expired.subtitle, glyph: .symbol(PocketExpiryText.symbol, .red))
        suite.expect(queue.enqueue(first, now: 0) == .queued && queue.enqueue(second, now: 1) == .coalesced
                        && queue.next(now: 2)?.title == expired.title && queue.isEmpty, "one notice at a time, the newer one")
    }

    // MARK: Settings

    private static func settings(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.pocket-expiry-settings"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "test defaults")
            return
        }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        PocketDefaults.register(in: defaults)
        suite.expect(defaults.bool(forKey: PocketDefaults.expiryReminder), "the reminder starts on")
        suite.expect(!PocketExpiryRules.remindersOn(in: defaults), "but nothing runs while Pocket is off")
        defaults.set(true, forKey: PocketDefaults.enabled)
        suite.expect(PocketExpiryRules.remindersOn(in: defaults), "Pocket on: it runs")
        defaults.set(false, forKey: PocketDefaults.expiryReminder)
        suite.expect(!PocketExpiryRules.remindersOn(in: defaults), "its switch off: it doesn't")
        suite.expect(PocketDefaults.expiryReminder.hasPrefix("zenithPocket") && PocketDefaults.expiry.hasPrefix("zenithPocket"),
                     "Pocket's own keys")
        suite.expect(!SettingsBackupSupport.exportKeys().contains(PocketDefaults.expiry), "the date never goes in a backup")

        suite.expect(SettingsSectionAnchor.zenithPocketExpiry.page == .pocket, "the section lands on iPhone & Watch")
        let state = SettingsSearchState(defaults: defaults, hardware: .init(
            battery: true, notchedDisplay: true, plainDisplay: false,
            keyboardLight: true, bluetoothSleep: true, brightnessOSD: true))
        let all: (AppFeature) -> Bool = { _ in true }
        let target = FeatureSettingsDestination(.pocket, sectionAnchor: .zenithPocketExpiry)
        for query in ["pocket expires", "remind me before pocket expires", "kedaluwarsa", "install ulang", "free apple id"] {
            let items = SettingsDirectory.searchItems(Strings.localized(.enUS), language: .enUS, state: state)
            let found = SettingsSearchSupport.groupedMatchingItems(query: query, items: items, isAvailable: all)
                .flatMap { ($0.parentMatches ? [$0.parentSuggestion] : []) + $0.suggestions }
                .prefix(ForkSettingsSearchTests.top)
                .map { SettingsSearchSupport.route(for: $0, isAvailable: all).destination }
            suite.expect(found.contains(target), "searching \"\(query)\" opens Expiry: \(found)")
        }
    }
}
