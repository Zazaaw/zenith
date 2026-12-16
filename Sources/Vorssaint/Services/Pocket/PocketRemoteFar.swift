// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import IOKit.pwr_mgt

/// Zenith fork: Pocket Remote away from this Mac's network. The person's
/// internet relay (`Pocket/Relay`) as saved, an owner-only file like the
/// pairing since it holds the access code. PocketRemotePart hands it to the
/// phone in the sealed state and joins the relay when the phone asks.
enum PocketRemoteFar {
    /// Posted on the main thread after a save or a forget.
    static let changed = Notification.Name("id.satuvisual.zenith.pocket.remote.farChanged")

    static func load() -> PocketFarConfig? {
        guard let text = ZenithSecretStore.read(PocketRemoteDefaults.farSecret),
              let saved = try? JSONDecoder().decode(PocketFarConfig.self, from: Data(text.utf8)) else { return nil }
        // Read as if typed, so a file edited by hand is held to the same rules.
        return PocketFarConfig(address: saved.url.absoluteString, code: saved.code)
    }

    /// nil forgets it. False when it couldn't be written.
    @discardableResult
    static func save(_ config: PocketFarConfig?) -> Bool {
        if let config {
            guard let data = try? JSONEncoder().encode(config),
                  ZenithSecretStore.save(String(decoding: data, as: UTF8.self), as: PocketRemoteDefaults.farSecret) else { return false }
        } else {
            ZenithSecretStore.delete(PocketRemoteDefaults.farSecret)
        }
        NotificationCenter.default.post(name: changed, object: nil)
        return true
    }
}

/// Keeps the Mac up while the phone uses it from afar: nobody is there to
/// wake it again. Idle sleep only: the screen still locks as usual, and a
/// closed lid still sleeps (Keep Awake has a mode for that). Main thread.
final class PocketRemoteAwake {
    private var system: IOPMAssertionID = 0
    private var display: IOPMAssertionID = 0

    /// `system`: the phone has Pocket open, or is on the relay. `display`: it
    /// sees the screen, which must be lit to be seen.
    func hold(system wantsSystem: Bool, display wantsDisplay: Bool) {
        set(&system, wantsSystem, kIOPMAssertionTypePreventUserIdleSystemSleep, "Zenith Pocket: the phone is using this Mac")
        set(&display, wantsDisplay, kIOPMAssertionTypePreventUserIdleDisplaySleep, "Zenith Pocket: the phone sees the screen")
    }

    deinit { hold(system: false, display: false) }

    private func set(_ id: inout IOPMAssertionID, _ on: Bool, _ type: String, _ name: String) {
        if on, id == 0 {
            var made: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                              name as CFString, &made) == kIOReturnSuccess else { return }
            id = made
        } else if !on, id != 0 {
            IOPMAssertionRelease(id)
            id = 0
        }
    }

    /// Lights the display, as a key press would.
    static func wakeDisplay() {
        var assertion: IOPMAssertionID = 0
        guard IOPMAssertionDeclareUserActivity("Zenith Pocket screen" as CFString, kIOPMUserActiveLocal, &assertion)
            == kIOReturnSuccess else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { IOPMAssertionRelease(assertion) }
    }
}
