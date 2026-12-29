// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreMotion
import PocketKit
import SwiftUI

/// The numbers the whole Wallet is laid out with, from the width it has.
struct WalletSize: Equatable {
    let long: CGFloat
    var short: CGFloat { long / 1.586 }
    /// What shows of a card under the next one.
    var step: CGFloat { (long * 0.168).rounded() }
    static let corner: CGFloat = 15

    init(width: CGFloat) { long = max(200, min(width - 32, 430)) }

    func frame(_ card: PocketWalletCard, open: Bool) -> CGSize {
        open && card.tall ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
    }
}

/// A card as it lies in the stack: its picture, or drawn metal, turned to
/// `angle` (180 shows its back).
struct WalletCardView: View {
    let card: PocketWalletCard
    let front: UIImage?
    let back: UIImage?
    var angle: Double = 0
    var light = CGPoint(x: 0.7, y: 0.44)
    var sweep = 0
    var sweepDelay = 0.0

    var body: some View {
        Color.clear
            .modifier(WalletTurn(turn: angle, front: face(front), back: face(back)))
    }

    private func face(_ image: UIImage?) -> some View {
        let shape = RoundedRectangle(cornerRadius: WalletSize.corner, style: .continuous)
        return Color(white: 0.2)
            .overlay(alignment: .top) {
                if let drawn = card.drawn {
                    MetalCard(card: card, metal: drawn, light: light)
                } else if let image {
                    // A touch larger than its frame: the photo's last sliver of background stays outside.
                    Image(uiImage: image).resizable().scaledToFill().scaleEffect(1.024)
                }
            }
            .overlay { CardSweep(trigger: sweep, delay: sweepDelay) }
            .clipShape(shape)
            .background { shape.fill(Color(white: 0.2)).shadow(color: .black.opacity(0.24), radius: 7, y: -2) }
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// Turns between two faces, as many times round as it's told: whichever
/// looks our way is the one drawn.
struct WalletTurn<Front: View, Back: View>: AnimatableModifier {
    var turn: Double
    let front: Front
    let back: Back

    nonisolated var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    func body(content: Content) -> some View {
        let facing = cos(turn * .pi / 180) >= 0
        content.overlay {
            ZStack {
                if facing { front } else { back.rotation3DEffect(.degrees(180), axis: (0, 1, 0)) }
            }
            .rotation3DEffect(.degrees(turn), axis: (0, 1, 0), perspective: 0.4)
        }
    }
}

/// A band of light that crosses the card once each time `trigger` changes.
struct CardSweep: View {
    let trigger: Int
    let delay: Double
    @State private var at: CGFloat = -0.8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            LinearGradient(colors: [.clear, .white.opacity(0.36), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: geometry.size.width * 0.42, height: geometry.size.height * 1.3)
                .rotationEffect(.degrees(16))
                .offset(x: at * geometry.size.width, y: -geometry.size.height * 0.15)
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            guard !reduceMotion else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { at = -0.8 }
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.95).delay(delay)) { at = 1.4 }
        }
    }
}

/// A card with no plastic of its own: dark metal, an engraved wave, and foil
/// in the wave that catches the light as the phone moves.
struct MetalCard: View {
    let card: PocketWalletCard
    let metal: Int
    let light: CGPoint

