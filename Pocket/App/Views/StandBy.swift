// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreMotion
import Observation
import PocketKit
import SwiftUI
import UIKit

// MARK: - When it shows

/// Pocket's StandBy: while Pocket is open and the phone is charging on its
/// side, the Mac at a glance in landscape, the screen kept on. It goes away
/// when the phone is unplugged or stood upright, unless it was opened by
/// hand. Closed by hand, it waits for the phone to be unplugged or turned
/// before it comes back on its own. The side is read from gravity (not the
/// interface, which stays upright), only while charging and in the open app.
@MainActor
@Observable
final class StandByWatch {
    static let shared = StandByWatch()
    static let autoKey = "pocket.standby.auto"

    private(set) var showing = false
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var charging = false
    @ObservationIgnored private var sideways = false
    @ObservationIgnored private var sidewaysSince: Date?
    @ObservationIgnored private var uprightSince: Date?
    @ObservationIgnored private var openedByHand = false
    /// Closed by hand while still charging on its side.
    @ObservationIgnored private var held = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {}

    private var auto: Bool { UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true }

    /// The app came to the front.
    func activate() {
        active = true
        if PocketDemo.standBy {
            showing = true
            return
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UIDevice.batteryStateDidChangeNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.batteryChanged() }
            }
        }
        batteryChanged()
    }

    /// The app left the front: stop reading gravity.
    func deactivate() {
        active = false
        motion.stopDeviceMotionUpdates()
        sideways = false
        sidewaysSince = nil
    }

    func open() {
        openedByHand = true
        held = false
        withAnimation(Motion.reveal) { showing = true }
    }

    func close() {
        if charging && sideways { held = true }
        openedByHand = false
        withAnimation(Motion.reveal) { showing = false }
    }

    private func batteryChanged() {
        let state = UIDevice.current.batteryState
        charging = state == .charging || state == .full
        if !charging { held = false }
        if active && charging && auto {
            startMotion()
        } else {
            motion.stopDeviceMotionUpdates()
            sideways = false
        }
        decide()
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.25
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            MainActor.assumeIsolated { self?.gravity(x: gravity.x, z: gravity.z) }
        }
    }

    /// On its long side and standing (not lying flat), held for a moment.
    private func gravity(x: Double, z: Double) {
        let now = Date()
        if abs(x) > 0.75 && abs(z) < 0.6 {
            uprightSince = nil
            let since = sidewaysSince ?? now
            sidewaysSince = since
            if !sideways, now.timeIntervalSince(since) >= 1 { sideways = true; decide() }
        } else {
            sidewaysSince = nil
            let since = uprightSince ?? now
            uprightSince = since
            if sideways, now.timeIntervalSince(since) >= 1.5 {
                sideways = false
                held = false
                decide()
            }
        }
    }

    private func decide() {
        let due = active && auto && charging && sideways && !held
        if due && !showing {
            openedByHand = false
            withAnimation(Motion.reveal) { showing = true }
        } else if !due && showing && !openedByHand {
            withAnimation(Motion.reveal) { showing = false }
        }
    }
}

// MARK: - The screen

/// StandBy's pages, one above the other: swipe up or down between them
/// (PocketStandBy says which have something to show). It opens on the page
/// last swiped to; when Claude asks something or music starts it moves to
/// Focus or Now Playing, and goes back once that has passed. At night
/// (22:00 to 06:00) every page turns a dim red, as StandBy does, and each
/// moves a few points a minute so the OLED never holds one picture. A tap
/// shows the close button for a moment.
struct StandByView: View {
    static let pageKey = "pocket.standby.page"

    @Environment(PocketModel.self) private var model
    @AppStorage(StandByView.pageKey) private var chosen = PocketStandByPage.clock.rawValue
    @State private var position: PocketStandByPage?
    /// Where news moved it, until it goes back or is swiped away.
    @State private var jumpedTo: PocketStandByPage?
    @State private var steeredAt: Date?
    @State private var goingBack: Task<Void, Never>?
    @State private var chrome = false
    @State private var hideChrome: Task<Void, Never>?

