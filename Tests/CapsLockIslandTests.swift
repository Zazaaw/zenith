// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Caps Lock in the island's decisions: on by default with the
/// island, over every other activity while on, how the dot moves, and the
/// approved look (a 20% light breathing every 1.8 s, "A↑"). No monitor.
enum CapsLockIslandTests {
    static func run(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.caps-lock-island"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: AppFeature.notch.availabilityKey)
        defaults.set(true, forKey: DefaultsKey.notchEnabled)
        suite.expect(CapsLockIslandSupport.isEnabled(in: defaults), "on by default once the island is on")
        defaults.set(false, forKey: DefaultsKey.notchCapsLock)
        suite.expect(!CapsLockIslandSupport.isEnabled(in: defaults), "its card on the island page turns it off")
        defaults.set(true, forKey: DefaultsKey.notchCapsLock)
        defaults.set(false, forKey: DefaultsKey.notchEnabled)
        suite.expect(!CapsLockIslandSupport.isEnabled(in: defaults), "nothing listens while the island is off")

        for other in [NotchCompactActivity.music, .timer, .meeting, nil] {
            suite.expect(CapsLockIslandSupport.activity(capsLockOn: true, otherwise: other) == .capsLock,
                         "Caps Lock on shows over \(other?.rawValue ?? "nothing")")
            suite.expect(CapsLockIslandSupport.activity(capsLockOn: false, otherwise: other) == other,
                         "Caps Lock off leaves \(other?.rawValue ?? "nothing") as it was")
        }

        suite.expect(CapsLockIslandSupport.motion(savingBattery: false, reduceMotion: false) == .breathing,
                     "the light breathes")
        suite.expect(CapsLockIslandSupport.motion(savingBattery: false, reduceMotion: true) == .still,
                     "Reduce Motion keeps the light still")
        suite.expect(CapsLockIslandSupport.motion(savingBattery: true, reduceMotion: false) == .bare
                        && CapsLockIslandSupport.motion(savingBattery: true, reduceMotion: true) == .bare,
                     "Battery Saver leaves the bare dot")

        suite.expect(CapsLockIslandSupport.glow == 0.2 && CapsLockIslandSupport.glowOpacity.upperBound == 0.2
                        && CapsLockIslandSupport.glowOpacity.lowerBound > 0 && CapsLockIslandSupport.glowOpacity.lowerBound <= 0.1,
                     "a faint light: 20% at the top of a breath")
        suite.expect(CapsLockIslandSupport.breath == 1.8 && CapsLockIslandSupport.label == "A↑"
                        && CapsLockIslandSupport.dotSize == 8 && CapsLockIslandSupport.greenHex == 0x3CE84A,
                     "the approved mockup: a breath of 1.8 s, A↑, an 8 pt dot in the Caps Lock light's green")
        suite.expect(NotchCompactActivity.capsLock.symbol == "capslock.fill"
                        && NotchCompactActivity.capsLock.title(.enUS) == "Caps Lock",
                     "named and drawn as Caps Lock wherever the island lists it")
    }
}
