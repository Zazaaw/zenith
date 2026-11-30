// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation

// Zenith fork: Caps Lock in the closed island. While Caps Lock is on, the
// island's wings come out with a flat green dot breathing a faint light on
// the left of the camera and "A↑" on the right, over whatever else the
// island shows (music and timers come back when it goes off). Off, nothing.
// Pure decisions here, so the tests reach them; CapsLockIslandService
// listens, CapsLockStrip draws.

enum CapsLockIslandSupport {
    /// The island's status green (charging's), on the island's black.
    static let greenHex: UInt32 = 0x34D399
    /// The dot's side and the label, as the approved mockup has them.
    static let dotSize: CGFloat = 8
    static let label = "A↑"
    static let labelSize: CGFloat = 13
    /// The light around the dot: at most this opacity, one breath this long.
    static let glow: Double = 0.2
    static let breath: TimeInterval = 1.8
    /// The light at rest and at the top of a breath, as shares of `glow`,
    /// with its spread (a shadow's radius) and how far it grows past the dot.
    static let glowRest: Double = 0.35
    static let glowRadius: ClosedRange<CGFloat> = 3...5
    static let glowScale: ClosedRange<CGFloat> = 1.6...2.6

    /// On, unless turned off on the island page; and only with the island on.
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        NotchSupport.isEnabled(in: defaults) && (defaults.object(forKey: DefaultsKey.notchCapsLock) as? Bool ?? true)
    }

    /// Whether Caps Lock is on now, read from the session (no permission needed).
    static func isCapsLockOn() -> Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }

    /// What the closed island shows: Caps Lock over the activity chosen or
    /// next in line while it is on, whatever was picked.
    static func activity(capsLockOn: Bool, otherwise: NotchCompactActivity?) -> NotchCompactActivity? {
        capsLockOn ? .capsLock : otherwise
    }

    /// How the dot moves: breathing, its light still (Reduce Motion), or a
    /// bare dot (Battery Saver keeps the island from animating).
    enum Motion: Equatable { case breathing, still, bare }

    static func motion(savingBattery: Bool, reduceMotion: Bool) -> Motion {
        if savingBattery { return .bare }
        return reduceMotion ? .still : .breathing
    }

    /// The light's opacity at a breath's rest and top.
    static var glowOpacity: ClosedRange<Double> { glow * glowRest...glow }
}

/// The words Caps Lock shows (English in every language, as Zenith's own pages).
enum CapsLockIslandText {
    static let title = "Caps Lock"
    static let isOn = "Caps Lock is on"
}
