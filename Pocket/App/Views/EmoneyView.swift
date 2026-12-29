// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreMotion
import PocketKit
import SwiftUI

/// The e-money card Celengan keeps: what's left on it, its number one tap
/// away, and the latest top ups. Checking the balance happens in Celengan.
struct EmoneyView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    let now: Date
    @State private var flipped = false
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        let card = EmoneyStore.shared.card
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "E-money", badge: nil, sentence: PocketEmoneyPresentation.sentence(card, now: now),
                 onSettings: { model.showingSettings = true }, accent: K.teal)
            EmoneyCard(number: card?.number ?? "", flipped: $flipped, copies: copies)
                .padding(.horizontal, 20).padding(.top, 24)
                .blurFade(index: 3)
            if let card {
                HStack(spacing: 10) {
                    if card.number.isEmpty {
                        action("Add its number", "creditcard", primary: true) { open() }
                    } else {
                        CopyButton(copied: copied) { copy(card.number) }
                    }
                    action("Check balance", nil, primary: false) { open() }
                }
                .padding(.horizontal, 20).padding(.top, 24)
                .blurFade(index: 4)
                tops(card)
            } else {
                action("Open Celengan", nil, primary: true) { open() }
                    .padding(.horizontal, 20).padding(.top, 24)
                    .blurFade(index: 4)
            }
        }
        .onAppear { EmoneyStore.shared.load() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { EmoneyStore.shared.load() } }
    }

    private func tops(_ card: PocketEmoney) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Latest top ups").font(K.sans(17, bold: true)).tracking(-0.4)
                Spacer()
                Text("from Celengan").font(K.mono(11)).foregroundStyle(K.muted)
            }
            .padding(.horizontal, 4)
            if card.tops.isEmpty {
                Text("None yet. A top up you write down in Celengan shows here.")
                    .font(K.sans(14)).foregroundStyle(K.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).surface(radius: 22)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(card.tops.prefix(3).enumerated()), id: \.element) { index, top in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(K.tealSoft)
                                .overlay(Image(systemName: "arrow.down").font(.system(size: 15, weight: .bold)).foregroundStyle(K.teal))
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(PocketEmoneyPresentation.source(top)).font(K.sans(15, bold: true)).lineLimit(1)
                                Text(PocketEmoneyPresentation.when(top.date, now: now)).font(K.mono(11)).foregroundStyle(K.muted)
                            }
                            Spacer(minLength: 8)
                            Text("+" + PocketEmoneyPresentation.rupiah(top.amount, hidden: card.hidden))
                                .font(K.sans(15, bold: true)).monospacedDigit()
                        }
                        .padding(.vertical, 12)
                        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 50) } }
                        .accessibilityElement(children: .combine)
                        .blurFade(index: index, base: 0.3)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 4)
                .surface(radius: 22)
                .animation(Motion.spring, value: card.tops)
            }
            Text("Celengan keeps the record. Pocket only reads it.")
                .font(K.sans(13)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 2)
        }
        .padding(.horizontal, 20).padding(.top, 26)
    }

    private func action(_ title: String, _ symbol: String?, primary: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(K.sans(15, bold: true)).lineLimit(1)
            }
            .modifier(WideCapsule(primary: primary))
        }
        .pressable()
    }

    private func copy(_ number: String) {
        UIPasteboard.general.string = number
        Haptics.success()
        copies += 1
        withAnimation(Motion.spring) { copied = true; flipped = true }
        let mine = copies
        Task {
            try? await Task.sleep(for: .seconds(2))
            if mine == copies { withAnimation(Motion.spring) { copied = false } }
        }
    }

    private func open() {
        guard let url = URL(string: "celengan://emoney") else { return }
        openURL(url) { opened in
            if !opened { model.show("Celengan isn't on this iPhone.", ok: false) }
        }
    }
}

/// Copy number, turning into Copied for a moment.
private struct CopyButton: View {
    let copied: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Label("Copy number", systemImage: "square.on.square").opacity(copied ? 0 : 1).offset(y: copied ? -14 : 0)
                Label("Copied", systemImage: "checkmark").opacity(copied ? 1 : 0).offset(y: copied ? 0 : 14)
            }
            .font(K.sans(15, bold: true)).lineLimit(1)
            .modifier(WideCapsule(primary: true))
        }
        .pressable(haptic: false)
        .accessibilityLabel(copied ? "Copied" : "Copy number")
    }
}

