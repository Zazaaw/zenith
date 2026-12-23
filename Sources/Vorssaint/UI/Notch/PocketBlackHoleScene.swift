// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

/// Zenith fork: Throw's black hole, drawn at one instant (`now`) of its
/// clock, as the approved Throw film has it: the notch melts into a hole
/// with a soft breathing ring of light (brighter below, never spinning);
/// when something lands, light pours out of the horizon and spreads into a
/// card that forms from a sliver, with a beam first and a glint last; the
/// card later stretches back up into the notch, which then says what
/// happened. The top edge is the screen's; the notch is centred.
struct PocketBlackHoleScene: View {
    let notch: CGSize
    let clock: PocketBlackHoleClock
    let now: Double
    var thumbnail: NSImage?
    var reduceMotion = false
    /// The screen under the panel, already bent towards the hole.
    var backdrop: (image: CGImage, scale: CGFloat)?

    private typealias T = PocketBlackHoleTiming
    static let lavender = Color(red: 0.80, green: 0.72, blue: 1)
    static let violet = Color(red: 0.66, green: 0.33, blue: 0.97)
    static let blue = Color(red: 0.23, green: 0.51, blue: 0.97)
    static let cardSize = CGSize(width: 340, height: 72)

    /// Where the card rests below the notch's middle.
    static func restDrop(notch: CGSize) -> CGFloat { PocketBlackHoleGeometry.diameter(notch: notch) / 2 + 95 }

    /// The panel the scene needs: room for the glow around the hole and for the card under it.
    static func panelSize(notch: CGSize) -> CGSize {
        let r = PocketBlackHoleGeometry.diameter(notch: notch) / 2 * 1.25
        return CGSize(width: max(720, r * 6.2), height: notch.height / 2 + max(r * 3, restDrop(notch: notch) + cardSize.height / 2 + 50))
    }

    /// The hole and its light at this instant.
    private struct Hole {
        let center: CGPoint
        let radius: CGFloat
        let rect: CGRect
        let corner: CGFloat
        let openness: Double
        let strength: Double
        /// The ring and glow: only once the hole is clearly open.
        var light: Double { strength * T.clamp(openness * 1.5 - 0.3) }
    }

    private func hole(centerX: CGFloat) -> Hole {
        let openness = T.openness(clock, now: now)
        let swell = reduceMotion ? 1 : T.swell(clock, now: now)
        let shape = PocketBlackHoleGeometry.hole(notch: notch, centerX: centerX, openness: openness, swell: swell)
        let radius = PocketBlackHoleGeometry.diameter(notch: notch) / 2 * CGFloat(swell)
        return Hole(center: CGPoint(x: centerX, y: notch.height / 2), radius: radius, rect: shape.rect, corner: shape.radius,
                    openness: openness, strength: T.strength(clock, now: now))
    }

    private func rest(_ hole: Hole) -> CGPoint {
        CGPoint(x: hole.center.x, y: hole.center.y + Self.restDrop(notch: notch))
    }

