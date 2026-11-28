// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import AppKit
import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

/// Zenith fork: the Privacy pages on the Settings kit (App Lock), for
/// `ONLY=kit…` beside the kit's own pages (CatalogKitShots). Turning App Lock
/// on in the catalog's own defaults starts nothing: the catalog runs quiet,
/// so no workspace observer, shield or prompt.
@MainActor
extension CatalogShots {
    static var kitPrivacyPages: [(String, SettingsPage, [String: Any], CGFloat)] {
        [
            ("app-lock", .appLock, [AppLockDefaults.enabled: true,
                                    AppLockDefaults.apps: ["com.apple.Notes", "com.apple.MobileSMS", "com.apple.Photos"]],
             1500),
        ]
    }

    /// The shield's card in its states, over a sample window, Dark and Light.
    static var kitAppLockCards: [CatalogShot] {
        let states: [(String, (AppLockShieldModel) -> Void)] = [
            ("touch", { _ in }),
            ("face", { $0.face = .scanning; $0.note = .lookingForFace }),
            ("face-missed", { $0.face = .missed; $0.note = .faceMissed }),
            ("wrong", { $0.note = .wrongPassword; $0.password = "" }),
            ("typing", { $0.password = "hunter2" }),
            ("unlocked", { $0.unlocked = true }),
        ]
        var shots: [CatalogShot] = []
        for (name, pose) in states {
            for (suffix, light) in [("dark", false), ("light", true)] {
                shots.append(CatalogShot(id: "kit-applock-card-\(name)-\(suffix)", kind: .screen, settle: 0.6) {
                    let model = AppLockShieldModel(name: "WhatsApp", icon: NSWorkspace.shared.icon(for: .applicationBundle))
                    model.stills = true
                    model.touch = .ready
                    model.touchView = LAAuthenticationView(context: LAContext(), controlSize: .mini)
                    pose(model)
                    let size = CGSize(width: 520, height: 600)
                    let view = ZStack {
                        LinearGradient(colors: light ? [Color(white: 0.93), Color(white: 0.82)] : [Color(white: 0.18), Color(white: 0.08)],
                                       startPoint: .top, endPoint: .bottom)
                        AppLockShieldCard(model: model, text: ZenithStrings.appLock(.enUS))
                    }
                    .environment(\.colorScheme, light ? .light : .dark)
                    return (AnyView(view), size)
                })
            }
        }
        return shots
    }
}
#endif
