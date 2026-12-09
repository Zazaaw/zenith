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

/// The clock large on the left; the Mac, what it plays, today and Claude on
/// the right. At night (22:00 to 06:00) everything turns a dim red, as
/// StandBy does, and the whole moves a few points each minute so the OLED
/// never holds one picture. A tap shows the close button for a moment.
struct StandByView: View {
    @Environment(PocketModel.self) private var model
    @State private var chrome = false
    @State private var hideChrome: Task<Void, Never>?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let night = Self.isNight(now)
            let tint = night ? K.red : Color.white
            GeometryReader { geometry in
                HStack(alignment: .center, spacing: 28) {
                    clock(now, tint: tint, height: geometry.size.height)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    details(now, tint: tint, night: night)
                        .frame(width: min(320, geometry.size.width * 0.42))
                }
                .padding(.horizontal, 36).padding(.vertical, 24)
                .offset(Self.drift(now))
                .opacity(night ? 0.62 : 1)
                .animation(.easeInOut(duration: 2), value: Self.drift(now))
            }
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
        .contentShape(Rectangle())
        .onTapGesture { showChrome() }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .remoteFullScreen(.landscape)
    }

    // MARK: Parts

    private func clock(_ now: Date, tint: Color, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(now.formatted(date: .omitted, time: .shortened))
                .font(.custom("PlusJakartaSans-ExtraBold", size: min(150, height * 0.5)))
                .tracking(-4)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(K.sans(20, bold: true))
                .foregroundStyle(tint.opacity(0.55))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func details(_ now: Date, tint: Color, night: Bool) -> some View {
        let state = model.state
        VStack(alignment: .leading, spacing: 10) {
            if let question = state?.questions.first {
                line(symbol: "asterisk", title: "Claude needs you", meta: question.project,
                     tint: night ? tint : K.amber)
            }
            if let battery = state?.battery {
                let left = battery.minutesRemaining.map { " · " + PocketPresentation.duration(minutes: $0) + (battery.charging ? " to full" : " left") } ?? ""
                line(symbol: battery.charging ? "battery.100percent.bolt" : "laptopcomputer",
                     title: "\(state?.macName ?? "Mac") \(battery.percent)%", meta: (battery.charging ? "charging" : "on battery") + left,
                     tint: tint)
            } else {
                line(symbol: "laptopcomputer", title: state?.macName ?? model.pairing?.macName ?? "Mac",
                     meta: model.freshness(now: now).isReachable ? "connected" : "not heard from lately", tint: tint)
            }
            if let playing = state?.nowPlaying, playing.playing {
                HStack(spacing: 12) {
                    Group {
                        if let artwork = model.mac.artwork {
                            Image(uiImage: artwork).resizable().scaledToFill()
                        } else {
                            Image(systemName: "music.note").font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity, maxHeight: .infinity).background(tint.opacity(0.12))
                        }
                    }
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .saturation(night ? 0 : 1)
                    .colorMultiply(night ? K.red : .white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playing.title).font(K.sans(16, bold: true)).lineLimit(1)
                        Text(playing.artist).font(K.sans(13)).foregroundStyle(tint.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(tint)
            }
            if let coding = state?.coding, coding.seconds > 0 {
                line(symbol: "chevron.left.forwardslash.chevron.right", title: PocketPresentation.duration(seconds: TimeInterval(coding.seconds)),
                     meta: "coding today" + (coding.topLanguage.map { " · \($0)" } ?? ""), tint: tint)
            }
            if let prayer = state?.nextPrayer, prayer.at > now {
                line(symbol: "moon.stars", title: "\(prayer.name) \(prayer.at.formatted(date: .omitted, time: .shortened))",
                     meta: "in " + PocketPresentation.duration(seconds: prayer.at.timeIntervalSince(now)), tint: tint)
            }
        }
    }

    private func line(symbol: String, title: String, meta: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(K.sans(16, bold: true)).lineLimit(1)
                Text(meta).font(K.mono(11)).foregroundStyle(tint.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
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
                    Toggle("Open when charging on its side", isOn: $auto).labelsHidden().tint(K.fg)
                }
                Row(symbol: "clock", title: "Open StandBy now", meta: "the clock and your Mac, full screen", divider: false) {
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
            Text("At night the screen turns a dim red. Tap it to show the close button.")
                .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}