    var body: some View {
        let pages = PocketStandBy.pages(model.state, batteries: model.batteryItems.count)
        TimelineView(.everyMinute) { context in
            let now = context.date
            let night = Self.isNight(PocketDemo.shown(now))
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(pages) { page in
                        StandByPageView(page: page, now: now)
                            .offset(Self.drift(now))
                            .animation(.easeInOut(duration: 2), value: Self.drift(now))
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(page)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            // A page is the whole height: inside the home indicator's inset
            // the next one would show under this one.
            .ignoresSafeArea(.container, edges: .vertical)
            .overlay(alignment: .trailing) { dots(pages) }
            .modifier(NightTint(on: night))
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if chrome {
                Button { StandByWatch.shared.close() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.white.opacity(0.14), in: Circle())
                }
                .padding(20)
                .accessibilityLabel("Close StandBy")
                .transition(.opacity)
            }
        }
        .onTapGesture { showChrome() }
        .onAppear {
            steeredAt = Date()
            position = PocketStandBy.start(chosen: chosen, pages: pages)
            model.mac.showArtwork(model.state?.nowPlaying?.artworkHash, model: model)
        }
        .onDisappear { goingBack?.cancel() }
        .onChange(of: model.state) { old, new in stateChanged(from: old, to: new) }
        .onChange(of: model.state?.nowPlaying?.artworkHash) { _, hash in model.mac.showArtwork(hash, model: model) }
        .onChange(of: pages) { _, pages in
            guard let position, !pages.contains(position) else { return }
            steer(to: jumpedTo.flatMap { pages.contains($0) ? $0 : nil } ?? PocketStandBy.start(chosen: chosen, pages: pages))
        }
        .onChange(of: position) { _, page in swiped(to: page) }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .remoteFullScreen(.landscape)
    }

    private func dots(_ pages: [PocketStandByPage]) -> some View {
        VStack(spacing: 5) {
            ForEach(pages) { page in
                Capsule().fill(.white.opacity(page == position ? 0.85 : 0.25))
                    .frame(width: 5, height: page == position ? 14 : 5)
            }
        }
        .animation(Motion.spring, value: position)
        .padding(.trailing, 14)
        .accessibilityHidden(true)
    }

    // MARK: Moving between pages

    /// News may move it; once what moved it has passed, it goes back after a while.
    private func stateChanged(from old: PocketMacState?, to new: PocketMacState?) {
        if let page = PocketStandBy.jump(from: old, to: new) {
            goingBack?.cancel()
            goingBack = nil
            if page != position {
                jumpedTo = page
                steer(to: page)
            }
            return
        }
        guard let jumped = jumpedTo else { return }
        guard PocketStandBy.settled(jumped, state: new) else {
            goingBack?.cancel()
            goingBack = nil
            return
        }
        guard goingBack == nil else { return }
        goingBack = Task {
            try? await Task.sleep(for: .seconds(PocketStandBy.settleDelay))
            guard !Task.isCancelled else { return }
            goingBack = nil
            guard jumpedTo == jumped, PocketStandBy.settled(jumped, state: model.state) else { return }
            jumpedTo = nil
            steer(to: PocketStandBy.start(chosen: chosen,
                                          pages: PocketStandBy.pages(model.state, batteries: model.batteryItems.count)))
        }
    }

    private func steer(to page: PocketStandByPage) {
        steeredAt = Date()
        withAnimation(Motion.reveal) { position = page }
    }

    /// A swipe by hand chooses the page, and ends any move news made.
    private func swiped(to page: PocketStandByPage?) {
        guard let page else { return }
        if let steeredAt, Date().timeIntervalSince(steeredAt) < 1.2 { return }
        Haptics.select()
        chosen = page.rawValue
        jumpedTo = nil
        goingBack?.cancel()
        goingBack = nil
    }

    private func showChrome() {
        withAnimation(Motion.quick) { chrome = true }
        hideChrome?.cancel()
        hideChrome = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { chrome = false }
        }
    }

    // MARK: Rules

    static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 22 || hour < 6
    }

    /// A few points each minute, in a slow loop, against burn-in.
    static func drift(_ date: Date, calendar: Calendar = .current) -> CGSize {
        let minute = calendar.component(.minute, from: date)
        let steps: [CGSize] = [.zero, CGSize(width: 6, height: -4), CGSize(width: -5, height: 5),
                               CGSize(width: 4, height: 6), CGSize(width: -6, height: -3)]
        return steps[minute % steps.count]
    }
}

/// Night: every colour turned to a dim red, as StandBy does.
private struct NightTint: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .grayscale(on ? 1 : 0)
            .colorMultiply(on ? Color(red: 0.95, green: 0.16, blue: 0.12) : .white)
            .opacity(on ? 0.6 : 1)
            .animation(.easeInOut(duration: 1.5), value: on)
    }
}

// MARK: - Settings

/// Settings → StandBy: whether it opens by itself, and a way in by hand.
struct StandBySettingsSection: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(StandByWatch.autoKey) private var auto = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "StandBy").padding(.top, 22)
            Rows {
                Row(symbol: "powerplug", title: "Open when charging on its side", meta: "while Pocket is open") {
                    Toggle("Open when charging on its side", isOn: $auto).labelsHidden().tint(K.emerald)
                }
                Row(symbol: "clock", title: "Open StandBy now", meta: "seven pages, full screen", divider: false) {
                    Button("Open") {
                        dismiss()
                        Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            StandByWatch.shared.open()
                        }
                    }
                    .font(K.sans(14, bold: true))
                }
            }
            Text("Swipe up or down for the clock, music, your Mac, focus, prayer and batteries. At night it turns a dim red. Tap it to show the close button.")
                .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}