/// The two pages' buttons: 52 points tall, ink or a lifted card.
struct WideCapsule: ViewModifier {
    let primary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(primary ? K.inverse : K.fg)
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(primary ? K.fg : K.card, in: Capsule())
            .overlay(Capsule().strokeBorder(primary ? Color.clear : K.border, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// The card itself. A tap turns it over to its number; light moves over it
/// with the phone. Its colours are the card's own, the same in the dark.
struct EmoneyCard: View {
    let number: String
    @Binding var flipped: Bool
    let copies: Int
    @State private var tilt = CardTilt()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            guard !number.isEmpty else { return }
            Haptics.soft()
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.7, dampingFraction: 0.74)) { flipped.toggle() }
        } label: {
            Color.clear.aspectRatio(1.586, contentMode: .fit)
                .modifier(CardTurn(turn: flipped ? 180 : 0, front: front, back: back))
                .rotation3DEffect(.degrees(tilt.x * 7), axis: (0, 1, 0), perspective: 0.4)
                .rotation3DEffect(.degrees(-tilt.y * 5), axis: (1, 0, 0), perspective: 0.4)
                .background {
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Self.deep)
                        .padding(.horizontal, 14).padding(.top, 14).offset(y: 12).blur(radius: 16).opacity(0.3)
                }
        }
        .pressable(haptic: false)
        .onAppear { tilt.start() }
        .onDisappear { tilt.stop() }
        .accessibilityLabel(flipped ? "Card number \(PocketEmoneyPresentation.groups(number).joined(separator: " "))"
                                    : PocketEmoneyPresentation.tail(number).map { "E-money card ending in \($0)" } ?? "E-money card")
        .accessibilityHint(number.isEmpty ? "" : flipped ? "Turns it back" : "Turns it over to its number")
    }

    private static let ink = Color(red: 0.937, green: 0.973, blue: 0.973)
    private static let light = Color(red: 0.110, green: 0.447, blue: 0.482)
    private static let mid = Color(red: 0.059, green: 0.290, blue: 0.329)
    private static let deep = Color(red: 0.039, green: 0.173, blue: 0.212)
    private static let soft = Color(red: 0.769, green: 0.871, blue: 0.875)

    private var front: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                EllipticalGradient(stops: [.init(color: Self.light, location: 0), .init(color: Self.mid, location: 0.42), .init(color: Self.deep, location: 1)],
                                   center: UnitPoint(x: 0.92, y: 0.08), startRadiusFraction: 0, endRadiusFraction: 1.25)
                ZStack {
                    Guilloche(count: 26, from: 40, step: 5.2, amp: 15, turn: 0.27)
                        .stroke(Color(red: 0.663, green: 0.906, blue: 0.902), lineWidth: 0.7).opacity(0.3)
                    Guilloche(count: 9, from: 24, step: 2.6, amp: 8, turn: -0.34)
                        .stroke(Color(red: 0.957, green: 0.851, blue: 0.651), lineWidth: 0.7).opacity(0.55)
                }
                .drawingGroup()
                Color.clear.overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.42), .init(color: .white.opacity(0.2), location: 0.5), .init(color: .clear, location: 0.58)],
                                   startPoint: UnitPoint(x: 0, y: 0.3), endPoint: UnitPoint(x: 1, y: 0.7))
                        .frame(width: geometry.size.width * 2.2, height: geometry.size.height * 2.2)
                        .offset(x: geometry.size.width * (-0.35 + 0.6 * tilt.x))
                }
                HStack {
                    Text("E-money").font(K.sans(19, bold: true)).tracking(-0.4)
                    Spacer()
                    Image(systemName: "wave.3.right").font(.system(size: 20, weight: .semibold))
                }
                .padding(.horizontal, 22).padding(.top, 20)
                Group {
                    if let tail = PocketEmoneyPresentation.tail(number) {
                        Text(verbatim: "•••• \(tail)").font(K.sans(18, bold: true)).tracking(0.4).monospacedDigit()
                    } else {
                        Text("Its number is kept in Celengan").font(K.sans(14, bold: true)).foregroundStyle(Self.soft)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, 22).padding(.bottom, 19)
            }
        }
        .modifier(CardFace(ink: Self.ink))
    }

    private var back: some View {
        ZStack {
            LinearGradient(colors: [Self.mid, Self.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 0) {
                Text("Card number").font(K.sans(14, bold: true)).foregroundStyle(Self.soft)
                Spacer()
                HStack(spacing: 0) {
                    ForEach(Array(PocketEmoneyPresentation.groups(number).enumerated()), id: \.offset) { index, group in
                        if index > 0 { Spacer(minLength: 6) }
                        Text(verbatim: group).font(K.sans(25, bold: true)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                            // The number hops as it's copied, group after group.
                            .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? 0 : copies) { content, y in content.offset(y: y) } keyframes: { _ in
                                LinearKeyframe(0, duration: 0.001 + Double(index) * 0.065)
                                CubicKeyframe(-7, duration: 0.16)
                                SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                            }
                    }
                }
                Spacer()
                Text("Tap to turn back.").font(K.sans(13)).foregroundStyle(Self.soft)
            }
            .padding(.horizontal, 22).padding(.vertical, 20)
        }
        .modifier(CardFace(ink: Self.ink))
    }
}

