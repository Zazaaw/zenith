// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import SwiftUI

/// Zenith fork: About's "Made with" list on its own, Dark and Light, for
/// `ONLY=kit-about-credits` (it sits below the fold of the About page shot).
@MainActor
extension CatalogShots {
    static var kitAboutCredits: [CatalogShot] {
        [("dark", false), ("light", true)].map { suffix, light in
            CatalogShot(id: "kit-about-credits-\(suffix)", kind: .screen, settle: 0.3) {
                let size = CGSize(width: 680, height: 760)
                let view = ZStack(alignment: .topLeading) {
                    (light ? Color(white: 0.96) : Color(white: 0.12))
                    ZenithAboutCredits()
                        .frame(width: 620)
                        .padding(30)
                }
                .environment(\.colorScheme, light ? .light : .dark)
                return (AnyView(view), size)
            }
        }
    }
}
#endif
