// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: Pocket Remote's section on Settings → iPhone & Watch. English
// in every language, like the rest of the page.

struct ZenithPocketRemoteStrings {
    let section = "Remote"
    let footer = "Your iPhone becomes this Mac’s remote in the Pocket app’s Remote tab. Buttons work from anywhere; the trackpad and the screen need the iPhone on the same network, or Away from Wi-Fi turned on."
    let buttons = "Buttons"
    let buttonsCaption = "Play and pause, volume, brightness, Mission Control, Spotlight, open an app, lock the Mac and other buttons, from anywhere your phone reaches the relay."
    let trackpad = "Trackpad & keyboard"
    let trackpadCaption = "Move the pointer, click, scroll and type from the phone, straight to this Mac over your own network, sealed with the pairing’s key."
    let screen = "Screen"
    let screenCaption = "See this Mac’s screen on the phone and tap to click, as iPhone Mirroring does. The island shows while it’s on."
    let quality = "Quality"
    let qualityCaption = "The phone may ask for less, never more. Sharp needs a strong Wi-Fi signal."
    let saver = "Saver"
    let balanced = "Balanced"
    let sharp = "Sharp"
    let frameRate = "Frame rate"
    let fps30 = "30 fps"
    let fps60 = "60 fps"
    let display = "Display"
    let mainDisplay = "Main display"
    let askFirst = "Ask before sharing the screen"
    let askFirstCaption = "A question on this Mac each time the phone connects and asks for the screen. Off, the paired phone sees the screen at once, like iPhone Mirroring."
    let showInNotch = "Show in the notch"
    let showInNotchCaption = "While the phone sees the screen, the island says so, so nobody watches unnoticed."
    let idle = "Stop after idle"
    let idleCaption = "The screen stops when the phone sends nothing for this long."
    let never = "Never"
    let unlock = "Unlock from iPhone"
    let unlockCaption = "The Remote tab gets an Unlock button while this Mac is locked. The phone asks for Face ID, then Zenith types Face Unlock’s saved password. Works from anywhere the relay reaches; not at the login window after a restart."
    let unlockNeedsPassword = "Save a password in Face Unlock first: that’s what Zenith types."
    let far = "Away from Wi-Fi"
    let farCaption = "The trackpad and the screen work from anywhere, through your own internet relay on Cloudflare. It passes sealed data it can’t read. The phone asks for Face ID first, and this Mac doesn’t idle to sleep while Pocket is open. With the lid closed it still sleeps, unless Keep Awake is on with its closed-lid mode."
    let farAddress = "Relay address"
    let farAddressPrompt = "https://zenith-pocket-relay.example.workers.dev"
    let farCode = "Access code"
    let farCodePrompt = "The relay’s RELAY_TOKEN"
    let farSave = "Save"
    let farSaved = "Saved"
    let farForget = "Forget"
    let farInvalid = "Use the relay’s https address, and its access code of at least 16 characters."
    let farNotSaved = "Zenith couldn’t save the relay."

    func minutes(_ value: Int) -> String { "\(value) min" }

    /// Every string, for the coverage tests.
    var all: [String] {
        Mirror(reflecting: self).children.compactMap { $0.value as? String }
    }
}

extension ZenithStrings {
    /// English in every language (see the file's note).
    static func pocketRemote(_ language: AppLanguage) -> ZenithPocketRemoteStrings {
        ZenithPocketRemoteStrings()
    }
}

/// What people type to find the section (Indonesian too, as the page's others).
enum PocketRemoteSearch {
    static let aliases = ["remote", "trackpad", "touchpad", "mirroring", "mirror", "screen sharing", "control mac",
                          "kontrol mac", "remote hp", "layar mac di hp", "mouse dari hp", "keyboard dari hp",
                          "away from wifi", "cloudflare", "dari jauh", "remote dari luar", "beda jaringan"]
}
