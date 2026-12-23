// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

/// Zenith fork: Throw's black hole, drawn at one instant (`now`) of its
/// clock: the notch opening into a hole ringed by a turning accretion disc,
/// light falling in along spirals, and what landed coming out as a card.
/// The top edge is the screen's; the notch is centred.
struct PocketBlackHoleScene: View {
    let notch: CGSize
    let clock: PocketBlackHoleClock
    let now: Double
    var thumbnail: NSImage?
    var reduceMotion = false

    private static let violet = Color(red: 0.66, green: 0.33, blue: 0.97)
    private static let blue = Color(red: 0.23, green: 0.51, blue: 0.97)

    var body: some View {
        GeometryReader { geometry in
            let centerX = geometry.size.width / 2
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: &context, centerX: centerX) }
                if let landing = clock.landing, let card = PocketBlackHoleTiming.card(clock, now: now) {
                    cardView(landing, out: card.out, back: card.back, centerX: centerX)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: The hole

    private func draw(in context: inout GraphicsContext, centerX: CGFloat) {
        let openness = PocketBlackHoleTiming.openness(clock, now: now)
        let center = CGPoint(x: centerX, y: notch.height / 2)
        let full = PocketBlackHoleGeometry.diameter(notch: notch) / 2
        if let landed = clock.landedAt { shockwave(in: &context, center: center, radius: full, since: now - landed) }
        guard openness > 0.001 else { return }
        let o = CGFloat(openness)
        let hole = PocketBlackHoleGeometry.hole(notch: notch, centerX: centerX, openness: openness)
        let path = Path(roundedRect: hole.rect, cornerRadius: hole.radius, style: .continuous)
        let radius = hole.rect.width / 2

        // A soft violet light around it, as gas lit by the disc.
        let glow = radius * 2.1
        context.fill(Path(ellipseIn: CGRect(x: center.x - glow, y: center.y - glow, width: glow * 2, height: glow * 2)),
                     with: .radialGradient(Gradient(colors: [Self.violet.opacity(0.32 * o), Self.blue.opacity(0.10 * o), .clear]),
                                           center: center, startRadius: radius * 0.8, endRadius: glow))

        if !reduceMotion { particles(in: &context, center: center, radius: radius, openness: o) }

        // The accretion disc: a turning ring of light, blurred, then a crisp edge.
        let turn = reduceMotion ? 0 : now * 1.4
        let ring = GraphicsContext.Shading.conicGradient(
            Gradient(colors: [Self.violet, Self.blue, .white, Self.violet, Self.blue.opacity(0.6), Self.violet]),
            center: .zero, angle: .radians(turn))
        let ringPath = Path(roundedRect: hole.rect.insetBy(dx: -2.5, dy: -2.5), cornerRadius: hole.radius + 2.5, style: .continuous)
        context.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y)
            layer.addFilter(.blur(radius: 7))
            layer.opacity = Double(o)
            layer.stroke(ringPath.offsetBy(dx: -center.x, dy: -center.y), with: ring, lineWidth: 7)
        }
        context.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y)
            layer.opacity = Double(o) * 0.9
            layer.stroke(ringPath.offsetBy(dx: -center.x, dy: -center.y), with: ring, lineWidth: 1.6)
        }

        // The event horizon, and a faint photon ring just inside it.
        context.fill(path, with: .color(.black))
        let photon = Path(roundedRect: hole.rect.insetBy(dx: 5, dy: 5), cornerRadius: max(0, hole.radius - 5), style: .continuous)
        context.stroke(photon, with: .color(.white.opacity(0.10 * o)), lineWidth: 1)
    }

    /// Light spiralling in: soft motes with a short tail as they near the edge.
    private func particles(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, openness: CGFloat) {
        let colors = [Self.violet, Self.blue, Color.white]
        for index in 0..<56 {
            let seed = Double(index)
            func hash(_ salt: Double) -> Double {
                let value = sin(seed * 12.9898 + salt * 78.233) * 43758.5453
                return value - value.rounded(.down)
            }
            // Mostly below the notch: above it is off the screen.
            let start = Double.pi * (0.02 + 0.96 * hash(1))
            let period = 1.25 + 1.2 * hash(2)
            let u = { let v = now / period + hash(3); return v - v.rounded(.down) }()
            let from = Double(radius) * (1.45 + 1.4 * hash(4))
            let to = Double(radius) * 0.96
            let spin = (hash(5) > 0.5 ? 1.0 : -1.0) * (0.6 + 0.8 * hash(6))
            func point(_ t: Double) -> CGPoint {
                let r = from + (to - from) * pow(t, 1.6)
                let angle = start + spin * t * t
                return CGPoint(x: center.x + CGFloat(cos(angle) * r), y: center.y + CGFloat(sin(angle) * r))
            }
            let alpha = sin(Double.pi * u) * Double(openness) * (0.5 + 0.5 * hash(7))
            guard alpha > 0.02 else { continue }
            let size = CGFloat(1.1 + 2.0 * hash(8)) * CGFloat(1 - 0.45 * u)
            let color = colors[Int(hash(9) * 3) % 3]
            let here = point(u)
            // Only near the edge does a mote stretch, a short tail at most.
            if u > 0.55 {
                let behind = point(u - 0.025 * (u - 0.55) / 0.45)
                var streak = Path()
                streak.move(to: behind)
                streak.addLine(to: here)
                context.stroke(streak, with: .color(color.opacity(alpha * 0.4)), style: StrokeStyle(lineWidth: size * 0.8, lineCap: .round))
            }
            let halo = size * 3.2
            context.fill(Path(ellipseIn: CGRect(x: here.x - halo / 2, y: here.y - halo / 2, width: halo, height: halo)),
                         with: .color(color.opacity(alpha * 0.18)))
            context.fill(Path(ellipseIn: CGRect(x: here.x - size / 2, y: here.y - size / 2, width: size, height: size)),
                         with: .color(color.opacity(alpha)))
        }
    }

    /// The ring of light that leaves the hole as something lands.
    private func shockwave(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, since: Double) {
        let t = since / 0.6
        guard t >= 0, t < 1 else { return }
        let r = radius * CGFloat(1 + 0.9 * PocketBlackHoleTiming.ease(t))
        let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 4))
            layer.stroke(ring, with: .color(Self.violet.opacity(0.7 * (1 - t))), lineWidth: 5)
        }
        context.stroke(ring, with: .color(.white.opacity(0.55 * (1 - t))), lineWidth: 1.2)
    }

    // MARK: The card

    private func cardView(_ landing: PocketLanding, out: Double, back: Double, centerX: CGFloat) -> some View {
        let center = notch.height / 2
        let rest = center + PocketBlackHoleGeometry.diameter(notch: notch) / 2 + 54
        let settled = min(1, out)
        var y = center + (rest - center) * CGFloat(out)
        y += (center - y) * CGFloat(back * back)
        let scale = (0.2 + 0.8 * min(out, 1.04)) * (1 - 0.85 * back)
        let squeeze = 1 - settled
        let fade = PocketBlackHoleTiming.clamp((reduceMotion ? out : out * 6)) * (1 - back)
        return card(landing)
            .scaleEffect(x: scale * (1 - 0.32 * squeeze), y: scale * (1 + 0.55 * squeeze))
            .blur(radius: reduceMotion ? 0 : 6 * squeeze)
            .opacity(fade)
            .position(x: centerX, y: y)
    }

    private func card(_ landing: PocketLanding) -> some View {
        HStack(spacing: 12) {
            icon(landing)
            VStack(alignment: .leading, spacing: 2) {
                Text(landing.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(landing.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 290)
        .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: Self.violet.opacity(0.35), radius: 18)
        .shadow(color: .black.opacity(0.4), radius: 10, y: 6)
    }

    @ViewBuilder
    private func icon(_ landing: PocketLanding) -> some View {
        if let thumbnail {
            Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            let symbol: String = switch landing.kind {
            case .text: "doc.on.clipboard"
            case .link: "link"
            case .photo: "photo"
            case .file: "doc"
            }
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Self.violet.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Self.violet.opacity(0.35), lineWidth: 1))
                .overlay(Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Self.violet))
                .frame(width: 44, height: 44)
        }
    }
}
