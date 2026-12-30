// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreMotion
import PocketKit
import SwiftUI

/// Puts the ring page over everything, sheets and full screens included.
@MainActor
enum AlarmStage {
    private static weak var page: UIViewController?

    static func show(_ cover: AlarmStore.Cover?) {
        guard let cover else { page?.presentingViewController?.dismiss(animated: true); page = nil; return }
        // Trying it when it rings for real: the real one takes over.
        if let page { page.presentingViewController?.dismiss(animated: false); self.page = nil }
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, var top = window.rootViewController else {
            Task { try? await Task.sleep(for: .seconds(0.3)); if AlarmStore.shared.cover == cover { show(cover) } }
            return
        }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let next = UIHostingController(rootView: AlarmCover(trying: cover == .trying) { AlarmStore.shared.cover = nil })
        next.modalPresentationStyle = .fullScreen; next.modalTransitionStyle = .crossDissolve
        next.overrideUserInterfaceStyle = window.traitCollection.userInterfaceStyle
        page = next
        top.present(next, animated: true)
    }
}

/// The alarm itself: ringing, quiet for a moment, the proof, and good morning.
struct AlarmCover: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Only trying: nothing is kept and nothing rings.
    let trying: Bool
    let dismiss: () -> Void

    private enum Step: Equatable { case ring, quiet, proof, morning }
    @State private var store = AlarmStore.shared
    @State private var step = Step.ring
    @State private var rings = 1
    @State private var left = 120
    @State private var mission = PocketAlarm.Mission.meter
    @State private var morning: PocketAlarm.Morning?
    @State private var reading: String?
    @State private var shaking = false

    typealias Words = PocketAlarmPresentation
    private var dark: Bool { step == .ring || step == .quiet }

    var body: some View {
        ZStack {
            (dark ? Color(red: 0.055, green: 0.06, blue: 0.068) : K.bg).ignoresSafeArea()
            switch step {
            case .ring: ring.transition(.opacity)
            case .quiet: quiet.transition(.opacity)
            case .proof: AlarmProof(mission: mission, trying: trying, instead: { mission = .walk }, done: proved).transition(.opacity)
            case .morning: hello.transition(.opacity)
            }
        }
        .foregroundStyle(dark ? .white : K.fg)
        .animation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.4)), value: step)
        .overlay(alignment: .topTrailing) {
            // For real there's no way out but the proof.
            if trying, step != .morning { Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(dark ? .white : K.fg).frame(width: 44, height: 44).background(dark ? .white.opacity(0.14) : K.track, in: Circle()) }.pressable().padding(16).accessibilityLabel("Close") }
        }
        .statusBarHidden(dark).persistentSystemOverlays(dark ? .hidden : .automatic)
        .interactiveDismissDisabled()
        .task { mission = store.alarm.mission; if !trying { rings = store.alarm.ring(at: Date()) }; UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.alarm)) { ask in
            switch ask.object as? String {
            case "again": rings = 3; step = .ring
            case "quiet": step = .quiet
            case "meter", "walk", "sinkproof": mission = ask.object as? String == "walk" ? .walk : ask.object as? String == "meter" ? .meter : .sink; step = .proof
            case "morning": morning = .init(due: Date(), up: Date(), rings: 1); reading = "31.20 kWh"; step = .morning
            default: break
            }
        }
        #endif
    }

    // MARK: Ringing

    private var ring: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 110)
            VStack(spacing: 6) {
                Text(Date(), format: Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.wide).day().month(.wide)).font(K.sans(17)).foregroundStyle(.white.opacity(0.75))
                Text(trying ? Words.hour((store.alarm.minute + (rings - 1) * PocketAlarm.gap) % 1440) : Words.hour(Date())).font(K.sans(84, bold: true)).tracking(-4).monospacedDigit().rotationEffect(.degrees(shaking ? 1.4 : -1.4))
                Text(Words.ringing(store.alarm, ring: rings)).font(K.sans(17)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 250)
            }
            .background { if !reduceMotion { ForEach(0..<3, id: \.self) { AlarmRipple(delay: Double($0) * 0.9) } } }
            Spacer()
            HStack(spacing: 8) {
                wide("Quiet, 2 min", light: false) { hush() }
                wide("I'm up", symbol: mission.symbol, light: true) { setOut() }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 14)
        .task {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.11).repeatForever(autoreverses: true)) { shaking = true }
        }
        .task { while !Task.isCancelled { Haptics.warning(); try? await Task.sleep(for: .seconds(1.1)) } }
        .onDisappear { shaking = false }
    }

    private var quiet: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 110)
            VStack(spacing: 6) {
                Text("It rings again in").font(K.sans(17)).foregroundStyle(.white.opacity(0.75))
                Text(verbatim: String(format: "%d:%02d", left / 60, left % 60)).font(K.sans(84, bold: true)).tracking(-4).monospacedDigit()
                Text("Sleeping through it doesn't count.").font(K.sans(17)).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            wide("I'm up", symbol: mission.symbol, light: true) { setOut() }
        }
        .padding(.horizontal, 16).padding(.bottom, 14)
        .task {
            // Trying, two minutes pass in a moment.
            let until = trying ? nil : store.alarm.plan(at: Date()).first
            left = until.map { max(1, Int($0.timeIntervalSinceNow)) } ?? 120
            while left > 0 {
                try? await Task.sleep(for: until == nil ? .milliseconds(90) : .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 0.08)) { left = until.map { max(0, Int($0.timeIntervalSinceNow.rounded())) } ?? max(0, left - 3) }
            }
            rings += 1
            step = .ring
        }
    }

    private func hush() { Haptics.soft(); if !trying { Task { await store.quiet() } }; step = .quiet }
    private func setOut() { Haptics.press(); if !trying { Task { await store.setOut() } }; step = .proof }

    private func proved(_ found: String?) {
        Haptics.success()
        reading = found
        Task {
            if trying { morning = .init(due: Date(), up: Date(), rings: rings) } else { morning = await store.up() }
            step = .morning
        }
    }

    // MARK: Good morning

    private var hello: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 150)
            Image(systemName: "sun.horizon.fill").font(.system(size: 72, weight: .medium)).symbolRenderingMode(.hierarchical).foregroundStyle(K.amber).symbolEffect(.bounce, options: .nonRepeating, value: step).blurFade(index: 0)
            Text("Good morning.").font(K.sans(34, bold: true)).tracking(-1.2).padding(.top, 26).blurFade(index: 1)
            Text(morning.map(Words.morning) ?? "You're up.").font(K.sans(17)).foregroundStyle(K.muted).padding(.top, 8).blurFade(index: 1)
            HStack(spacing: 0) {
                fact("Up at", Words.hour(morning?.up ?? Date()))
                if let reading { fact("On the meter", reading) } else { let row = max(1, store.alarm.streak()); fact("In a row", row == 1 ? "1 morning" : "\(row) mornings") }
            }
            .padding(.vertical, 20).background(K.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(K.border, lineWidth: 1)).padding(.top, 34).blurFade(index: 2)
            Spacer()
            Button { dismiss() } label: { HStack(spacing: 8) { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)); Text("Start the day").font(K.sans(15, bold: true)) }.modifier(WideCapsule(primary: true)) }.pressable().blurFade(index: 3)
        }
        .padding(.horizontal, 16).padding(.bottom, 14)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) { Text(label).font(K.sans(14)).foregroundStyle(K.muted); Text(value).font(K.sans(22, bold: true)).tracking(-0.5).monospacedDigit() }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func wide(_ title: String, symbol: String? = nil, light: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)) }; Text(title).font(K.sans(16, bold: true)) }
                .foregroundStyle(light ? .black : .white).frame(maxWidth: .infinity).frame(height: 56).background(light ? .white : .white.opacity(0.18), in: Capsule()).contentShape(Capsule())
        }
        .pressable()
    }
}

