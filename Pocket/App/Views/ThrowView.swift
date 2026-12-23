// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PhotosUI
import PocketKit
import SwiftUI
import UniformTypeIdentifiers

/// Throw: put something on the card (what's on the clipboard, a photo, a
/// small file or a link), then hold the card. The notch opens into a black
/// hole, the Mac's with it, the page moves out of its way and bends towards
/// it, and light is pulled off the card; let go once it's charged and the
/// card is drawn up into the hole and comes out of the Mac's notch. Let go
/// too soon to keep it.
struct ThrowView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date
    @State private var source = Source.clipboard
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var link = ""
    @State private var preparing = false
    @State private var cardFrame: CGRect = .zero
    @State private var buzz: Task<Void, Never>?
    @State private var pressed = false
    @GestureState private var pressing = false
    @Namespace private var selection

    enum Source: String, CaseIterable, Identifiable {
        case clipboard, photo, file, link
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .clipboard: "doc.on.clipboard"
            case .photo: "photo"
            case .file: "doc"
            case .link: "link"
            }
        }
    }

    var body: some View {
        let stage = model.throwStage
        TimelineView(.animation(paused: !stage.isActive || reduceMotion)) { _ in
            let now = ThrowStage.now
            let lens = ThrowLensValues(stage: stage, now: now, off: reduceMotion)
            VStack(alignment: .leading, spacing: 0) {
                Hero(eyebrow: "Throw", badge: nil,
                     sentence: PocketSentence(lead: "Hold it, let go, ", value: "it lands", after: "",
                                              rest: "on \(model.state?.macName ?? model.pairing?.macName ?? "your Mac").", tone: .info),
                     onSettings: { model.showingSettings = true })
                    .throwLens(lens)
                VStack(alignment: .leading, spacing: 14) {
                    sources
                        .blurFade(index: 2)
                        .throwLens(lens)
                    Group {
                        if let payload = stage.payload {
                            held(payload, now: now, lens: lens)
                        } else if stage.flight != nil {
                            // The card is on its way in; its place waits, empty.
                            Color.clear.frame(height: 210)
                        } else {
                            picker
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .disabled(preparing)
                    Text(line(stage, now: now)).font(K.mono(11)).foregroundStyle(K.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .contentTransition(.opacity)
                }
                .padding(.horizontal, 20).padding(.top, 24)
                .animation(Motion.spring, value: stage.payload)
                .animation(Motion.spring, value: source)
            }
            // The page moves down out of the hole's way while it's open.
            .offset(y: reduceMotion ? 0 : stage.pageShift(now))
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { load(file: url) }
        }
        .onChange(of: pressing) { _, down in
            guard !down else { return }
            // A press the system took away (a scroll, a call): a throw, if the
            // finger came off charged, is already on its way; only a hold
            // still open is let go.
            pressed = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                buzz?.cancel()
                model.cancelThrowHold()
            }
        }
        .onDisappear {
            buzz?.cancel()
            model.cancelThrowHold()
        }
    }

    private func line(_ stage: ThrowStage, now: Double) -> String {
        if let problem = model.controlProblem() { return problem }
        if preparing { return "Getting it ready…" }
        if stage.flight != nil { return "Thrown. Watch your Mac's notch." }
        if stage.payload == nil { return "Put something on the card, then hold it." }
        if stage.isArmed(now) { return "Let go to throw it." }
        if stage.isHolding { return "Charging… let go too soon and it stays." }
        return "Hold the card to charge it, then let go."
    }

    // MARK: Sources

    private var sources: some View {
        HStack(spacing: 8) {
            ForEach(Source.allCases) { option in
                let on = option == source
                Button {
                    Haptics.select()
                    source = option
                } label: {
                    VStack(spacing: 7) {
                        Image(systemName: option.symbol).font(.system(size: 17, weight: .semibold))
                        Text(option.title).font(K.sans(11, bold: true)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(on ? K.bg : K.fg)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(K.fg)
                                .matchedGeometryEffect(id: "source", in: selection)
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(K.card)
                                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var picker: some View {
        switch source {
        case .clipboard:
            VStack(alignment: .leading, spacing: 12) {
                Text("Paste what you copied on this iPhone onto the card.")
                    .font(K.sans(14)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
                PasteButton(payloadType: String.self) { strings in
                    Task { @MainActor in
                        let text = String((strings.first ?? "").prefix(20_000))
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        if let url = SendToMacSheet.webURL(text) { model.throwStage.payload = .link(url) }
                        else { model.throwStage.payload = .text(text) }
                    }
                }
                .buttonBorderShape(.capsule)
                .tint(K.fg)
                .labelStyle(.titleAndIcon)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .surface(radius: 22)
        case .photo:
            PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .compatible) {
                Self.pickLabel("photo.on.rectangle", "Choose a photo", "made smaller to travel")
            }
            .buttonStyle(PressStyle())
        case .file:
            Button { importing = true } label: {
                Self.pickLabel("doc.badge.arrow.up", "Choose a file", "up to 180 KB")
            }
            .buttonStyle(PressStyle())
        case .link:
            VStack(alignment: .leading, spacing: 12) {
                TextField("https://", text: $link)
                    .font(K.mono(13)).foregroundStyle(K.fg)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(putLink)
                HStack {
                    Text("opens in your Mac's browser").font(K.mono(10.5)).foregroundStyle(K.faint)
                    Spacer()
                    PillButton(title: "On the card", primary: true, compact: true, action: putLink)
                        .fixedSize()
                        .disabled(SendToMacSheet.webURL(link) == nil)
                }
            }
            .padding(16)
            .surface(radius: 22)
        }
    }

    /// Static and off the main actor: PhotosPicker builds its label there.
    nonisolated private static func pickLabel(_ symbol: String, _ title: String, _ meta: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(K.muted).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                Text(meta).font(K.mono(10.5)).foregroundStyle(K.faint)
            }
            Spacer()
        }
        .padding(16)
        .background(K.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(K.border, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func putLink() {
        guard let url = SendToMacSheet.webURL(link) else {
            model.show("Pocket throws http and https links only.", ok: false)
            return
        }
        model.throwStage.payload = .link(url)
        link = ""
    }

    private func load(_ item: PhotosPickerItem) async {
        preparing = true
        defer {
            preparing = false
            photo = nil
        }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            model.show("Pocket couldn't read that photo.", ok: false)
            return
        }
        let jpeg = await Task.detached(priority: .userInitiated) { PocketMacSend.jpeg(image) }.value
        guard let jpeg, let preview = UIImage(data: jpeg) else {
            model.show(PocketMacSend.tooBig, ok: false)
            return
        }
        model.throwStage.payload = .photo(preview: preview, jpeg: jpeg, name: PocketMacSend.photoName())
    }

    private func load(file url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= PocketDrop.fitBytes, let data = try? Data(contentsOf: url) else {
            model.show(size > PocketDrop.fitBytes ? PocketMacSend.tooBig : "Pocket couldn't read that file.", ok: false)
            return
        }
        model.throwStage.payload = .file(name: url.lastPathComponent, data: data)
    }

    // MARK: The card

    private func held(_ payload: ThrowStage.Payload, now: Double, lens: ThrowLensValues) -> some View {
        let stage = model.throwStage
        let holding = stage.isHolding
        let charge = holding ? stage.charge(now) : 0
        let lift = holding ? ThrowStage.easeOut(ThrowStage.progress(now, from: stage.heldAt ?? now, over: 0.3)) : 0
        return ThrowCard(payload: payload)
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(ThrowHoleDrawing.lavender.opacity(0.7 * charge), lineWidth: 1.5)
            }
            .overlay(alignment: .topTrailing) {
                if !stage.isActive {
                    Button {
                        Haptics.tap()
                        model.throwStage.payload = nil
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(K.fg)
                            .frame(width: 28, height: 28).background(K.card, in: Circle())
                            .overlay(Circle().strokeBorder(K.border, lineWidth: 1))
                    }
                    .buttonStyle(PressStyle())
                    .padding(10)
                    .accessibilityLabel("Take it off the card")
                }
            }
            .opacity(1 - 0.25 * charge)
            .shadow(color: Color(red: 0.6, green: 0.5, blue: 1).opacity(0.55 * charge), radius: 10 + 20 * charge)
            .scaleEffect(1 + 0.025 * lift)
            .offset(y: -6 * lift)
            .throwLens(lens)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                cardFrame = frame
                model.throwStage.track(card: frame)
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($pressing) { _, state, _ in state = true }
                    .onChanged { value in
                        if !pressed {
                            pressed = true
                            if model.beginThrowHold(from: cardFrame, finger: value.location) { startBuzz() }
                        } else {
                            model.throwStage.track(finger: value.location)
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        buzz?.cancel()
                        let thrown = model.throwStage.isArmed(ThrowStage.now)
                        model.releaseThrowHold()
                        if thrown { Haptics.success() }
                    }
            )
            .accessibilityLabel("The card")
            .accessibilityHint("Hold, then let go, to throw it to your Mac")
            .accessibilityAction(named: "Throw to Mac") {
                guard model.beginThrowHold(from: cardFrame) else { return }
                model.throwCard(from: cardFrame)
            }
    }

    /// A rising buzz while it charges, and a firmer tap once letting go would throw.
    private func startBuzz() {
        buzz?.cancel()
        buzz = Task { @MainActor in
            let soft = UIImpactFeedbackGenerator(style: .soft)
            let firm = UIImpactFeedbackGenerator(style: .rigid)
            soft.prepare()
            firm.prepare()
            var armed = false
            while !Task.isCancelled, model.throwStage.isHolding {
                let now = ThrowStage.now
                if !armed, model.throwStage.isArmed(now) {
                    armed = true
                    firm.impactOccurred(intensity: 0.9)
                } else {
                    soft.impactOccurred(intensity: 0.2 + 0.6 * model.throwStage.charge(now))
                }
                try? await Task.sleep(for: .milliseconds(armed ? 160 : 110))
            }
        }
    }
}

/// What's about to be thrown, as a card. Also drawn by the overlay as it
/// falls into the hole, so it needs nothing from the page.
struct ThrowCard: View {
    let payload: ThrowStage.Payload

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 210)
            .background(K.card)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(K.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
    }

    @ViewBuilder
    private var content: some View {
        switch payload {
        case .photo(let preview, _, let name):
            Image(uiImage: preview).resizable().scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    Text(name).font(K.mono(11)).foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(12)
                }
        case .text(let text):
            VStack(alignment: .leading, spacing: 10) {
                label("doc.on.clipboard", "Text")
                Text(text).font(K.sans(17)).foregroundStyle(K.fg).lineLimit(5)
                Spacer(minLength: 0)
            }
            .padding(20)
        case .link(let url):
            VStack(alignment: .leading, spacing: 10) {
                label("link", "Link")
                Spacer(minLength: 0)
                Text(url.host() ?? url.absoluteString).font(K.sans(24, bold: true)).foregroundStyle(K.fg).lineLimit(1)
                Text(url.absoluteString).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(2)
            }
            .padding(20)
        case .file(let name, let data):
            VStack(alignment: .leading, spacing: 10) {
                label("doc", "File")
                Spacer(minLength: 0)
                Text(name).font(K.sans(20, bold: true)).foregroundStyle(K.fg).lineLimit(2)
                Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                    .font(K.mono(11)).foregroundStyle(K.faint)
            }
            .padding(20)
        }
    }

    private func label(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
            Text(title.uppercased()).font(K.sans(11, bold: true)).tracking(1.1)
        }
        .foregroundStyle(K.purple)
    }
}

// MARK: The hole

/// Where the hole is and how hard it pulls at one instant, for the lens on
/// the page's parts (in screen points).
struct ThrowLensValues: Sendable {
    var center: CGPoint = .zero
    var radius: CGFloat = 0
    var strength: Double = 0
    var shock: Double = 0
    var isOn: Bool { radius > 0 && (strength > 0.001 || (shock > 0 && shock < 1)) }

    @MainActor
    init(stage: ThrowStage, now: Double, off: Bool) {
        guard !off, stage.isActive else { return }
        let cutout = PhoneCutout.current()
        center = cutout.center
        radius = cutout.holeRadius * CGFloat(stage.swell(now))
        strength = stage.strength(now)
        shock = stage.shock(now)
    }
}

extension View {
    /// Bends this part of the page towards the hole. Only for parts SwiftUI
    /// draws itself: a layer effect over a scroll view or a UIKit control
    /// (the paste button, the photo picker, a text field) leaves it blank.
    func throwLens(_ lens: ThrowLensValues) -> some View {
        visualEffect { content, proxy in
            let origin = proxy.frame(in: .global).origin
            return content.layerEffect(
                ShaderLibrary.throwLens(.float2(lens.center.x - origin.x, lens.center.y - origin.y),
                                        .float(lens.radius), .float(lens.strength), .float(lens.shock)),
                maxSampleOffset: CGSize(width: 140, height: 140), isEnabled: lens.isOn)
        }
    }
}

/// The notch (or the Dynamic Island) opening into the black hole, over
/// everything: a soft ring of light, light pulled off the held card into
/// it, and the card drawn up into it, thin, when it's thrown. Draws
/// nothing while idle.
struct ThrowHoleOverlay: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stage = model.throwStage
        if stage.isActive {
            TimelineView(.animation) { _ in
                ThrowHoleScene(moment: ThrowHoleDrawing.Moment(stage: stage, now: ThrowStage.now,
                                                               cutout: PhoneCutout.current(), still: reduceMotion))
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The hole at one instant, in screen points.
struct ThrowHoleScene: View {
    let moment: ThrowHoleDrawing.Moment

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in ThrowHoleDrawing.light(&context, moment) }
                .blendMode(.plusLighter)
            if let payload = moment.payload, let ghost = ThrowHoleDrawing.ghost(moment) {
                ThrowCard(payload: payload)
                    .frame(width: moment.card.width, height: moment.card.height)
                    .scaleEffect(x: ghost.sx, y: ghost.sy)
                    .opacity(ghost.alpha)
                    .position(ghost.center)
            }
            Canvas { context, _ in ThrowHoleDrawing.over(&context, moment) }
        }
    }
}

/// The hole's drawing, in two layers around the card going in.
enum ThrowHoleDrawing {
    static let lavender = Color(red: 0.80, green: 0.72, blue: 1)
    static let violet = Color(red: 0.66, green: 0.33, blue: 0.97)
    static let blue = Color(red: 0.23, green: 0.51, blue: 0.97)

    /// Everything the drawing needs at one instant.
    struct Moment {
        var now: Double
        var cutout: PhoneCutout.Shape
        var openness: Double
        var swell: Double
        var strength: Double
        var charge: Double
        var heldAt: Double
        var releasedAt: Double?
        /// The card: live while held, where it was thrown from after.
        var card: CGRect
        var finger: CGPoint?
        /// The thrown card and how far in it is (0 → 1).
        var payload: ThrowStage.Payload?
        var swallowed: Double?
        var still: Bool

        var radius: CGFloat { cutout.holeRadius * CGFloat(swell) }
        var hole: (rect: CGRect, radius: CGFloat) { cutout.hole(openness, swell: swell) }
        /// The ring and glow: only once the hole is clearly open.
        var light: Double { strength * ThrowStage.clamp(openness * 1.5 - 0.3) }
    }

    /// The glow and ring, and light leaving the card for the hole.
    static func light(_ context: inout GraphicsContext, _ m: Moment) {
        guard m.openness > 0.001 else { return }
        let c = m.cutout.center, r = m.radius, light = m.light
        if light > 0.001 {
            context.fill(Path(ellipseIn: CGRect(x: c.x - r * 3, y: c.y - r * 3, width: r * 6, height: r * 6)),
                         with: .radialGradient(Gradient(stops: [
                            .init(color: lavender.opacity(0.75 * light), location: 0),
                            .init(color: violet.opacity(0.42 * light), location: 0.22),
                            .init(color: blue.opacity(0.14 * light), location: 0.55),
                            .init(color: .clear, location: 1),
                         ]), center: c, startRadius: r * 0.98, endRadius: r * 3))
            ring(&context, center: c, radius: r, strength: light, shimmer: m.still ? 0 : m.now)
        }
        guard !m.still, m.openness > 0.3, m.card.width > 0 else { return }
        streaks(&context, m)
    }

    /// A soft ring of light that breathes, brighter below where the light bends towards us.
    private static func ring(_ context: inout GraphicsContext, center c: CGPoint, radius r: CGFloat, strength: Double, shimmer: Double) {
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

    /// Light pulled off the card's edges (mostly the top, facing the hole),
    /// curving out a little and falling in. New light stops when the finger comes off.
    private static func streaks(_ context: inout GraphicsContext, _ m: Moment) {
        let center = m.cutout.center, card = m.card
        let last = (m.releasedAt ?? .infinity) + 0.2
        var random = ThrowRandom(seed: 7)
        for _ in 0..<150 {
            let u = random.next(), lifeRoll = random.next(), ex = random.next(), ey = random.next()
            let side = random.next(), warm = random.next()
            // The first charge, then again every second for as long as it's held.
            var births = [m.heldAt + 0.15 + 1.85 * pow(u, 0.75)]
            let cycle = (m.now - m.heldAt - 2.0).rounded(.down)
            if cycle >= 0 { births.append(m.heldAt + 2.0 + cycle + u) }
            if cycle >= 1 { births.append(m.heldAt + 1.0 + cycle + u) }
            for birth in births where birth < last {
                let life = (0.75 + 0.4 * lifeRoll) * (1 - 0.45 * ThrowStage.progress(birth, from: m.heldAt, over: ThrowStage.charge))
                let age = (m.now - birth) / life
                guard age > 0, age < 1 else { continue }
                let from = side < 0.6
                    ? CGPoint(x: card.minX + 6 + (card.width - 12) * ex, y: card.minY - 4)
                    : CGPoint(x: side < 0.8 ? card.minX : card.maxX, y: card.minY + card.height * ey)
                let outward: CGFloat = from.x < center.x ? -1 : 1
                let control = CGPoint(x: from.x + outward * (30 + 60 * ey), y: (from.y + center.y) / 2 + 20)
                let s = ThrowStage.easeIn(age)
                ThrowStreak.draw(&context, from: from, control: control, to: center, at: s, length: 0.04 + 0.12 * s,
                                 width: 0.9 + 1.2 * (1 - s), alpha: pow(sin(.pi * age), 0.6) * (0.4 + 0.6 * m.charge), warm: warm)
            }
        }
    }

    /// The thrown card going up into the hole: thinner and taller, fading a little.
    static func ghost(_ m: Moment) -> (center: CGPoint, sx: CGFloat, sy: CGFloat, alpha: Double)? {
        guard let swallowed = m.swallowed, swallowed < 1, m.card.height > 0 else { return nil }
        let e = ThrowStage.easeIn(swallowed)
        let endY = min(2.1, 2 * m.radius / m.card.height)
        let start = m.card.midY - 6
        let center = CGPoint(x: m.card.midX, y: start + (m.cutout.center.y - start) * CGFloat(e))
        return (center, CGFloat(1 - 0.92 * e), CGFloat(1 + (endY - 1) * e), 1 - 0.6 * e)
    }

    /// The card's bright core as it goes in, the hole over it, and the finger's charge ring.
    static func over(_ context: inout GraphicsContext, _ m: Moment) {
        if let ghost = ghost(m), let swallowed = m.swallowed {
            let e = ThrowStage.easeIn(swallowed)
            let height = m.card.height * 0.57 * ghost.sy
            let core = CGRect(x: ghost.center.x - 3, y: ghost.center.y - height / 2, width: 6, height: height)
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 6))
                layer.fill(Path(roundedRect: core.insetBy(dx: -2, dy: 0), cornerRadius: 4), with: .color(lavender.opacity(0.8 * e)))
            }
            context.fill(Path(roundedRect: core, cornerRadius: 3), with: .color(Color(red: 0.9, green: 0.88, blue: 1).opacity(0.9 * e)))
        }
        if m.openness > 0.001 {
            let hole = m.hole
            context.fill(Path(roundedRect: hole.rect, cornerRadius: hole.radius, style: .continuous), with: .color(.black))
            if m.light > 0.01 {
                let photon = Path(roundedRect: hole.rect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: hole.radius + 1.5, style: .continuous)
                context.stroke(photon, with: .color(.white.opacity(0.8 * m.light)), lineWidth: 1.4)
            }
        }
        if let finger = m.finger {
            context.fill(Path(ellipseIn: CGRect(x: finger.x - 26, y: finger.y - 26, width: 52, height: 52)), with: .color(.white.opacity(0.14)))
            var ring = Path()
            ring.addArc(center: finger, radius: 30, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * m.charge), clockwise: false)
            let armed = m.charge >= ThrowStage.armed
            context.stroke(ring, with: .color(armed ? lavender : .white.opacity(0.9)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }
}

extension ThrowHoleDrawing.Moment {
    @MainActor
    init(stage: ThrowStage, now: Double, cutout: PhoneCutout.Shape, still: Bool) {
        self.init(now: now, cutout: cutout, openness: stage.openness(now), swell: still ? 1 : stage.swell(now),
                  strength: stage.strength(now), charge: stage.charge(now), heldAt: stage.heldAt ?? now,
                  releasedAt: stage.releasedAt, card: stage.flight?.from ?? stage.cardFrame,
                  finger: stage.isHolding ? stage.finger : nil, payload: stage.flight?.payload,
                  swallowed: stage.swallowed(now), still: still)
    }
}

/// A soft glowing mote with a short tail along a curve: three widths of
/// tail, a halo and a white-hot head. `at` is how far along (0…1); the
/// colour is violet, blue or white by `warm`.
enum ThrowStreak {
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
        let head = point(s), hr = width * 1.2
        context.fill(Path(ellipseIn: CGRect(x: head.x - hr * 2.2, y: head.y - hr * 2.2, width: hr * 4.4, height: hr * 4.4)),
                     with: .color(color.opacity(alpha * 0.25)))
        context.fill(Path(ellipseIn: CGRect(x: head.x - hr / 2, y: head.y - hr / 2, width: hr, height: hr)),
                     with: .color(.white.opacity(alpha * 0.85)))
    }
}

/// The same randoms every frame, so the light doesn't flicker.
struct ThrowRandom {
    var seed: UInt64
    mutating func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(UInt64(1) << 53)
    }
}