private struct CardFace: ViewModifier {
    let ink: Color

    func body(content: Content) -> some View {
        content
            .foregroundStyle(ink)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// Turns between two faces: past the edge, the other one shows.
private struct CardTurn<Front: View, Back: View>: AnimatableModifier {
    var turn: Double
    let front: Front
    let back: Back

    nonisolated var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                front.opacity(turn < 90 ? 1 : 0)
                back.rotation3DEffect(.degrees(180), axis: (0, 1, 0)).opacity(turn < 90 ? 0 : 1)
            }
            .rotation3DEffect(.degrees(turn), axis: (0, 1, 0), perspective: 0.45)
        }
    }
}

/// The engraving banknotes use: one wavy ring drawn many times with a shifting phase.
private struct Guilloche: Shape {
    let count: Int
    let from: CGFloat, step: CGFloat, amp: CGFloat
    let turn: Double

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 350
        let center = CGPoint(x: 268 * scale, y: 118 * scale)
        return Path { path in
            for ring in 0..<count {
                let radius = from + CGFloat(ring) * step, phase = Double(ring) * turn
                for point in 0...150 {
                    let angle = Double(point) / 150 * 2 * .pi
                    let reach = (radius + amp * CGFloat(sin(9 * angle + phase))) * scale
                    let at = CGPoint(x: center.x + reach * CGFloat(cos(angle)), y: center.y + reach * CGFloat(sin(angle)))
                    if point == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
                path.closeSubpath()
            }
        }
    }
}

/// How the phone is held, for the light on the card. Runs only while it's on screen.
@MainActor
@Observable
private final class CardTilt {
    private(set) var x = 0.0
    private(set) var y = 0.0
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var rest: (x: Double, y: Double)?

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive, !UIAccessibility.isReduceMotionEnabled else { return }
        motion.deviceMotionUpdateInterval = 1 / 30
        rest = nil
        motion.startDeviceMotionUpdates(to: .main) { [weak self] reading, _ in
            guard let gravity = reading?.gravity else { return }
            let (gx, gy) = (gravity.x, gravity.y)
            MainActor.assumeIsolated { self?.move(gx, gy) }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates(); x = 0; y = 0 }

    private func move(_ gx: Double, _ gy: Double) {
        // The way it is held now slowly becomes the new middle.
        let old = rest ?? (gx, gy)
        rest = (old.x + (gx - old.x) * 0.02, old.y + (gy - old.y) * 0.02)
        let next = (min(1, max(-1, (gx - old.x) * 3)), min(1, max(-1, (gy - old.y) * 3)))
        guard abs(next.0 - x) + abs(next.1 - y) > 0.004 else { return }
        x += (next.0 - x) * 0.3
        y += (next.1 - y) * 0.3
    }
}

extension K {
    /// The e-money card's colour, readable on both themes.
    static let teal = dynamic(light: Color(red: 0.059, green: 0.431, blue: 0.471), dark: Color(red: 0.424, green: 0.780, blue: 0.820))
    static let tealSoft = dynamic(light: Color(red: 0.863, green: 0.937, blue: 0.945), dark: Color(red: 0.063, green: 0.161, blue: 0.173))
    /// Emerald that reads as text on both themes.
    static let leaf = dynamic(light: Color(red: 0.016, green: 0.471, blue: 0.341), dark: Color(red: 0.310, green: 0.749, blue: 0.553))
    static let leafSoft = dynamic(light: Color(red: 0.867, green: 0.953, blue: 0.918), dark: Color(red: 0.071, green: 0.161, blue: 0.122))
    /// Renew's bars: the days an app has, and the last two, which are Zenith's.
    static let bar = dynamic(light: Color(red: 0.063, green: 0.659, blue: 0.467), dark: Color(red: 0.310, green: 0.749, blue: 0.553))
    static let barLast = dynamic(light: Color(red: 0.659, green: 0.878, blue: 0.796), dark: Color(red: 0.137, green: 0.318, blue: 0.239))
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
