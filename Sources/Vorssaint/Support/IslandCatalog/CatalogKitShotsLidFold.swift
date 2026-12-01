// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// Zenith fork: Lid Fold for `ONLY=kit-lid-fold`: its Settings page in Dark
/// and Light Mode (on, with More options open, and on a Mac without the
/// sensor), and the fold itself drawn by the real renderer over the sample
/// desktop at a few points of the close. The service is quiet in the
/// catalog: it opens no sensor, captures nothing and shows no overlay; the
/// page is posed with a reading instead.
@MainActor
extension CatalogShots {
    static var kitLidFold: [CatalogShot] {
        let poses: [(String, [String: Any], CGFloat, () -> Void)] = [
            ("lid-fold", [LidFoldDefaults.enabled: true, LidFoldDefaults.openAngle: 112.0], 1500, {
                LidFoldService.shared.catalogSample(degree: 116, present: true, status: .waiting)
            }),
            ("lid-fold-open", [LidFoldDefaults.enabled: true, LidFoldDefaults.openAngle: 112.0,
                               LidFoldDefaults.blur: 0.7, ZenithMoreOptionsRule.key("lidFold"): true], 1650, {
                LidFoldService.shared.catalogSample(degree: 78, present: true, status: .folding)
            }),
            ("lid-fold-nosensor", [:], 1400, {
                LidFoldService.shared.catalogSample(degree: nil, present: false, status: .off)
            }),
        ]
        var shots: [CatalogShot] = []
        for (name, preferences, height, pose) in poses {
            for (suffix, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                var shot = settings("kit-\(name)-\(suffix)", page: .lidFold, preferences: preferences, settle: 2,
                                    height: height, setup: pose)
                shot.appearance = appearance
                shots.append(shot)
            }
        }
        // The fold over the sample desktop: open, a third, two thirds, nearly closed.
        let desktop = LidFoldSampleDesktop.draw(width: 1600, height: 1000)
        for progress in [0.0, 0.35, 0.65, 0.9] {
            shots.append(CatalogShot(id: "kit-lid-fold-effect-\(Int(progress * 100))", kind: .screen, settle: 0.3) {
                let still = LidFoldStill.render(desktop, progress: progress, shape: LidFoldLook.standard.shape)
                let size = CGSize(width: 800, height: 500)
                let view = ZStack {
                    Color.black
                    if let still {
                        Image(decorative: still, scale: 2).resizable().frame(width: size.width, height: size.height)
                    } else {
                        Text(verbatim: "Metal unavailable").foregroundStyle(.white)
                    }
                }
                return (AnyView(view), size)
            })
        }
        return shots
    }
}
#endif