    var body: some View {
        GeometryReader { geometry in
            let hole = hole(centerX: geometry.size.width / 2)
            let said = clock.landing == nil ? 0 : T.label(clock, now: now)
            ZStack(alignment: .topLeading) {
                if let backdrop {
                    // Only near the hole, fading out well inside the panel's edges.
                    Image(decorative: backdrop.image, scale: backdrop.scale)
                        .resizable()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .mask {
                            RadialGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8),
                                                   .init(color: .clear, location: 1)],
                                           center: UnitPoint(x: 0.5, y: hole.center.y / max(1, geometry.size.height)),
                                           startRadius: 0,
                                           endRadius: min(geometry.size.width / 2, geometry.size.height - hole.center.y))
                        }
                }
                Canvas { context, size in under(&context, size: size, hole: hole) }
                if let landing = clock.landing, let card = T.card(clock, now: now), card.form > 0, card.back < 1 {
                    cardView(landing, form: card.form, back: card.back, hole: hole)
                }
                Canvas { context, _ in over(&context, hole: hole, said: said) }
                if let landing = clock.landing, said > 0.001 {
                    label(landing, said: said, centerX: hole.center.x)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Under the card

    private func under(_ context: inout GraphicsContext, size: CGSize, hole: Hole) {
        guard hole.openness > 0.001 || clock.landedAt != nil else { return }
        let c = hole.center, r = hole.radius
        // The screen dims around the hole while it's open, fading out at the panel's edges.
        let reach = min(size.width / 2, size.height - c.y)
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(Gradient(stops: [
                        .init(color: .black.opacity(0.28 * hole.strength), location: 0),
                        .init(color: .black.opacity(0.2 * hole.strength), location: 0.5),
                        .init(color: .clear, location: 1),
                     ]), center: c, startRadius: r, endRadius: reach))
        let light = hole.light
        if light > 0.001 {
            var glow = context
            glow.blendMode = .screen
            glow.fill(Path(ellipseIn: CGRect(x: c.x - r * 3, y: c.y - r * 3, width: r * 6, height: r * 6)),
                      with: .radialGradient(Gradient(stops: [
                        .init(color: Self.lavender.opacity(0.75 * light), location: 0),
                        .init(color: Self.violet.opacity(0.42 * light), location: 0.22),
                        .init(color: Self.blue.opacity(0.14 * light), location: 0.55),
                        .init(color: .clear, location: 1),
                      ]), center: c, startRadius: r * 0.98, endRadius: r * 3))
            ring(&context, center: c, radius: r, strength: light)
        }
        guard let landed = clock.landedAt, clock.landing != nil else { return }
        if !reduceMotion { spread(&context, hole: hole, since: now - landed) }
        beam(&context, hole: hole, since: now - landed)
    }

