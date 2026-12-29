// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Renew: how long the apps signed for 7 days have left, over a week, and
/// having the Mac sign and install them again. While it does, the week gives
/// way to its steps. Pocket goes last: installing it closes this page.
struct RenewView: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    /// What the steps show: from the Mac's job, its failure, or a request on its way.
    private struct Run: Equatable {
        var apps: [String]
        var current: String?
        var phase: PocketRenew.Phase?
        var trouble: Trouble?
        enum Trouble: Equatable { case unanswered, stopped(PocketRenew.Reason) }
    }

    private var run: Run? {
        let renew = model.state?.renew
        if let job = PocketRenewPresentation.job(renew, now: now) { return Run(apps: job.apps, current: job.current, phase: job.phase) }
        if let ask = model.renewAsk { return Run(apps: ask.apps, trouble: ask.unanswered ? .unanswered : nil) }
        return PocketRenewPresentation.failure(renew, now: now).map {
            Run(apps: $0.apps, current: $0.app, phase: $0.reason == .locked ? .installing : .signing, trouble: .stopped($0.reason))
        }
    }

    var body: some View {
        let renew = model.state?.renew, run = run
        let working = run != nil && run?.trouble == nil
        let sentence = {
            var sentence = PocketRenewPresentation.sentence(renew, now: now)
            // "5 days" stays on one line.
            sentence.value = sentence.value.replacingOccurrences(of: " ", with: "\u{00A0}")
            return sentence
        }()
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Renew", badge: nil, sentence: sentence, onSettings: { model.showingSettings = true },
                 accent: sentence.tone == .good ? K.leaf : nil)
            if let renew, !renew.apps.isEmpty {
                VStack(spacing: 16) {
                    if let trouble = run?.trouble { TroubleCard(reason: { if case .stopped(let reason) = trouble { reason } else { nil } }()).transition(.blurReplace) }
                    if let run {
                        StepsCard(steps: PocketRenewPresentation.steps(run.apps, names: names(renew), current: run.current, phase: run.phase, stopped: run.trouble != nil))
                            .transition(.blurReplace)
                    } else {
                        WeekCard(apps: renew.apps, now: now).transition(.blurReplace)
                    }
                    let due = PocketRenewPresentation.due(renew, now: now)
                    if !working, !due.isEmpty {
                        Button { model.renew(retry(run, renew) ?? due) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 15, weight: .bold))
                                Text(run == nil ? PocketRenewPresentation.button(due, of: renew.apps.count) : "Try again").font(K.sans(15, bold: true))
                            }
                            .modifier(WideCapsule(primary: true))
                        }
                        .pressable()
                        .transition(.blurReplace)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 24)
                .blurFade(index: 3)
                apps(renew, working: working)
            }
        }
        .animation(Motion.spring, value: run)
        .animation(Motion.spring, value: renew?.apps)
        .onChange(of: renew?.job) { old, job in
            if job != nil { model.renewAsk = nil }
            else if let old, renew?.failure == nil {
                Haptics.success()
                model.show(old.apps.count > 1 ? "Both apps are renewed." : "\(names(renew)[old.current] ?? "The app") is renewed.", ok: true)
            } else if old != nil { Haptics.failure() }
        }
        // The iPhone locking halfway stops the install, so it stays lit.
        .onChange(of: working, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func names(_ renew: PocketRenew?) -> [String: String] {
        Dictionary((renew?.apps ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Trying again picks up at the app that stopped.
    private func retry(_ run: Run?, _ renew: PocketRenew) -> [PocketRenew.App]? {
        guard let run else { return nil }
        let rest = run.current.flatMap(run.apps.firstIndex).map { Array(run.apps[$0...]) } ?? run.apps
        let apps = rest.compactMap { id in renew.apps.first { $0.id == id } }
        return apps.isEmpty ? nil : apps
    }

    private func apps(_ renew: PocketRenew, working: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Apps").font(K.sans(17, bold: true)).tracking(-0.4)
                Spacer()
                if let last = renew.apps.compactMap(\.installedAt).max() {
                    Text("last signed " + PocketEmoneyPresentation.when(last, now: now)).font(K.mono(11)).foregroundStyle(K.muted)
                }
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(renew.apps.enumerated()), id: \.element.id) { index, app in
                    HStack(spacing: 12) {
                        AppIcon(id: app.id, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(K.sans(16, bold: true)).lineLimit(1)
                            Text(PocketRenewPresentation.left(app, now: now)).font(K.mono(11)).foregroundStyle(K.muted).contentTransition(.numericText())
                        }
                        Spacer(minLength: 8)
                        if PocketRenewPresentation.isFresh(app, now: now) {
                            Label("Renewed", systemImage: "checkmark").font(K.sans(14, bold: true)).foregroundStyle(K.leaf).lineLimit(1).fixedSize()
                                .padding(.horizontal, 14).frame(height: 44).background(K.leafSoft, in: Capsule())
                                .transition(.scale(scale: 0.8).combined(with: .opacity))
                        } else {
                            Button { model.renew([app]) } label: {
                                Text("Renew").font(K.sans(14, bold: true)).padding(.horizontal, 17).frame(height: 44)
                                    .background(K.track, in: Capsule()).contentShape(Capsule()).opacity(working ? 0.4 : 1)
                            }
                            .pressable()
                            .disabled(working)
                            .accessibilityLabel("Renew \(app.name)")
                        }
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 54) } }
                    .blurFade(index: index, base: 0.25)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .surface(radius: 22)
            Text("Keep this iPhone unlocked and on the same Wi-Fi as your Mac. Pocket closes when its turn comes, so it goes last.")
                .font(K.sans(13)).foregroundStyle(K.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4).padding(.top, 2)
        }
        .padding(.horizontal, 20).padding(.top, 26)
    }
}

