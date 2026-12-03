// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// Zenith fork: the Settings kit's pages (`ONLY=kit…`), in Dark and Light
/// Mode: the two reference pages (Mechakey, a feature page with its hero;
/// General, a system page) and pages left as they were, which take the new
/// look through the restyled cards, rows, headers and previews. The art
/// stands still (an offscreen window counts as covered), so every shot shows
/// the kit's still frame.
@MainActor
extension CatalogShots {
    static var kit: [CatalogShot] {
        let pages: [(String, SettingsPage, [String: Any], CGFloat)] = [
            ("mechakey", .mechakey, [MechakeyDefaults.enabled: true], 1180),
            ("mechakey-open", .mechakey, [MechakeyDefaults.enabled: true,
                                          ZenithMoreOptionsRule.key("mechakey"): true], 1180),
            ("general", .general, [:], 1080),
            ("translate", .translate, [TranslateDefaults.enabled: true], 1300),
            ("shortcuts", .shortcuts, [:], 1000),
            // Zenith fork: the sound and capture pages, and Meetings.
            ("meetings", .meetings, [DefaultsKey.zenithMeetingsEnabled: true], 1200),
            ("volume-mixer", .volumeMixer, [AppFeature.mixer.availabilityKey: true], 1300),
            ("sound-output", .soundOutput, [AppFeature.soundOutputSwitcher.availabilityKey: true,
                                            AppFeature.audioPriority.availabilityKey: true,
                                            DefaultsKey.soundOutputSwitcherEnabled: true], 1300),
            ("music-blocker", .musicBlocker, [AppFeature.musicBlock.availabilityKey: true,
                                              DefaultsKey.musicBlockEnabled: true], 1100),
            ("mic-mute", .micMute, [AppFeature.micMute.availabilityKey: true], 1200),
            ("screenshot", .screenshot, [AppFeature.screenshot.availabilityKey: true], 3100),
            ("screen-recording", .screenRecording, [AppFeature.screenRecorder.availabilityKey: true], 1700),
            ("text-capture", .textCapture, [AppFeature.screenOCR.availabilityKey: true], 1100),
            ("color-picker", .colorPicker, [AppFeature.colorPicker.availabilityKey: true], 1200),
            ("camera-preview", .cameraPreview, [AppFeature.cameraPreview.availabilityKey: true], 1050),
        ] + kitEverydayPages
            + kitWave2Pages // Zenith fork: Orbit wave 2 (CatalogKitShotsWave2)
            + kitPrivacyPages // Zenith fork: the Privacy pages (CatalogKitShotsPrivacy)
            + kitBlurPages // Zenith fork: Privacy Blur (CatalogKitShotsBlur)
            + kitSystemPages // Zenith fork: the System and Apps pages (CatalogKitShotsSystem)
        var shots: [CatalogShot] = []
        for (name, page, preferences, height) in pages {
            for (suffix, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                var shot = settings("kit-\(name)-\(suffix)", page: page, preferences: preferences, settle: 1.5,
                                    height: height)
                shot.appearance = appearance
                shots.append(shot)
            }
        }
        return shots + kitIsland + kitInputWindows + kitAppLockCards // Zenith fork: the Island group (CatalogKitShotsIsland), Input, Windows and quick tools
            + kitPocketExpiry // Zenith fork: Pocket's Expiry section (CatalogPocketExpiryShots)
            + kitAboutCredits // Zenith fork: About's "Made with" list (CatalogKitShotsAbout)
            + kitLidFold // Zenith fork: Lid Fold, its page and the fold (CatalogKitShotsLidFold)
            + kitLocalSend // Zenith fork: LocalSend's page (CatalogLocalSendShots)
    }
}
#endif
