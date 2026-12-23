// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: switching Zenith's settings from the phone, on a scratch
/// preferences domain: what the phone sees, and which asks the Mac takes.
enum PocketPhoneSettingsTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-phone-settings") { rules(suite) }
    }

    private static func rules(_ suite: TestSuite) {
        let name = "vorss.tests.phone-settings"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let list = [
            PocketPhoneSetting(id: "a", key: "zenithTestA", defaultOn: false, title: "Alpha",
                               detail: { $0 ? "yes" : "no" }, symbol: "star", tint: "blue", apply: { _ in }),
            PocketPhoneSetting(id: "b", key: "zenithTestB", defaultOn: true, title: "Beta",
                               detail: { $0 ? "yes" : "no" }, symbol: "moon", tint: "red", apply: { _ in }),
        ]

        // Allowed by default; the phone sees both, at their defaults.
        suite.expect(PocketPhoneSettingsRules.allowed(defaults), "allowed until the Mac says no")
        let shared = PocketPhoneSettingsRules.shared(list, allowed: true, defaults: defaults)
        suite.expect(shared?.toggles.map(\.id) == ["a", "b"], "both listed in order")
        suite.expect(shared?.toggles.map(\.on) == [false, true], "defaults used when unset")
        suite.expect(shared?.toggles.first?.detail == "no", "detail follows the value")
        defaults.set(true, forKey: "zenithTestA")
        suite.expect(PocketPhoneSettingsRules.shared(list, allowed: true, defaults: defaults)?.toggles.first?.on == true,
                     "a set value wins")

        // Refused: not allowed, or an id the Mac didn't list.
        suite.expect(PocketPhoneSettingsRules.shared(list, allowed: false, defaults: defaults) == nil, "nothing shared when off")
        suite.expect(PocketPhoneSettingsRules.shared([], allowed: true, defaults: defaults) == nil, "nothing shared when empty")
        suite.expect(PocketPhoneSettingsRules.decide(id: "a", on: false, settings: list, allowed: false, defaults: defaults)
                     == .refuse(PocketPhoneSettingsRules.offOnMac), "refused when the Mac says no")
        suite.expect(PocketPhoneSettingsRules.decide(id: "zenithPocketRemoteUnlock", on: true, settings: list, allowed: true,
                                                     defaults: defaults) == .refuse(PocketPhoneSettingsRules.unknown),
                     "an unlisted id is refused, even a real key")

        // Taken, and whether anything changes.
        suite.expect(PocketPhoneSettingsRules.decide(id: "a", on: false, settings: list, allowed: true, defaults: defaults)
                     == .apply(changed: true), "a change")
        suite.expect(PocketPhoneSettingsRules.decide(id: "b", on: true, settings: list, allowed: true, defaults: defaults)
                     == .apply(changed: false), "already so")
        defaults.set(false, forKey: PocketDefaults.phoneSettings)
        suite.expect(!PocketPhoneSettingsRules.allowed(defaults), "the Mac's switch reads")
        suite.expect(PocketPhoneSettingsRules.done("Mechakey", on: true) == "Mechakey is on on your Mac.", "toast words")

    }
}
