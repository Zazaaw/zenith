// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the wrong-password photo on fixed readings: macOS's count
/// read out of the account policy, one photo per locked spell at the chosen
/// number of tries (measured from the lock, since Touch ID unlocks leave the
/// count as it was), the settings' safe fallbacks, the record surviving a
/// round trip, the words, and where Settings search lands. Nothing here
/// touches the camera or Open Directory.
enum PocketIntruderTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-intruder-count") { count(suite) }
        suite.run("pocket-intruder-watch") { watch(suite) }
        suite.run("pocket-intruder-settings") { settings(suite) }
        suite.run("pocket-intruder-words") { words(suite) }
    }

    private static func policy(_ failed: Any?) -> Data {
        var dictionary: [String: Any] = ["creationTime": 1_793_536_649.46, "passwordLastSetTime": 1_794_889_464.41]
        if let failed { dictionary["failedLoginCount"] = failed }
        return try! PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }

    private static func count(_ suite: TestSuite) {
        suite.expect(PocketIntruderCount.failedLogins(policy: policy(0)) == 0, "no wrong passwords")
        suite.expect(PocketIntruderCount.failedLogins(policy: policy(3)) == 3, "three wrong passwords")
        suite.expect(PocketIntruderCount.failedLogins(policy: policy("2")) == 2, "a count written as text")
        suite.expect(PocketIntruderCount.failedLogins(policy: policy(nil)) == nil, "no count on record")
        suite.expect(PocketIntruderCount.failedLogins(policy: Data("nonsense".utf8)) == nil, "not a policy")
    }

    private static func watch(_ suite: TestSuite) {
        // Two tries, from a count Touch ID left at 1.
        var spell = PocketIntruderWatch()
        spell.locked(count: 1)
        suite.expect(!spell.read(count: 1, tries: 2), "nothing typed yet")
        suite.expect(!spell.read(count: 2, tries: 2), "one wrong password is not two")
        suite.expect(spell.read(count: 3, tries: 2), "the second wrong password takes the photo")
        suite.expect(spell.attempts == 2, "two, counted from the lock")
        suite.expect(!spell.read(count: 4, tries: 2), "one photo per locked spell")
        suite.expect(spell.attempts == 3, "the tries keep counting")

        // A password sign-in resets macOS's count: start from there.
        var reset = PocketIntruderWatch()
        reset.locked(count: 4)
        suite.expect(!reset.read(count: 0, tries: 1), "a reset is not a wrong password")
        suite.expect(reset.read(count: 1, tries: 1), "one after the reset, with one try chosen")

        // No count when the Mac locked: the first reading is the start.
        var late = PocketIntruderWatch()
        late.locked(count: nil)
        suite.expect(!late.read(count: 5, tries: 1), "the first reading is the baseline")
        suite.expect(late.read(count: 6, tries: 1), "then a wrong password counts")

        // An unreadable count changes nothing.
        var blind = PocketIntruderWatch()
        blind.locked(count: 0)
        suite.expect(!blind.read(count: nil, tries: 1), "no reading, no photo")

        // A new lock starts over.
        var again = PocketIntruderWatch()
        again.locked(count: 0)
        _ = again.read(count: 2, tries: 2)
        again.locked(count: 2)
        suite.expect(!again.photographed && again.attempts == 0, "a new lock is a new spell")
        suite.expect(again.read(count: 4, tries: 2), "and takes its own photo")
    }

    private static func settings(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.pocket-intruder"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        var read = PocketIntruderSettings.current(defaults)
        suite.expect(!read.enabled, "off until turned on")
        suite.expect(read.tries == 2 && read.sendToPhone, "two tries, sent to the phone")
        defaults.set(4, forKey: PocketIntruderDefaults.tries)
        defaults.set(false, forKey: PocketIntruderDefaults.sendToPhone)
        read = PocketIntruderSettings.current(defaults)
        suite.expect(read.tries == 2, "an unknown number of tries falls back")
        suite.expect(!read.sendToPhone, "kept on the Mac only")

        let record = PocketIntruderRecord(at: Date(timeIntervalSince1970: 1_800_000_000), attempts: 3,
                                          photo: "Wrong password.jpg", hash: "abc", told: false)
        PocketIntruderRecord.save(record, defaults)
        suite.expect(PocketIntruderRecord.load(defaults) == record, "the record survives a round trip")
        PocketIntruderRecord.save(nil, defaults)
        suite.expect(PocketIntruderRecord.load(defaults) == nil, "and can be cleared")
        defaults.removePersistentDomain(forName: name)

        suite.expect(SettingsSectionAnchor.zenithPocketIntruder.page == .pocket, "the section lands on iPhone & Watch")
    }

    private static func words(_ suite: TestSuite) {
        let text = ZenithStrings.pocketIntruder(.enUS)
        suite.expect(text.tries(1) == "1 wrong password" && text.tries(2) == "2 wrong passwords", "singular and plural")
        suite.expect(text.noticeTitle(2) == "2 wrong passwords while you were away", "the island's title")
        suite.expect(text.noticeSubtitle(time: "10:42", photo: true) == "At 10:42 · click to see the photo", "with a photo")
        suite.expect(text.noticeSubtitle(time: "10:42", photo: false) == "At 10:42", "without one")
        suite.expect(text.all.allSatisfy { !$0.contains("'") && !$0.isEmpty }, "curly apostrophes, no empty strings")
    }
}