    /// A soft ring of light that breathes, brighter below where the light bends towards us.
    private func ring(_ context: inout GraphicsContext, center c: CGPoint, radius r: CGFloat, strength: Double) {
        let shimmer = reduceMotion ? 0 : now
        let steps = 48
        let stops: [Gradient.Stop] = (0...steps).map { index in
            let location = Double(index) / Double(steps)
            let a = location * 2 * .pi
            let b = (0.35 + 0.65 * (0.5 + 0.5 * sin(a))) * (0.9 + 0.1 * sin(shimmer * 2 + a * 3))
            return .init(color: Color(red: 0.62 + 0.38 * b, green: 0.55 + 0.40 * b, blue: 1).opacity(b * strength), location: location)
        }
        let shading = GraphicsContext.Shading.conicGradient(Gradient(stops: stops), center: c, angle: .zero)
        let circle = Path(ellipseIn: CGRect(x: c.x - r * 1.1, y: c.y - r * 1.1, width: r * 2.2, height: r * 2.2))
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: r * 0.2))
            layer.stroke(circle, with: shading, lineWidth: r * 0.22)
        }
        context.stroke(circle, with: shading, lineWidth: r * 0.14)
    }

    /// Light pouring out of the horizon and spreading into where the card forms.
    private func spread(_ context: inout GraphicsContext, hole: Hole, since: Double) {
        guard since > 0, since < 1.4 else { return }
        let rest = rest(hole), size = Self.cardSize
        let card = CGRect(x: rest.x - size.width / 2, y: rest.y - size.height / 2, width: size.width, height: size.height)
        let from = CGPoint(x: hole.center.x, y: hole.center.y + hole.radius * 0.7)
        var random = SceneRandom(seed: 11)
        var layer = context
        layer.blendMode = .plusLighter
        for _ in 0..<140 {
            let birth = 0.5 * random.next(), life = 0.45 + 0.3 * random.next()
            let ex = random.next(), ey = random.next(), warm = random.next(), sway = random.next()
            let age = (since - birth) / life
            guard age > 0, age < 1 else { continue }
            let to = CGPoint(x: card.minX + card.width * ex, y: card.minY + card.height * ey)
            let control = CGPoint(x: hole.center.x + (sway - 0.5) * 260, y: (hole.center.y + to.y) / 2 - 10)
            let s = T.easeOut(age)
            Streak.draw(&layer, from: from, control: control, to: to, at: s, length: 0.05 + 0.14 * (1 - s),
                        width: 1.0 + 1.2 * s, alpha: pow(sin(.pi * age), 0.6) * 0.9, warm: warm)
        }
    }

    /// A beam of light just before the card forms.
    private func beam(_ context: inout GraphicsContext, hole: Hole, since: Double) {
        let beam = sin(.pi * T.clamp((since + 0.05) / 0.4))
        guard beam > 0.001 else { return }
        let rect = CGRect(x: hole.center.x - 2.5, y: hole.center.y + hole.radius * 0.6, width: 5, height: 150 * beam)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 9))
            layer.fill(Path(roundedRect: rect.insetBy(dx: -3, dy: 0), cornerRadius: 4),
                       with: .color(Color(red: 0.75, green: 0.7, blue: 1).opacity(beam)))
        }
        context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(Color(red: 0.92, green: 0.9, blue: 1).opacity(beam)))
    }

    // MARK: Over the card

    private func over(_ context: inout GraphicsContext, hole: Hole, said: Double) {
        if let landed = clock.landedAt, clock.landing != nil, !reduceMotion {
            shockwave(&context, center: hole.center, radius: hole.radius, since: now - landed - T.closeAfterLanding - 0.15)
        }
        guard hole.openness > 0.001, said < 0.001 else { return }
        context.fill(Path(roundedRect: hole.rect, cornerRadius: hole.corner, style: .continuous), with: .color(.black))
        let light = hole.light
        if light > 0.01 {
            let photon = Path(roundedRect: hole.rect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: hole.corner + 1.5, style: .continuous)
            context.stroke(photon, with: .color(.white.opacity(0.8 * light)), lineWidth: 1.4)
        }
    }

    /// A ring of light leaving the notch as the hole closes.
    private func shockwave(_ context: inout GraphicsContext, center: CGPoint, radius: CGFloat, since: Double) {
        let t = since / 0.8
        guard t > 0, t < 1 else { return }
        let r = radius * CGFloat(0.5 + 1.6 * T.easeOut(t))
        let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 6))
            layer.stroke(ring, with: .color(Self.violet.opacity(0.45 * (1 - t))), lineWidth: 8)
        }
        context.stroke(ring, with: .color(.white.opacity(0.25 * (1 - t))), lineWidth: 1)
    }

    // MARK: The card

    /// From a stretched sliver to itself (no spinning), then stretched back up into the notch.
    private func cardView(_ landing: PocketLanding, form: Double, back: Double, hole: Hole) -> some View {
        let rest = rest(hole)
        let k = T.easeOut(form)
        let start = hole.center.y + hole.radius * 0.8
        var y = start + (rest.y - start) * CGFloat(k) + CGFloat(sin(.pi * min(1, form * 1.3))) * 6
        y += (notch.height - y) * CGFloat(back)
        let sx = (0.06 + 0.94 * k) * (1 - 0.9 * back)
        let sy = (1.9 - 0.9 * k) * (1 + back)
        let landed = clock.landedAt ?? now
        let glint = reduceMotion || back > 0 ? 0 : T.progress(now, from: landed + T.cardDelay + T.cardIn - 0.1, over: 0.5)
        return card(landing)
            .overlay {
                if glint > 0, glint < 1 {
                    GeometryReader { geometry in
                        LinearGradient(colors: [.white.opacity(0), .white.opacity(0.16), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 120)
                            .offset(x: -120 + (geometry.size.width + 120) * glint)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .scaleEffect(x: sx, y: sy)
            .opacity(min(1, form * 2.5) * (1 - back))
            .position(x: rest.x, y: y)
    }

    private func card(_ landing: PocketLanding) -> some View {
        HStack(spacing: 12) {
            icon(landing)
            VStack(alignment: .leading, spacing: 3) {
                Text(landing.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(landing.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 15, y: 10)
    }

    @ViewBuilder
    private func icon(_ landing: PocketLanding) -> some View {
        if let thumbnail {
            Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Self.violet.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Self.violet.opacity(0.35), lineWidth: 1))
                .overlay(Image(systemName: Self.symbol(landing)).font(.system(size: 18, weight: .semibold)).foregroundStyle(Self.violet))
                .frame(width: 48, height: 48)
        }
    }

    static func symbol(_ landing: PocketLanding) -> String {
        switch landing.kind {
        case .text: "doc.on.clipboard"
        case .link: "safari"
        case .photo: "photo"
        case .file: "doc"
        }
    }

    // MARK: The notch's word

    /// The notch widens and says what happened, on either side of the camera.
    private func label(_ landing: PocketLanding, said: Double, centerX: CGFloat) -> some View {
        let wing: CGFloat = 150
        let height = notch.height + 2 * CGFloat(said)
        let width = notch.width + 2 * wing * CGFloat(T.easeOut(said))
        return ZStack {
            UnevenRoundedRectangle(bottomLeadingRadius: 12 + 4 * said, bottomTrailingRadius: 12 + 4 * said, style: .continuous)
                .fill(.black)
            HStack(spacing: 0) {
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Self.lavender)
                    .frame(width: wing)
                Color.clear.frame(width: notch.width)
                Text(PocketLandingText.done(landing))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: wing - 16)
            }
            .opacity(said)
        }
        .frame(width: width, height: height)
        .clipped()
        .position(x: centerX, y: height / 2)
    }
}

/// A soft glowing mote with a short tail along a curve, as the film draws
/// them: three widths of tail, a halo and a white-hot head. `at` is how far
/// along (0…1); the colour is violet, blue or white by `warm`.
enum Streak {
    static func draw(_ context: inout GraphicsContext, from p0: CGPoint, control: CGPoint, to p1: CGPoint,
                     at s: Double, length: Double, width: CGFloat, alpha: Double, warm: Double) {
        func point(_ u: Double) -> CGPoint {
            let u = CGFloat(min(1, max(0, u))), a = (1 - u) * (1 - u), b = 2 * (1 - u) * u, c = u * u
            return CGPoint(x: a * p0.x + b * control.x + c * p1.x, y: a * p0.y + b * control.y + c * p1.y)
        }
        let color: Color = warm < 0.4 ? Color(red: 0.74, green: 0.52, blue: 1)
            : warm < 0.75 ? Color(red: 0.45, green: 0.66, blue: 1) : Color(red: 0.96, green: 0.95, blue: 1)
        var tail = Path()
        tail.move(to: point(s - length))
        for step in 1...6 { tail.addLine(to: point(s - length + length * Double(step) / 6)) }
        for (scale, a) in [(5.0, 0.10), (2.2, 0.22), (0.8, 0.55)] {
            context.stroke(tail, with: .color(color.opacity(alpha * a)), style: StrokeStyle(lineWidth: width * scale, lineCap: .round))
        }
        let head = point(s), hr = width * 1.6
        context.fill(Path(ellipseIn: CGRect(x: head.x - hr * 2.2, y: head.y - hr * 2.2, width: hr * 4.4, height: hr * 4.4)),
                     with: .color(color.opacity(alpha * 0.25)))
        context.fill(Path(ellipseIn: CGRect(x: head.x - hr / 2, y: head.y - hr / 2, width: hr, height: hr)),
                     with: .color(.white.opacity(alpha * 0.95)))
    }
}

/// The same randoms every frame, so the light doesn't flicker.
struct SceneRandom {
    var seed: UInt64
    mutating func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(UInt64(1) << 53)
    }
}