/// A ring going out from the time.
private struct AlarmRipple: View {
    let delay: Double
    @State private var out = false
    var body: some View {
        Circle().stroke(K.amber.opacity(out ? 0 : 0.8), lineWidth: 2).frame(width: 270, height: 270).scaleEffect(out ? 1.5 : 0.6)
            .onAppear { withAnimation(.easeOut(duration: 2.7).repeatForever(autoreverses: false).delay(delay)) { out = true } }.accessibilityHidden(true)
    }
}

/// What it takes: the camera on the meter or the sink, or forty steps.
private struct AlarmProof: View {
    let mission: PocketAlarm.Mission
    let trying: Bool
    let instead: () -> Void
    let done: (String?) -> Void
    @State private var steps = 0
    @State private var found = false
    @State private var line = "Hold it steady."
    @State private var stuck = false
    @State private var denied = false
    @State private var light = false
    @State private var meter: MeterCamera?
    @State private var spot: SpotCamera?
    @State private var pedometer: CMPedometer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Text(PocketAlarmPresentation.words(mission).find).font(K.sans(22, bold: true)).tracking(-0.5).padding(.top, 24)
            if mission == .walk { walk } else { camera }
            Spacer(minLength: 0)
            if stuck || denied, mission != .walk { Button { instead() } label: { Text("Walk \(PocketAlarm.steps) steps instead").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: false)) }.pressable().transition(.opacity) }
        }
        .padding(.horizontal, 16).padding(.bottom, 14)
        .task(id: mission) { await begin() }
        .onDisappear(perform: end)
    }

    private var walk: some View {
        VStack(spacing: 0) {
            Text(verbatim: "\(min(steps, PocketAlarm.steps))").font(K.sans(108, bold: true)).tracking(-5).monospacedDigit().padding(.top, 70)
            Text(denied ? "Allow Motion for Pocket in Settings to count them." : "of \(PocketAlarm.steps) steps").font(K.sans(17)).foregroundStyle(K.muted).multilineTextAlignment(.center)
            LazyVGrid(columns: Array(repeating: .init(.flexible(), spacing: 8), count: 10), spacing: 14) {
                ForEach(0..<PocketAlarm.steps, id: \.self) { step in Capsule().fill(step < steps ? K.leafDeep : K.track).frame(width: 9, height: 20).rotationEffect(.degrees(step % 2 == 0 ? -8 : 8)).offset(y: step % 2 == 0 ? 0 : 6) }
            }
            .padding(.top, 50).padding(.horizontal, 12).accessibilityHidden(true)
        }
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: steps)
    }

    private var camera: some View {
        VStack(spacing: 14) {
            ZStack {
                Color(red: 0.13, green: 0.15, blue: 0.17)
                if let session = meter?.session ?? spot?.session { MeterPreview(session: session) }
                if denied { Text("Pocket can't use the camera.").font(K.sans(15, bold: true)).foregroundStyle(.white) } else { MeterFrame(found: found, looking: !found).padding(26) }
            }
            .frame(height: 430).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if !denied, mission == .sink { Button { light.toggle(); spot?.light(on: light) } label: { Image(systemName: light ? "flashlight.on.fill" : "flashlight.off.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }.pressable().padding(12).accessibilityLabel(light ? "Light off" : "Light on") }
            }
            Text(line).font(K.sans(16)).foregroundStyle(K.muted).contentTransition(.opacity).multilineTextAlignment(.center)
        }
        .padding(.top, 18).animation(Motion.respecting(reduceMotion, Motion.quick), value: line)
    }

    private func begin() async {
        end()
        found = false; stuck = false; denied = false; line = "Hold it steady."
        if PocketDemo.isOn {
            if mission == .walk { while steps < 40 { try? await Task.sleep(for: .milliseconds(70)); if Task.isCancelled { return }; steps += 1 } } else { try? await Task.sleep(for: .seconds(2.2)); if Task.isCancelled { return } }
            await finish(mission == .meter ? "31.20 kWh" : nil)
            return
        }
        if mission == .walk {
            guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() != .denied else { denied = true; return }
            let pedometer = CMPedometer()
            self.pedometer = pedometer
            pedometer.startUpdates(from: Date()) { @Sendable data, _ in
                guard let count = data?.numberOfSteps.intValue else { return }
                Task { @MainActor in
                    guard !found else { return }
                    steps = count
                    if count >= PocketAlarm.steps { await finish(nil) }
                }
            }
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else { denied = true; return }
        guard !Task.isCancelled else { return }
        if mission == .meter {
            let camera = MeterCamera { outcome in
                guard !found, case .success(let seen) = outcome else { return }
                if !trying { _ = PowerStore.shared.keep(seen.reading.screen, seen.reading.value, at: seen.at) }
                Task { await finish(seen.reading.screen == .left ? "\(seen.reading.text) kWh" : nil) }
            }
            meter = camera; camera.start()
        } else {
            let camera = SpotCamera(spot: AlarmStore.shared.sink) { _ in guard !found else { return }; Task { await finish(nil) } }
            spot = camera; camera.start()
        }
        try? await Task.sleep(for: .seconds(25))
        guard !Task.isCancelled, !found else { return }
        line = mission == .meter ? "Closer, with the numbers inside the corners." : "Stand where you stood the first time."
        withAnimation(Motion.quick) { stuck = true }
    }

    private func finish(_ reading: String?) async {
        found = true
        line = mission == .meter ? "Got it." : "Same place. Good."
        Haptics.success()
        try? await Task.sleep(for: .seconds(0.9))
        done(reading)
    }

    private func end() { meter?.stop(); spot?.stop(); pedometer?.stopUpdates(); meter = nil; spot = nil; pedometer = nil }
}

/// Shows it the sink once.
struct SinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    let keep: (Data) -> Void
    @State private var camera: SpotCamera?
    @State private var denied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "Show it your sink") { dismiss() }
            Text("Stand where you'll stand in the morning. It keeps how the place looks as numbers, not the photo.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            ZStack {
                Color(red: 0.13, green: 0.15, blue: 0.17)
                if let camera { MeterPreview(session: camera.session) }
                if denied { Text("Pocket can't use the camera.").font(K.sans(15, bold: true)).foregroundStyle(.white) } else { MeterFrame(found: false, looking: false).padding(26) }
            }
            .frame(height: 400).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).padding(.top, 16)
            Button { camera?.take() } label: { HStack(spacing: 8) { Image(systemName: "camera").font(.system(size: 15, weight: .semibold)); Text("This is it").font(K.sans(15, bold: true)) }.modifier(WideCapsule(primary: true)) }.pressable().disabled(camera == nil).padding(.top, 14)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .task {
            guard !PocketDemo.isOn else { return }
            guard await AVCaptureDevice.requestAccess(for: .video) else { denied = true; return }
            let camera = SpotCamera(spot: nil) { data in guard let data else { return }; Haptics.success(); keep(data); dismiss() }
            self.camera = camera; camera.start()
        }
        .onDisappear { camera?.stop() }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