    /// Graphite, ocean, forest, wine: the lit corner, the body, the far edge.
    static let metals: [(name: String, colors: [Color])] = [
        ("Graphite", [Color(red: 0.227, green: 0.251, blue: 0.267), Color(red: 0.106, green: 0.118, blue: 0.125), Color(red: 0.059, green: 0.067, blue: 0.071)]),
        ("Ocean", [Color(red: 0.137, green: 0.267, blue: 0.384), Color(red: 0.055, green: 0.129, blue: 0.208), Color(red: 0.027, green: 0.067, blue: 0.118)]),
        ("Forest", [Color(red: 0.133, green: 0.302, blue: 0.251), Color(red: 0.055, green: 0.153, blue: 0.125), Color(red: 0.027, green: 0.082, blue: 0.067)]),
        ("Wine", [Color(red: 0.361, green: 0.169, blue: 0.227), Color(red: 0.184, green: 0.071, blue: 0.106), Color(red: 0.102, green: 0.035, blue: 0.055)]),
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, colors = Self.metals[abs(metal) % Self.metals.count].colors
            ZStack(alignment: .topLeading) {
                EllipticalGradient(stops: [.init(color: colors[0], location: 0), .init(color: colors[1], location: 0.46), .init(color: colors[2], location: 1)],
                                   center: UnitPoint(x: 0.12, y: 0), startRadiusFraction: 0, endRadiusFraction: 1.25)
                Brushed().stroke(.white.opacity(0.035), lineWidth: 1)
                Waves().stroke(LinearGradient(colors: [.white.opacity(0.07), .white.opacity(0.26)], startPoint: .top, endPoint: .bottom), lineWidth: 0.9)
                Waves().stroke(
                    RadialGradient(stops: [.init(color: .white, location: 0), .init(color: Color(red: 0.663, green: 0.941, blue: 0.863), location: 0.26),
                                           .init(color: Color(red: 0.659, green: 0.784, blue: 0.961), location: 0.46),
                                           .init(color: Color(red: 0.914, green: 0.765, blue: 0.855), location: 0.62), .init(color: .clear, location: 0.82)],
                                   center: UnitPoint(x: light.x, y: light.y), startRadius: 0, endRadius: size.width * 0.72), lineWidth: 0.9)
                LinearGradient(colors: [.clear, colors[2].opacity(0.75)], startPoint: UnitPoint(x: 0.5, y: 0.42), endPoint: UnitPoint(x: 0.5, y: 0.86))
                words(size)
            }
        }
        .foregroundStyle(Color(white: 0.95))
        .environment(\.dynamicTypeSize, .large)
    }

    private func words(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(card.name.isEmpty ? "New card" : card.name).font(K.sans(19, bold: true)).tracking(-0.2).lineLimit(1)
                Spacer()
                Image(systemName: "wave.3.right.circle").font(.system(size: 22, weight: .medium)).foregroundStyle(Color(white: 0.8))
            }
            Spacer()
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.holder).font(K.sans(13)).foregroundStyle(Color(white: 0.8))
                    Text(verbatim: PocketWalletPresentation.masked(card.number)).font(K.sans(21, bold: true)).tracking(0.8)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    ForEach(PocketWalletPresentation.services(card.detail).prefix(4), id: \.self) { Text($0).font(K.sans(13, bold: true)) }
                }
            }
            .lineLimit(1)
        }
        .shadow(color: .black.opacity(0.6), radius: 0, y: -1)
        .padding(.horizontal, 20).padding(.vertical, 17)
        .frame(width: size.width, height: size.height)
    }

    private struct Brushed: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                for x in stride(from: 0, to: rect.width, by: 3) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: rect.height)) }
            }
        }
    }

    /// One slow wave drawn many times, the lines closing up where it turns.
    private struct Waves: Shape {
        func path(in rect: CGRect) -> Path {
            let sx = rect.width / 358, sy = rect.height / 226
            return Path { path in
                for line in 0..<34 {
                    let k = Double(line)
                    for step in 0...38 {
                        let x = Double(step) * 10 - 10, t = x / 360
                        let y = 128 + (k - 17) * 5.4 * (0.34 + abs(sin(t * 3.1 + 0.5))) + 34 * sin(t * 5.2 + k * 0.055)
                        let at = CGPoint(x: x * sx, y: y * sy)
                        if step == 0 { path.move(to: at) } else { path.addLine(to: at) }
                    }
                }
            }
        }
    }
}

// MARK: How the cards move

/// Comes up from below, leaning back, and stands as it lands.
struct Dealt: ViewModifier {
    let here: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let away = !here && !reduceMotion
        content
            .scaleEffect(away ? 0.88 : 1)
            .rotation3DEffect(.degrees(away ? -52 : 0), axis: (1, 0, 0), perspective: 0.5)
            .offset(y: away ? 560 : 0)
            .opacity(here ? 1 : 0)
    }
}

/// A nudge that plays once each time `trigger` changes: the cards under one
/// that drops back in give a little.
struct Nudged: ViewModifier {
    let trigger: Int
    let by: CGFloat
    let delay: Double

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { view, y in view.offset(y: y) } keyframes: { _ in
            LinearKeyframe(0, duration: max(0.001, delay))
            CubicKeyframe(by, duration: 0.16)
            SpringKeyframe(0, duration: 0.4, spring: .smooth)
        }
    }
}

/// Lifts and leans for a moment as it opens or turns over.
struct Lifted: ViewModifier {
    let trigger: Int
    let lean: Double
    let grow: CGFloat

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, t in
            view.scaleEffect(1 + grow * t).rotation3DEffect(.degrees(lean * t), axis: (1, 0, 0), perspective: 0.4)
        } keyframes: { _ in
            CubicKeyframe(1, duration: 0.22)
            SpringKeyframe(0, duration: 0.55, spring: .snappy)
        }
    }
}

/// How the phone is held, for the light on the card. Runs only while it's on screen.
@MainActor
@Observable
final class CardTilt {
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

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