private struct AppIcon: View {
    let id: String
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Group {
            switch id {
            case PocketRenew.pocket: Image("AppPocket").resizable()
            case "id.satuvisual.celengan": Image("AppCelengan").resizable()
            default: shape.fill(K.track).overlay(Image(systemName: "app.fill").font(.system(size: size * 0.45)).foregroundStyle(K.muted))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(K.border, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// The week ahead, a bar per app up to the hour it ends.
private struct WeekCard: View {
    let apps: [PocketRenew.App]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 0) {
                ForEach(Array(PocketRenewPresentation.week(now: now).enumerated()), id: \.offset) { index, day in
                    VStack(spacing: 1) {
                        Text(day.name).font(K.sans(12)).foregroundStyle(K.muted)
                        Text(day.number).font(K.sans(15, bold: true)).foregroundStyle(index == 0 ? K.leaf : K.fg)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        AppIcon(id: app.id, size: 24)
                        Text(app.name).font(K.sans(14, bold: true))
                        Spacer()
                        Text(PocketRenewPresentation.until(app, now: now)).font(K.mono(11)).foregroundStyle(K.muted)
                    }
                    LifeBar(app: app, now: now, delay: 0.25 + Double(index) * 0.12)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                Capsule().fill(K.barLast).frame(width: 22, height: 12)
                Text("The last 2 days, when Zenith renews on its own").font(K.sans(13)).foregroundStyle(K.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 18)
        .surface(radius: 22)
    }
}

private struct LifeBar: View {
    let app: PocketRenew.App
    let now: Date
    let delay: Double
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bar = PocketRenewPresentation.bar(app, now: now)
        GeometryReader { geometry in
            let width = geometry.size.width
            Capsule().fill(K.wash)
            if let bar {
                let length = (bar.ends - bar.from) * width
                ZStack(alignment: .leading) {
                    Capsule().fill(K.barLast)
                    // Its own days, square where Zenith's begin.
                    UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 11, style: .continuous).fill(K.bar)
                        .frame(width: max(0, (bar.turns - bar.from) * width))
                }
                .frame(width: length)
                .clipShape(Capsule())
                .mask(alignment: .leading) { Capsule().frame(width: length * shown) }
                .offset(x: bar.from * width)
            }
        }
        .frame(height: 22)
        .onAppear { withAnimation(Motion.respecting(reduceMotion, Motion.fill.delay(delay))) { shown = 1 } }
        .animation(Motion.respecting(reduceMotion, Motion.fill), value: app.expiresAt)
    }
}

/// The renewal, step by step.
private struct StepsCard: View {
    let steps: [PocketRenewPresentation.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                HStack(spacing: 12) {
                    StepMark(mark: step.mark).frame(width: 28, height: 28)
                    Text(step.text)
                        .font(K.sans(15, bold: step.mark == .now || step.mark == .stopped))
                        .foregroundStyle(step.mark == .next ? K.muted : step.mark == .stopped ? K.red : K.fg)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 46)
                .accessibilityElement(children: .combine)
                .accessibilityValue(step.mark == .done ? "Done" : step.mark == .now ? "Now" : step.mark == .stopped ? "Stopped" : "")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .surface(radius: 22)
        .animation(Motion.spring, value: steps)
        .onChange(of: steps.first { $0.mark == .now }?.id) { _, next in if next != nil { Haptics.select() } }
    }
}

private struct StepMark: View {
    let mark: PocketRenewPresentation.Mark
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch mark {
            case .done:
                Circle().fill(K.leafSoft)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(K.leaf))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            case .stopped:
                Circle().fill(K.red.opacity(0.12))
                    .overlay(Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(K.red))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            case .now:
                Circle().stroke(K.track, lineWidth: 3).padding(3)
                Circle().trim(from: 0, to: 0.3).stroke(K.leaf, style: StrokeStyle(lineWidth: 3, lineCap: .round)).padding(3)
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    .onAppear { if !reduceMotion { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turning = true } } }
                    .onDisappear { turning = false }
            case .next:
                Circle().stroke(K.border, lineWidth: 2).padding(4)
            }
        }
    }
}

/// Why it stopped, and what to do about it. No reason: the Mac never answered.
private struct TroubleCard: View {
    let reason: PocketRenew.Reason?

    var body: some View {
        let words = PocketRenewPresentation.trouble(reason)
        let symbol = switch reason {
        case nil, .away: "wifi.slash"
        case .locked: "lock.fill"
        case .signedOut: "person.crop.circle.badge.exclamationmark"
        case .failed: "exclamationmark.triangle.fill"
        }
        HStack(alignment: .top, spacing: 13) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(K.red.opacity(0.12))
                .overlay(Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(K.red))
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.title).font(K.sans(16, bold: true))
                Text(words.detail).font(K.sans(14)).foregroundStyle(K.muted).lineSpacing(2)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(17)
        .surface(radius: 22)
        .accessibilityElement(children: .combine)
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
