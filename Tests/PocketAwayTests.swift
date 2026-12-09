// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the away lock on fixed readings: it locks only after the
/// phone was near and then stayed weak or silent for the whole delay, never
/// while the screen is locked, not again until the phone comes back, not for
/// the time the Mac slept; the phone is followed by name when its address
/// rotates; the settings fall back to safe values; the words read right;
/// and Settings search lands on the section. Nothing here touches Bluetooth.
enum PocketAwayTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-away-tracker") { tracker(suite) }
        suite.run("pocket-away-match") { match(suite) }
        suite.run("pocket-away-settings") { settings(suite) }
        suite.run("pocket-away-words") { words(suite) }
    }

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    private static let threshold = PocketAwayDistance.room.rawValue

    private static func tracker(_ suite: TestSuite) {
        // Never near: never locks, even when silent for long.
        var never = PocketAwayTracker()
        never.heard(rssi: -90, at: at(0), threshold: threshold)
        suite.expect(!never.shouldLock(now: at(300), threshold: threshold, delay: 30, locked: false),
                     "a phone that was never near does not lock the Mac")

        // Near, then silent: locks once the delay has passed.
        var silent = PocketAwayTracker()
        silent.heard(rssi: -50, at: at(0), threshold: threshold)
        suite.expect(silent.armed, "a near phone arms the lock")
        suite.expect(!silent.shouldLock(now: at(29), threshold: threshold, delay: 30, locked: false),
                     "silent for less than the delay is not away")
        suite.expect(silent.shouldLock(now: at(30), threshold: threshold, delay: 30, locked: false),
                     "silent for the whole delay is away")

        // Near, then weak: counts from the first weak check.
        var weak = PocketAwayTracker()
        weak.heard(rssi: -50, at: at(0), threshold: threshold)
        for second in stride(from: 1, through: 40, by: 1) {
            weak.heard(rssi: -95, at: at(TimeInterval(second)), threshold: threshold)
        }
        suite.expect(!weak.shouldLock(now: at(40), threshold: threshold, delay: 30, locked: false),
                     "the weak spell starts at the first check that sees it")
        for second in stride(from: 41, through: 72, by: 1) {
            weak.heard(rssi: -95, at: at(TimeInterval(second)), threshold: threshold)
        }
        suite.expect(weak.shouldLock(now: at(72), threshold: threshold, delay: 30, locked: false),
                     "weak for the whole delay is away")

        // A single weak blip in between strong readings is smoothed away.
        var blip = PocketAwayTracker()
        blip.heard(rssi: -50, at: at(0), threshold: threshold)
        blip.heard(rssi: -95, at: at(1), threshold: threshold)
        blip.heard(rssi: -50, at: at(2), threshold: threshold)
        _ = blip.shouldLock(now: at(2), threshold: threshold, delay: 30, locked: false)
        suite.expect((blip.smoothed ?? -127) >= Double(threshold), "one weak reading does not make the phone away")

        // A strong reading in the middle of a weak spell starts it over.
        var back = PocketAwayTracker()
        back.heard(rssi: -50, at: at(0), threshold: threshold)
        back.heard(rssi: -100, at: at(1), threshold: threshold)
        back.heard(rssi: -100, at: at(2), threshold: threshold)
        back.heard(rssi: -100, at: at(3), threshold: threshold)
        _ = back.shouldLock(now: at(3), threshold: threshold, delay: 30, locked: false)
        suite.expect(back.weakSince != nil, "a weak spell is being timed")
        for _ in 0..<8 { back.heard(rssi: -45, at: at(20), threshold: threshold) }
        _ = back.shouldLock(now: at(20), threshold: threshold, delay: 30, locked: false)
        suite.expect(back.weakSince == nil, "coming back near ends the weak spell")

        // Locked screen: never locks, and disarms until the phone is near again.
        var locked = PocketAwayTracker()
        locked.heard(rssi: -50, at: at(0), threshold: threshold)
        suite.expect(!locked.shouldLock(now: at(100), threshold: threshold, delay: 30, locked: true),
                     "nothing locks a locked screen")
        suite.expect(!locked.armed, "a locked screen disarms")
        suite.expect(!locked.shouldLock(now: at(200), threshold: threshold, delay: 30, locked: false),
                     "unlocked without the phone near: no lock")
        locked.heard(rssi: -55, at: at(210), threshold: threshold)
        suite.expect(locked.shouldLock(now: at(240), threshold: threshold, delay: 30, locked: false),
                     "once near again, walking away locks again")

        // After a lock it waits for the phone.
        var after = PocketAwayTracker()
        after.heard(rssi: -50, at: at(0), threshold: threshold)
        after.reset()
        suite.expect(!after.shouldLock(now: at(500), threshold: threshold, delay: 30, locked: false),
                     "after a lock it does not lock again until the phone is near")

        // Sleep is not time away.
        var asleep = PocketAwayTracker()
        asleep.heard(rssi: -50, at: at(0), threshold: threshold)
        asleep.woke(at: at(3600))
        suite.expect(!asleep.shouldLock(now: at(3601), threshold: threshold, delay: 30, locked: false),
                     "the hour asleep does not count as away")

        // CoreBluetooth's 127 ("no reading") counts as heard, not as a signal.
        var none = PocketAwayTracker()
        none.heard(rssi: 127, at: at(0), threshold: threshold)
        suite.expect(none.smoothed == nil && !none.armed, "127 is no reading")
    }

    private static func match(_ suite: TestSuite) {
        let chosen = PocketAwaySettings(enabled: true, phoneID: "A", phoneName: "paiz", threshold: threshold, delay: 30)
        suite.expect(PocketAwayMatch.isPhone(id: "A", name: nil, settings: chosen), "the chosen identifier")
        suite.expect(PocketAwayMatch.isPhone(id: "B", name: "paiz", settings: chosen), "a new address with the same name")
        suite.expect(!PocketAwayMatch.isPhone(id: "B", name: nil, settings: chosen), "an unnamed stranger")
        suite.expect(!PocketAwayMatch.isPhone(id: "B", name: "Budi’s iPhone", settings: chosen), "another phone")
        let unnamed = PocketAwaySettings(enabled: true, phoneID: "A", phoneName: "", threshold: threshold, delay: 30)
        suite.expect(!PocketAwayMatch.isPhone(id: "B", name: "", settings: unnamed), "no name to follow")
    }

    private static func settings(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.pocket-away"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: "com.vorssaint.tests.pocket-away")
        var read = PocketAwaySettings.current(defaults)
        suite.expect(!read.enabled && !read.isReady, "off until turned on")
        suite.expect(read.threshold == PocketAwayDistance.room.rawValue && read.delay == 30, "out of the room, 30 s")
        defaults.set(true, forKey: PocketAwayDefaults.enabled)
        suite.expect(!PocketAwaySettings.current(defaults).isReady, "on, but no phone picked: not guarding")
        defaults.set("paiz", forKey: PocketAwayDefaults.phoneName)
        defaults.set(-1, forKey: PocketAwayDefaults.distance)
        defaults.set(7, forKey: PocketAwayDefaults.delay)
        read = PocketAwaySettings.current(defaults)
        suite.expect(read.isReady, "on with a phone: guarding")
        suite.expect(read.threshold == PocketAwayDistance.room.rawValue, "an unknown distance falls back")
        suite.expect(read.delay == 30, "an unknown delay falls back")
        defaults.removePersistentDomain(forName: "com.vorssaint.tests.pocket-away")

        suite.expect(SettingsSectionAnchor.zenithPocketAway.page == .pocket, "the section lands on iPhone & Watch")
    }

    private static func words(_ suite: TestSuite) {
        let text = ZenithStrings.pocketAway(.enUS)
        suite.expect(text.seconds(30) == "30 seconds" && text.seconds(60) == "1 minute" && text.seconds(120) == "2 minutes",
                     "delays read naturally")
        suite.expect(text.near("paiz", signal: -52) == "paiz is near (−52 dBm)", "near, with a real minus sign")
        suite.expect(text.entry("paiz", signal: -48) == "paiz · −48 dBm", "a picker entry")
        suite.expect(text.all.allSatisfy { !$0.contains("'") }, "curly apostrophes only")
        suite.expect(text.all.allSatisfy { !$0.isEmpty }, "no empty strings")
    }
}
