// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UIKit

// MARK: - Turning the app

/// Pocket stands upright everywhere but Remote's full-screen views: the
/// screen turns the app to landscape (so the picture fills the phone and
/// the iOS keyboard comes up along the long side), the trackpad follows
/// the phone. Asked of the app delegate, which iOS consults.
@MainActor
enum RemoteOrientation {
    private(set) static var allowed: UIInterfaceOrientationMask = .portrait

    static func allow(_ mask: UIInterfaceOrientationMask) {
        guard mask != allowed else { return }
        allowed = mask
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        for window in scene.windows {
            var controller = window.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
    }
}

final class PocketAppDelegate: NSObject, UIApplicationDelegate {
    /// iOS may have started Pocket in the background for the Mac's signal.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PocketNotices.shared.setUp()
        PocketFollow.shared.sync()
        WakeListener.shared.start(PairingStore.load())
        PlacesStore.shared.start()
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        RemoteOrientation.allowed
    }
}

extension View {
    /// A Remote full-screen view: the app may turn as `orientations` says
    /// and the phone doesn't lock itself while it shows; both go back when
    /// it leaves.
    func remoteFullScreen(_ orientations: UIInterfaceOrientationMask) -> some View {
        onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            RemoteOrientation.allow(orientations)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            RemoteOrientation.allow(.portrait)
        }
    }
}

// MARK: - Over the picture

/// A round Liquid Glass button over the picture or the trackpad.
struct GlassIcon: View {
    let symbol: String
    let label: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? K.inverse : K.fg)
                .frame(width: 40, height: 40)
                .background { if on { Circle().fill(K.fg) } }
                .glassEffect(.regular.interactive(), in: Circle())
                .contentShape(Circle())
                .animation(Motion.quick, value: on)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The trackpad, full screen

/// The trackpad filling the phone, whichever way it's held, with the side
/// columns beside it in landscape (and upright, if asked for).
struct TrackpadFullView: View {
    let session: RemoteSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RemotePrefs.railsPortrait) private var railsPortrait = false

    var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            let rails = landscape || railsPortrait
            let railWidth: CGFloat = landscape ? 92 : 62
            HStack(spacing: landscape ? 10 : 6) {
                if rails {
                    RemoteRail(session: session, side: .left).frame(width: railWidth)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                TrackpadPanel(session: session, inFullScreen: true)
                    .overlay(alignment: .topTrailing) { chrome(landscape: landscape) }
                if rails {
                    RemoteRail(session: session, side: .right).frame(width: railWidth)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, landscape ? 4 : 12).padding(.vertical, 8)
            .animation(Motion.spring, value: rails)
        }
        .background(K.bg.ignoresSafeArea())
        .remoteDictation(session)
        .ignoresSafeArea(.keyboard)
        .persistentSystemOverlays(.hidden)
        .remoteFullScreen(.allButUpsideDown)
    }

    private func chrome(landscape: Bool) -> some View {
        HStack(spacing: 8) {
            if !landscape {
                GlassIcon(symbol: "sidebar.squares.leading", label: railsPortrait ? "Hide side controls" : "Show side controls",
                          on: railsPortrait) { railsPortrait.toggle() }
            }
            GlassIcon(symbol: "keyboard", label: session.keyboardUp ? "Hide keyboard" : "Show keyboard", on: session.keyboardUp) {
                session.showKeyboard(!session.keyboardUp)
            }
            .disabled(!session.isReady)
            GlassIcon(symbol: "arrow.down.right.and.arrow.up.left", label: "Leave full screen") { close() }
        }
        .padding(10)
    }

    private func close() {
        RemoteOrientation.allow(.portrait)
        dismiss()
    }
}
