// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

/// Zenith fork: the parts Zenith Pocket shares beyond its first round, made
/// fresh each time the link starts. One line per part.
enum PocketParts {
    static func make() -> [PocketPart] {
        // One line per part, e.g. `PocketClaudePart(),`.
        let parts: [PocketPart] = [
            PocketClaudePart(),
            PocketKickoffPart(), // Zenith fork: Kickoff (after Claude: it adds to its field)
            PocketWatchtowerPart(),
            PocketProjectsPart(), // Zenith fork: every site on Vercel, ideas, and work only on this Mac
            PocketWifiPart(), // Zenith fork: the way out, timed, and who's on the network
            PocketHealthPart(),
            PocketSoundPart(),
            PocketMediaPart(),
            PocketToolsPart(),
            PocketDropPart(),
            PocketRemotePart(),
            PocketIntruderPart(), // Zenith fork: the wrong-password photo
            PocketFilesPart(), // Zenith fork: Pocket Files
            PocketSettingsPart(), // Zenith fork: Zenith's settings from the phone
            PocketThrowPart(), // Zenith fork: Throw's black hole
            PocketDeckPart(), // Zenith fork: Pocket Deck
            PocketRenewPart(), // Zenith fork: renewing sideloaded apps, asked from the phone
            PocketRecapPart(), // Zenith fork: the recaps (last: it reads whether Claude is shared)
        ]
        return parts
    }
}
