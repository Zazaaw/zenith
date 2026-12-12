// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// Zenith fork: the catalog drawn as someone's own Mac, for a landing page's
/// videos: `ZENITH_CATALOG_NAME` (the account's full name),
/// `ZENITH_CATALOG_PHOTO` (its picture) and `ZENITH_CATALOG_WALLPAPER` (an
/// image file). Unset, the made-up samples (Alex, the dusk hills) stay.
@MainActor
enum CatalogPersona {
    private static let environment = ProcessInfo.processInfo.environment

    static let fullName = environment["ZENITH_CATALOG_NAME"].flatMap { $0.isEmpty ? nil : $0 }
    static let photo = environment["ZENITH_CATALOG_PHOTO"].flatMap(NSImage.init(contentsOfFile:))
    static let wallpaper = environment["ZENITH_CATALOG_WALLPAPER"].flatMap(NSImage.init(contentsOfFile:))
    /// `ZENITH_CATALOG_LOCALE` (en_ID draws 22.45 and Fri 11 Dec) and
    /// `ZENITH_CATALOG_PREFERENCES`, a plist of the lock screen's own settings.
    static let locale = Locale(identifier: environment["ZENITH_CATALOG_LOCALE"] ?? "en_US")
    static let preferences = environment["ZENITH_CATALOG_PREFERENCES"]
        .flatMap { NSDictionary(contentsOfFile: $0) as? [String: Any] } ?? [:]
    static var isSet: Bool { fullName != nil || photo != nil || wallpaper != nil }
    /// `ZENITH_CATALOG_CLOCK` ("09:41"): today at that minute, for every clock
    /// the persona's screens draw. Unset, they show the time of the render.
    static let clock: Date? = environment["ZENITH_CATALOG_CLOCK"].flatMap { text in
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    static var firstName: String { fullName?.split(separator: " ").first.map(String.init) ?? "Alex" }
    /// The persona's phone, for Pocket and Remote.
    static var iPhone: String { "\(firstName)’s iPhone" }
    static var settingsAccount: SettingsAccountSummary {
        fullName.map { SettingsAccountSummary(name: $0, kind: .admin, computer: "MacBook Pro") } ?? .placeholder
    }
    static var initials: String { fullName.map(ZenithLockScreenInitials.of) ?? "A" }
    /// The menu bar's clock: now, as the lock screen's own clock shows it, for a persona.
    static var menuBarClock: String {
        guard isSet else { return "Mon Nov 23  9:41 AM" }
        let day = DateFormatter(), time = DateFormatter()
        day.locale = locale
        day.setLocalizedDateFormatFromTemplate("EEE d MMM")
        time.locale = locale
        time.timeStyle = .short
        let now = clock ?? Date()
        return day.string(from: now).replacingOccurrences(of: ",", with: "") + "  " + time.string(from: now)
    }
    /// The lock screen's account, under its avatar.
    static var account: ZenithLockScreenAccount {
        ZenithLockScreenAccount(name: fullName ?? "Satu Visual", device: "MacBook Pro", photo: photo)
    }
}

extension CatalogShots {
    /// Whole screens at this Mac's size, to lay the island's motion over:
    /// the desktop (wallpaper and menu bar) and the lock screen without its
    /// island. Only with a persona set (`ONLY=persona`).
    static var persona: [CatalogShot] {
        guard CatalogPersona.isSet else { return [] }
        let screen = notched.screen.size
        return [
            CatalogShot(id: "persona-desktop", kind: .screen) {
                (AnyView(PersonaDesktop(size: screen)), screen)
            },
            CatalogShot(id: "persona-lock", kind: .screen, preferences: CatalogPersona.preferences, setup: {
                CatalogSamples.music()
                ZenithLockScreenPreviewChrome.pinnedClock = CatalogPersona.clock
                ZenithLockScreenPreviewAssets.shared.catalogPose(wallpaper: CatalogSamples.wallpaper,
                                                                 account: CatalogPersona.account)
            }, settle: 1.5) {
                (AnyView(ZenithLockScreenPreview(mode: .minimal, bare: true).environment(\.locale, CatalogPersona.locale)), screen)
            },
        ]
    }
}

/// The desktop as the system draws it: the wallpaper filling the screen,
/// centred, as on the lock screen, under the menu bar.
private struct PersonaDesktop: View {
    let size: CGSize

    var body: some View {
        ZStack(alignment: .top) {
            Image(nsImage: CatalogSamples.wallpaper)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
            CatalogMenuBar(width: size.width, height: CatalogShots.notched.menuBarHeight)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }
}
#endif
