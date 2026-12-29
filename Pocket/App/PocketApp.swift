// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Zenith Pocket: the Mac's battery, Keep Awake, the lock, Claude Code's
/// sessions and the batteries Zenith reads, from the iPhone.
@main
struct PocketApp: App {
    /// Lets Remote's full-screen views turn the app (`RemoteOrientation`).
    @UIApplicationDelegateAdaptor(PocketAppDelegate.self) private var appDelegate
    @State private var model = PocketModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system
    /// The splash plays once per launch, not on every return to the app.
    /// The demo starts in the app itself, as the site's scenes do.
    @State private var splashDone = PocketDemo.isOn

    var body: some Scene {
        WindowGroup {
            ZStack {
                // The app arrives as the splash leaves, so its entrances
                // play in the crossfade instead of under the splash.
                if splashDone {
                    RootView()
                        .transition(.opacity)
                        #if DEBUG
                        .task { await PocketShots.run(model) }
                        #endif
                } else {
                    SplashView {
                        withAnimation(.easeOut(duration: 0.5)) { splashDone = true }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(1)
                }
            }
            .environment(model)
            .preferredColorScheme(theme.scheme)
            // The iPhone Camera app opens Zenith's QR code here, and a
            // widget its tab.
            .onOpenURL { url in
                if let tab = PocketModel.Tab(route: url) {
                    model.showingSettings = false
                    if case .module(let module) = tab { model.open(module) } else { model.tab = tab }
                } else if url.scheme == PocketPairing.urlScheme, let page = url.host().flatMap(PocketAlert.Route.init) {
                    model.go(to: page)
                } else if !model.open(url) { model.show("That isn't a Zenith pairing code.", ok: false) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.becameActive()
                StandByWatch.shared.activate()
            case .background:
                model.movedToBackground()
                StandByWatch.shared.deactivate()
            default: break
            }
        }
        .backgroundTask(.appRefresh(BackgroundReport.identifier)) {
            await BackgroundReport.run()
        }
    }
}
