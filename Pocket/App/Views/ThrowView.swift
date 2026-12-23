// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PhotosUI
import PocketKit
import SwiftUI
import UniformTypeIdentifiers

/// Throw: put something on the card (what's on the clipboard, a photo, a
/// small file or a link), then hold the card. The notch opens into a black
/// hole, the Mac's with it; when the ring around the card fills, the card
/// falls in and comes out of the Mac's notch. Let go early to keep it.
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
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Throw", badge: nil,
                 sentence: PocketSentence(lead: "Hold it, ", value: "it lands", after: "",
                                          rest: "on \(model.state?.macName ?? model.pairing?.macName ?? "your Mac").", tone: .info),
                 onSettings: { model.showingSettings = true })
            VStack(alignment: .leading, spacing: 14) {
                sources
                    .blurFade(index: 2)
                Group {
                    if let payload = stage.payload {
                        held(payload)
                    } else if stage.flight != nil {
                        // The card is on its way in; its place waits, empty.
                        Color.clear.frame(height: 210)
                    } else {
                        picker
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .disabled(preparing)
                Text(line(stage)).font(K.mono(11)).foregroundStyle(K.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 20).padding(.top, 24)
            .animation(Motion.spring, value: stage.payload)
            .animation(Motion.spring, value: source)
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { load(file: url) }
        }
        .onDisappear {
            buzz?.cancel()
            model.cancelThrowHold()
        }
    }

    private func line(_ stage: ThrowStage) -> String {
        if let problem = model.controlProblem() { return problem }
        if preparing { return "Getting it ready…" }
        if stage.payload == nil { return "Put something on the card, then hold it." }
        return "Hold the card until the ring fills. Let go early to keep it."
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

    private func held(_ payload: ThrowStage.Payload) -> some View {
        let stage = model.throwStage
        return TimelineView(.animation(paused: !stage.isHolding || reduceMotion)) { _ in
            let charge = stage.charge(ThrowStage.now)
            let shake = reduceMotion ? 0 : sin(ThrowStage.now * 70) * 1.6 * charge
            ThrowCard(payload: payload)
                .overlay(alignment: .topTrailing) {
                    if !stage.isActive {
                        Button {
                            Haptics.tap()
                            model.throwStage.payload = nil
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(K.fg)
                                .frame(width: 28, height: 28).background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(PressStyle())
                        .padding(10)
                        .accessibilityLabel("Take it off the card")
                    }
                }
                .scaleEffect(1 - 0.04 * charge)
                .offset(x: shake)
                .background {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .trim(from: 0, to: charge)
                        .stroke(AngularGradient(colors: [K.purple, K.blue, .white, K.purple], center: .center),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .padding(-5)
                        .shadow(color: K.purple.opacity(0.6 * charge), radius: 10)
                }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cardFrame = $0 }
        .onLongPressGesture(minimumDuration: ThrowStage.charge, maximumDistance: 60) {
            buzz?.cancel()
            Haptics.success()
            model.throwCard(from: cardFrame)
        } onPressingChanged: { pressing in
            if pressing {
                guard model.beginThrowHold(from: cardFrame) else { return }
                startBuzz()
            } else {
                buzz?.cancel()
                // The throw (if the ring filled) lands first; only a hold still open is let go.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    model.cancelThrowHold()
                }
            }
        }
        .accessibilityLabel("The card")
        .accessibilityHint("Hold to throw it to your Mac")
        .accessibilityAction(named: "Throw to Mac") {
            guard model.beginThrowHold(from: cardFrame) else { return }
            model.throwCard(from: cardFrame)
        }
    }

    /// A rising buzz while the ring fills.
    private func startBuzz() {
        buzz?.cancel()
        buzz = Task { @MainActor in
            let generator = UIImpactFeedbackGenerator(style: .soft)
            generator.prepare()
            while !Task.isCancelled, model.throwStage.isHolding {
                generator.impactOccurred(intensity: 0.25 + 0.75 * model.throwStage.charge(ThrowStage.now))
                try? await Task.sleep(for: .milliseconds(110))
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

/// The notch (or the Dynamic Island) opening into the black hole, over
/// everything: light leaving the card and spiralling in, the turning disc,
/// and the card falling in when it's thrown. Draws nothing while idle.
struct ThrowHoleOverlay: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stage = model.throwStage
        if stage.isActive {
            TimelineView(.animation) { _ in
                let now = ThrowStage.now
                let cutout = PhoneCutout.current()
                let openness = stage.openness(now)
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        ThrowHoleDrawing.under(&context, cutout: cutout, openness: openness, now: now,
                                               source: stage.flight?.from ?? stage.cardFrame, still: reduceMotion)
                    }
                    if let flight = stage.flight, let fall = stage.fall(now) {
                        ghost(flight, fall: fall, into: cutout.center)
                    }
                    Canvas { context, _ in
                        ThrowHoleDrawing.over(&context, cutout: cutout, openness: openness, now: now,
                                              swallowedAt: stage.flight.map { $0.at + ThrowStage.swallow }, still: reduceMotion)
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The card falling in: drawn out thin and long as it nears the hole.
    private func ghost(_ flight: ThrowStage.Flight, fall: Double, into target: CGPoint) -> some View {
        let pull = CGFloat(fall * fall)
        let scale = 1 - 0.95 * pull
        return ThrowCard(payload: flight.payload)
            .frame(width: flight.from.width, height: flight.from.height)
            .scaleEffect(x: scale * (1 - 0.55 * CGFloat(fall)), y: scale * (1 + 2.0 * CGFloat(fall)))
            .blur(radius: reduceMotion ? 0 : 5 * fall)
            .opacity(fall > 0.85 ? (1 - fall) / 0.15 : 1)
            .position(x: flight.from.midX + (target.x - flight.from.midX) * pull,
                      y: flight.from.midY + (target.y - flight.from.midY) * pull)
    }
}

/// The hole's drawing, in two layers around the falling card.
enum ThrowHoleDrawing {
    static let violet = Color(red: 0.66, green: 0.33, blue: 0.97)
    static let blue = Color(red: 0.23, green: 0.51, blue: 0.97)

    /// The glow, and light leaving the card for the hole.
    static func under(_ context: inout GraphicsContext, cutout: PhoneCutout.Shape, openness: Double,
                      now: Double, source: CGRect, still: Bool) {
        guard openness > 0.001 else { return }
        let o = CGFloat(openness)
        let hole = cutout.hole(openness)
        let center = cutout.center
        let radius = hole.rect.width / 2
        let glow = radius * 2.3
        context.fill(Path(ellipseIn: CGRect(x: center.x - glow, y: center.y - glow, width: glow * 2, height: glow * 2)),
                     with: .radialGradient(Gradient(colors: [violet.opacity(0.36 * o), blue.opacity(0.10 * o), .clear]),
                                           center: center, startRadius: radius * 0.7, endRadius: glow))
        guard !still, source.width > 0 else { return }
        let colors = [violet, blue, Color.white]
        for index in 0..<64 {
            let seed = Double(index)
            func hash(_ salt: Double) -> Double {
                let value = sin(seed * 12.9898 + salt * 78.233) * 43758.5453
                return value - value.rounded(.down)
            }
            let period = 0.9 + 0.9 * hash(2)
            let u = { let v = now / period + hash(3); return v - v.rounded(.down) }()
            // From a point on the card, curving up into the hole's edge.
            let start = CGPoint(x: source.minX + source.width * hash(4), y: source.minY + source.height * hash(5))
            let edgeAngle = Double.pi * (0.15 + 0.7 * hash(6))
            let end = CGPoint(x: center.x + CGFloat(cos(edgeAngle)) * radius * 0.95,
                              y: center.y + CGFloat(sin(edgeAngle)) * radius * 0.95)
            let bend = CGFloat((hash(7) - 0.5) * 2) * 120
            let control = CGPoint(x: (start.x + end.x) / 2 + bend, y: (start.y + end.y) / 2)
            func point(_ t: Double) -> CGPoint {
                let t = CGFloat(t), a = (1 - t) * (1 - t), b = 2 * (1 - t) * t, c = t * t
                return CGPoint(x: a * start.x + b * control.x + c * end.x, y: a * start.y + b * control.y + c * end.y)
            }
            let eased = pow(u, 1.8)
            let alpha = sin(Double.pi * u) * openness * (0.45 + 0.55 * hash(8))
            guard alpha > 0.02 else { continue }
            let size = CGFloat(1.2 + 2.2 * hash(9)) * CGFloat(1 - 0.5 * u)
            let color = colors[Int(hash(10) * 3) % 3]
            let here = point(eased)
            if u > 0.75 {
                var tail = Path()
                tail.move(to: point(max(0, eased - 0.012)))
                tail.addLine(to: here)
                context.stroke(tail, with: .color(color.opacity(alpha * 0.3)), style: StrokeStyle(lineWidth: size * 0.8, lineCap: .round))
            }
            let halo = size * 3.2
            context.fill(Path(ellipseIn: CGRect(x: here.x - halo / 2, y: here.y - halo / 2, width: halo, height: halo)),
                         with: .color(color.opacity(alpha * 0.18)))
            context.fill(Path(ellipseIn: CGRect(x: here.x - size / 2, y: here.y - size / 2, width: size, height: size)),
                         with: .color(color.opacity(alpha)))
        }
    }

    /// The disc, the event horizon over the falling card, and the flash
    /// as the card is swallowed.
    static func over(_ context: inout GraphicsContext, cutout: PhoneCutout.Shape, openness: Double,
                     now: Double, swallowedAt: Double?, still: Bool) {
        let center = cutout.center
        if let swallowedAt {
            let t = (now - swallowedAt) / 0.55
            if t >= 0, t < 1 {
                let r = cutout.diameter / 2 * CGFloat(1 + 0.8 * ThrowStage.ease(t))
                let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 4))
                    layer.stroke(ring, with: .color(violet.opacity(0.7 * (1 - t))), lineWidth: 5)
                }
                context.stroke(ring, with: .color(.white.opacity(0.5 * (1 - t))), lineWidth: 1.2)
            }
        }
        guard openness > 0.001 else { return }
        let o = openness
        let hole = cutout.hole(openness)
        let turn = still ? 0 : now * 1.4
        let disc = GraphicsContext.Shading.conicGradient(
            Gradient(colors: [violet, blue, .white, violet, blue.opacity(0.6), violet]), center: center, angle: .radians(turn))
        let ringPath = Path(roundedRect: hole.rect.insetBy(dx: -2.5, dy: -2.5), cornerRadius: hole.radius + 2.5, style: .continuous)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 7))
            layer.opacity = o
            layer.stroke(ringPath, with: disc, lineWidth: 7)
        }
        context.drawLayer { layer in
            layer.opacity = o * 0.9
            layer.stroke(ringPath, with: disc, lineWidth: 1.6)
        }
        context.fill(Path(roundedRect: hole.rect, cornerRadius: hole.radius, style: .continuous), with: .color(.black))
        let photon = Path(roundedRect: hole.rect.insetBy(dx: 5, dy: 5), cornerRadius: max(0, hole.radius - 5), style: .continuous)
        context.stroke(photon, with: .color(.white.opacity(0.10 * o)), lineWidth: 1)
    }
}

/// The page bending towards the hole while it's open (BlackHole.metal).
struct ThrowLens: ViewModifier {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let stage = model.throwStage
        TimelineView(.animation(paused: !stage.isActive || reduceMotion)) { _ in
            let openness = reduceMotion ? 0 : stage.openness(ThrowStage.now)
            let cutout = PhoneCutout.current()
            let center = cutout.center
            let radius = Float(cutout.hole(openness).rect.width / 2)
            let strength = Float(0.55 * openness)
            content.visualEffect { view, proxy in
                let origin = proxy.frame(in: .global).origin
                return view.layerEffect(
                    ShaderLibrary.blackHoleLens(.float2(center.x - origin.x, center.y - origin.y), .float(radius), .float(strength)),
                    maxSampleOffset: CGSize(width: 140, height: 140),
                    isEnabled: strength > 0.001)
            }
        }
    }
}
