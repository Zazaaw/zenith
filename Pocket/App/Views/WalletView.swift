// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// The Wallet: every card and ID as a stack behind Face ID. A press lifts a
/// card out and tucks the rest away below; pulled down, it drops back in.
/// Leaving the page, or Pocket, locks it.
struct WalletView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date

    enum Sheet: Identifiable, Equatable {
        case add, edit(PocketWalletCard), copy(PocketWalletCard)
        var id: String {
            switch self {
            case .add: "add"
            case .edit(let card): "edit" + card.id.uuidString
            case .copy(let card): "copy" + card.id.uuidString
            }
        }
    }

    @State private var store = WalletStore.shared
    @State private var tilt = CardTilt()
    @State private var filter: PocketWalletCard.Kind?
    @State private var open: UUID?
    @State private var pressed: UUID?
    @State private var dealt: Set<UUID> = []
    @State private var sheet: Sheet?
    @State private var full: PocketWalletCard?
    /// Pulling the whole stack down spreads it.
    @State private var pull: CGFloat = 0
    @State private var drag = CGSize.zero
    @State private var sideways: Bool?
    @State private var angles: [UUID: Double] = [:]
    @State private var lifts: [UUID: Int] = [:]
    @State private var flips: [UUID: Int] = [:]
    @State private var sweeps: [UUID: Int] = [:]
    /// The card that just dropped back in, and how many have.
    @State private var settled: (at: Int, count: Int) = (0, 0)
    @State private var flight: WalletFlight?
    @State private var said: String?
    @State private var saidCount = 0
    @State private var position = ScrollPosition(edge: .top)
    /// How far the page is scrolled, and where the stack begins in it. Not
    /// drawn from, only read when a card opens.
    @State private var place = Place()

    @MainActor private final class Place { var scrolled: CGFloat = 0, stack: CGFloat = 0 }
    nonisolated static let space = "wallet"
    private static let header: CGFloat = 60

    private var shown: [PocketWalletCard] { store.cards.filter { filter == nil || $0.kind == filter } }
    private var opened: PocketWalletCard? { open.flatMap { id in store.cards.first { $0.id == id } } }

    var body: some View {
        GeometryReader { geometry in
            let size = WalletSize(width: geometry.size.width), height = geometry.size.height + geometry.safeAreaInsets.bottom
            ZStack(alignment: .top) {
                switch store.phase {
                case .open: stackPage(size, height: height)
                case .empty: WalletEmpty { sheet = .add }.padding(.top, Self.header)
                case .locked, .checking, .broken:
                    WalletGate(phase: store.phase, unlock: unlock, startOver: store.startOver, retry: { store.lock(); unlock() })
                        .padding(.top, Self.header)
                        .transition(.opacity)
                }
                bar
                if let opened { detail(opened, size, height: height) }
                if let flight { FlyingNumber(flight: flight) }
                if let said { WalletSaid(text: said).id(saidCount) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .coordinateSpace(.named(Self.space))
        }
        .overlay { if let full { WalletFull(card: full, image: store.face(full, .front), light: light) { withAnimation(Motion.spring) { self.full = nil } } } }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: AddCardSheet(onAdded: landed).environment(model)
            case .edit(let card): EditCardSheet(card: card) { close() }.environment(model)
            case .copy(let card): MarkedCopySheet(card: card, image: store.face(card, .front)).environment(model)
            }
        }
        .onAppear { CelenganNotes.shared.load(); if scenePhase == .active { unlock() } }
        .onDisappear { shut() }
        .onChange(of: scenePhase) { old, phase in
            if phase == .background { shut() }
            // Back from the background it asks again by itself; a cancelled Face ID doesn't.
            if phase == .active { CelenganNotes.shared.load(); if away { away = false; unlock() } }
        }
        .onChange(of: open) { _, id in
            model.walletCardOpen = id != nil
            if id == nil { tilt.stop() } else { tilt.start() }
        }
    }

    @State private var away = false

    private func shut() {
        away = true
        open = nil; full = nil; sheet = nil; dealt = []; filter = nil; flight = nil; said = nil; angles = [:]; drag = .zero; sideways = nil
        store.lock()
    }

    // MARK: Opening the Wallet

    private func unlock() {
        guard store.phase == .locked else { return }
        Task {
            guard await store.unlock(), store.phase == .open else { return }
            away = false
            WalletShield.shared.start()
            await deal(store.cards)
        }
    }

    /// One after another from below, a tick for each, then a light down the stack.
    private func deal(_ cards: [PocketWalletCard]) async {
        if reduceMotion { withAnimation(.easeOut(duration: 0.25)) { dealt.formUnion(cards.map(\.id)) }; return }
        for (index, card) in cards.enumerated() {
            withAnimation(.spring(response: 0.62, dampingFraction: 0.72).delay(0.05 + Double(index) * 0.058)) { _ = dealt.insert(card.id) }
            sweeps[card.id, default: 0] += 1
        }
        try? await Task.sleep(for: .milliseconds(220))
        for _ in cards { Haptics.select(); try? await Task.sleep(for: .milliseconds(58)) }
    }

    /// A card just added slides into its own place in the stack.
    private func landed(_ cards: [PocketWalletCard]) {
        guard !cards.isEmpty else { return }
        filter = nil
        dealt.formUnion(store.cards.map(\.id).filter { id in !cards.contains { $0.id == id } })
        WalletShield.shared.start()
        Task {
            try? await Task.sleep(for: .milliseconds(380))
            if let first = cards.first, let index = store.cards.firstIndex(where: { $0.id == first.id }) {
                withAnimation(Motion.reveal) { position.scrollTo(y: max(0, CGFloat(index - 2) * 60)) }
                settled = (index, settled.count + 1)
            }
            await deal(cards)
            say(cards.count == 1 ? "Card added" : "\(cards.count) cards added")
        }
    }

    // MARK: The page

    private var bar: some View {
        ZStack {
            Text("Wallet").font(K.sans(17, bold: true)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            HStack {
                round("chevron.left", "Back") { if open != nil { close() } else { model.tab = .shelf } }
                Spacer()
                if let opened { more(opened) } else if store.phase == .open || store.phase == .empty {
                    round("plus", "Add a card") { sheet = .add }.transition(.scale.combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 16).frame(height: Self.header - 4)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: K.bg, location: 0.8), .init(color: K.bg.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 140).offset(y: -76).allowsHitTesting(false)
        }
        .animation(Motion.spring, value: store.phase)
    }

    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { RoundSymbol(symbol: symbol) }.pressable().accessibilityLabel(label)
    }

    private func more(_ card: PocketWalletCard) -> some View {
        let index = store.cards.firstIndex(of: card) ?? 0
        return Menu {
            Button("Edit", systemImage: "pencil") { sheet = .edit(card) }
            Button("Move up", systemImage: "arrow.up") { store.move(card, by: -1); Haptics.select() }.disabled(index == 0)
            Button("Move down", systemImage: "arrow.down") { store.move(card, by: 1); Haptics.select() }.disabled(index == store.cards.count - 1)
        } label: { RoundSymbol(symbol: "ellipsis") }
            .accessibilityLabel("More")
    }

    private func stackPage(_ size: WalletSize, height: CGFloat) -> some View {
        let list = shown, sentence = PocketWalletPresentation.sentence(store.cards, filter: filter, now: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("\(Text(sentence.lead + sentence.value + sentence.after)) \(Text(sentence.rest).foregroundStyle(sentence.tone == .attention ? K.amber : K.muted))")
                        .font(K.sans(27, bold: true)).tracking(-0.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .id(filter?.rawValue ?? "all")
                        .transition(.blurReplace)
                    WalletFilters(filter: filter, kinds: PocketWalletCard.Kind.allCases.filter { kind in store.cards.contains { $0.kind == kind } }) { next in
                        Haptics.select()
                        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { filter = next; position.scrollTo(edge: .top) }
                    }
                }
                .padding(.horizontal, 16).padding(.top, Self.header + 6).padding(.bottom, 18)
                .opacity(open == nil ? 1 : 0).offset(y: open == nil ? 0 : -14)
                .allowsHitTesting(open == nil).accessibilityHidden(open != nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { place.stack = $0 }
                ZStack(alignment: .top) {
                    ForEach(store.cards) { card in slot(card, list, size, height: height) }
                }
                .frame(maxWidth: .infinity)
                .frame(height: max(0, CGFloat(list.count - 1)) * size.step + size.short, alignment: .top)
                .padding(.bottom, 24)
            }
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .scrollDisabled(open != nil)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            place.scrolled = y
            let next = open == nil && !reduceMotion ? max(0, -y) : 0
            if next != pull { pull = next }
        }
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: open)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: store.cards)
    }

    // MARK: A card in the stack

    private struct Spot { var y: CGFloat, scale: CGFloat = 1, delay = 0.0 }

    /// Where a card is now: in the stack, out in front, or tucked away below.
    private func spot(_ card: PocketWalletCard, _ list: [PocketWalletCard], _ size: WalletSize, height: CGFloat) -> Spot {
        guard let index = list.firstIndex(of: card) else {
            let old = store.cards.firstIndex(of: card) ?? 0
            return Spot(y: CGFloat(min(old, 8)) * size.step * 0.6 + 46, scale: 0.9)
        }
        let top = place.scrolled - place.stack
        guard let open, let front = list.firstIndex(where: { $0.id == open }) else {
            let spread = 26 * (1 - exp(-pull / 170)), lifted = pressed.flatMap { id in list.firstIndex { $0.id == id } }
            let nudge: CGFloat = lifted.map { index == $0 ? -12 : index > $0 ? 12 : 0 } ?? 0
            return Spot(y: CGFloat(index) * (size.step + spread) + nudge)
        }
        if index == front {
            let down = sideways == true ? 0 : drag.height
            return Spot(y: top + Self.header + 4 + down, scale: 1 - max(0, down) / 2200)
        }
        let row = min(index < front ? index : index - 1, 4), follow = sideways == true ? 0 : max(0, min(drag.height, 180)) * 0.2
        return Spot(y: top + height - 62 + CGFloat(row) * 11 - follow * (1 + CGFloat(row) * 0.35), scale: 0.9 + CGFloat(row) * 0.02, delay: Double(row) * 0.016)
    }

    private var light: CGPoint { CGPoint(x: 0.7 - tilt.x * 0.55, y: 0.44 - tilt.y * 0.4) }

    private func slot(_ card: PocketWalletCard, _ list: [PocketWalletCard], _ size: WalletSize, height: CGFloat) -> some View {
        let index = list.firstIndex(of: card), isOpen = open == card.id, spot = spot(card, list, size, height: height), frame = size.frame(card, open: isOpen)
        let pulled = isOpen && sideways != true ? max(0, min(drag.height, 200)) * 0.06 : 0
        let turn = (angles[card.id] ?? 0) + (isOpen && sideways == true ? drag.width * 0.62 : 0)
        return Button { press(card) } label: {
            WalletCardView(card: card, front: store.face(card, .front), back: store.face(card, .back), angle: turn,
                           light: isOpen ? light : CGPoint(x: 0.7, y: 0.44), sweep: sweeps[card.id] ?? 0, sweepDelay: isOpen ? 0.3 : 0.55 + Double(index ?? 0) * 0.058)
                .rotation3DEffect(.degrees(isOpen ? tilt.x * 8 : 0), axis: (0, 1, 0), perspective: 0.4)
                .rotation3DEffect(.degrees(isOpen ? -tilt.y * 6 - pulled : 0), axis: (1, 0, 0), perspective: 0.4)
                .modifier(Lifted(trigger: reduceMotion ? 0 : lifts[card.id] ?? 0, lean: 14, grow: 0.03))
                .modifier(Lifted(trigger: reduceMotion ? 0 : flips[card.id] ?? 0, lean: 0, grow: 0.06))
                .frame(width: frame.width, height: frame.height)
                .contentShape(RoundedRectangle(cornerRadius: WalletSize.corner, style: .continuous))
        }
        .buttonStyle(StripPress { down in
            guard open == nil else { return }
            if down { Haptics.tap() }
            withAnimation(Motion.respecting(reduceMotion, down ? .easeOut(duration: 0.14) : Motion.spring)) { pressed = down ? card.id : nil }
        })
        .modifier(Nudged(trigger: reduceMotion ? 0 : settled.count, by: (index ?? 0) > settled.at ? max(2, 10 - CGFloat((index ?? 0) - settled.at) * 1.6) : 0,
                         delay: 0.2 + Double(max(0, (index ?? 0) - settled.at)) * 0.024))
        .modifier(Dealt(here: dealt.contains(card.id)))
        .scaleEffect(spot.scale)
        .offset(y: spot.y)
        .opacity(index == nil ? 0 : 1)
        .animation(Motion.respecting(reduceMotion, Motion.spring.delay(spot.delay)), value: open)
        .zIndex(Double(index ?? -1))
        .allowsHitTesting(index != nil)
        .highPriorityGesture(pulling(card), isEnabled: isOpen)
        .accessibilityLabel(card.name)
        .accessibilityHint(isOpen ? (card.hasBack ? "Turns it over" : "") : "Opens it")
        .accessibilityHidden(index == nil || (open != nil && !isOpen))
        .accessibilityAction(.escape) { if isOpen { close() } }
    }

    private func press(_ card: PocketWalletCard) {
        guard let open else { return show(card) }
        guard open == card.id else { return close() }
        if card.hasBack { flip(card, by: 1) } else { sweeps[card.id, default: 0] += 1 }
    }

    private func show(_ card: PocketWalletCard) {
        Haptics.soft()
        pressed = nil
        drag = .zero; sideways = nil
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { open = card.id }
        lifts[card.id, default: 0] += 1
        sweeps[card.id, default: 0] += 1
    }

    private func close() {
        guard let card = opened else { open = nil; return }
        Haptics.tap()
        settled = (shown.firstIndex(of: card) ?? 0, settled.count + 1)
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) {
            // The nearest whole turn: face up again without spinning back through every flip.
            angles[card.id] = ((angles[card.id] ?? 0) / 360).rounded() * 360
            open = nil; drag = .zero; sideways = nil
        }
    }

    private func flip(_ card: PocketWalletCard, by way: Double) {
        Haptics.soft()
        flips[card.id, default: 0] += 1
        sweeps[card.id, default: 0] += 1
        withAnimation(Motion.respecting(reduceMotion, .spring(response: 0.66, dampingFraction: 0.74))) {
            angles[card.id, default: 0] += 180 * way; drag = .zero; sideways = nil
        }
    }

    /// Sideways turns a card with a back, down puts it away.
    private func pulling(_ card: PocketWalletCard) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let way = sideways ?? (card.hasBack && abs(value.translation.width) > abs(value.translation.height))
                if sideways == nil { sideways = way }
                drag = way ? CGSize(width: value.translation.width, height: 0)
                    : CGSize(width: 0, height: value.translation.height > 0 ? value.translation.height : value.translation.height * 0.25)
            }
            .onEnded { value in
                if sideways == true, abs(value.translation.width) > 70 || abs(value.predictedEndTranslation.width) > 200 {
                    // What the finger already turned counts.
                    angles[card.id, default: 0] += drag.width * 0.62
                    let way: Double = value.translation.width > 0 ? 1 : -1, was = (angles[card.id] ?? 0) - drag.width * 0.62
                    drag = .zero
                    Haptics.soft()
                    flips[card.id, default: 0] += 1
                    withAnimation(Motion.respecting(reduceMotion, .spring(response: 0.6, dampingFraction: 0.74))) { angles[card.id] = was + 180 * way }
                    sideways = nil
                } else if sideways != true, value.translation.height > 90 || value.predictedEndTranslation.height > 260 {
                    close()
                } else {
                    withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { drag = .zero } completion: { if drag == .zero { sideways = nil } }
                }
            }
    }

    // MARK: Under the open card

    private func detail(_ card: PocketWalletCard, _ size: WalletSize, height: CGFloat) -> some View {
        let top = Self.header + 4 + size.frame(card, open: true).height + 20
        return ScrollView {
            WalletDetail(card: card, now: now, cards: store.cards, flip: { flip(card, by: 1) }, full: { withAnimation(Motion.spring) { full = card } },
                         marked: { sheet = .copy(card) }, edit: { sheet = .edit(card) }, copied: copied)
                .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 12)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .frame(height: max(0, height - top - 74))
        .offset(y: top + (sideways == true ? 0 : max(0, drag.height) * 0.5))
        .opacity(sideways == true ? 1 : max(0, 1 - Double(drag.height) / 140))
        .environment(\.firstOpen, true)
        .id(card.id)
        .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12))))
    }

    /// The number itself flies up to where it's said what was copied.
    private func copied(_ what: String, _ text: String, _ from: CGRect) {
        Haptics.success()
        guard !reduceMotion, from != .zero else { return say(what + " copied") }
        let next = WalletFlight(text: text, from: CGPoint(x: from.minX + 40, y: from.midY))
        flight = next
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if flight?.id == next.id { flight = nil }
            say(what + " copied")
        }
    }

    private func say(_ text: String) {
        saidCount += 1
        let mine = saidCount
        withAnimation(Motion.toast) { said = text }
        AccessibilityNotification.Announcement(text).post()
        Task {
            try? await Task.sleep(for: .seconds(1.7))
            if mine == saidCount { withAnimation(Motion.toast) { said = nil } }
        }
    }
}

/// Tells when a finger is on a card in the stack.
private struct StripPress: ButtonStyle {
    let changed: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, down in changed(down) }
    }
}

struct RoundSymbol: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(K.fg)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
            .background(K.card, in: Circle())
            .overlay(Circle().strokeBorder(K.border, lineWidth: 1))
            .contentShape(Circle())
    }
}

/// All, Money, ID, Others: the dark pill slides between them.
private struct WalletFilters: View {
    let filter: PocketWalletCard.Kind?
    let kinds: [PocketWalletCard.Kind]
    let pick: (PocketWalletCard.Kind?) -> Void
    @Namespace private var pill

    var body: some View {
        if kinds.count > 1 {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(kinds, id: \.self) { chip($0.title, $0) }
            }
        }
    }

    private func chip(_ title: String, _ kind: PocketWalletCard.Kind?) -> some View {
        let on = filter == kind
        return Button { if !on { pick(kind) } } label: {
            Text(title).font(K.sans(13, bold: true)).foregroundStyle(on ? K.inverse : K.fg)
                .padding(.horizontal, 15).frame(height: 36)
                .background {
                    if on { Capsule().fill(K.fg).matchedGeometryEffect(id: "pill", in: pill) } else { Capsule().fill(K.track) }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .pressable(haptic: false)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Locked and empty

/// Before Face ID: shapes of cards out of focus. They are not the real ones,
/// which aren't even in memory yet.
private struct WalletGate: View {
    let phase: WalletStore.Phase
    let unlock: () -> Void
    let startOver: () -> Void
    let retry: () -> Void
    @State private var asking = false

    private static let colors: [Color] = [Color(red: 0.85, green: 0.72, blue: 0.55), Color(red: 0.25, green: 0.35, blue: 0.7), Color(red: 0.4, green: 0.65, blue: 0.35),
                                          Color(red: 0.16, green: 0.18, blue: 0.2), Color(red: 0.5, green: 0.7, blue: 0.85), Color(red: 0.75, green: 0.35, blue: 0.3)]

    var body: some View {
        ZStack {
            VStack(spacing: -158) {
                ForEach(Array(Self.colors.enumerated()), id: \.offset) { _, color in
                    RoundedRectangle(cornerRadius: 15, style: .continuous).fill(color.gradient).frame(height: 190)
                }
            }
            .padding(.horizontal, 24).blur(radius: 26).opacity(0.3).accessibilityHidden(true)
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(K.card)
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                    .overlay {
                        Image(systemName: broken == nil ? "faceid" : "lock.trianglebadge.exclamationmark").font(.system(size: 40, weight: .regular))
                            .symbolEffect(.pulse, isActive: phase == .checking)
                    }
                    .frame(width: 84, height: 84).padding(.bottom, 8).accessibilityHidden(true)
                Text(broken == nil ? "Wallet is locked" : "The Wallet can't open").font(K.sans(22, bold: true)).tracking(-0.5)
                Text(broken?.0 ?? "Your cards stay on this iPhone, and only open for you.")
                    .font(K.sans(15)).foregroundStyle(K.fg.opacity(0.86)).multilineTextAlignment(.center).frame(maxWidth: 270)
                Button(broken == nil ? "Unlock" : "Try again", action: broken == nil ? unlock : retry)
                    .buttonStyle(InkCapsule()).disabled(phase == .checking).padding(.top, 12)
                if broken?.1 == true {
                    Button("Start over") { asking = true }.font(K.sans(14, bold: true)).foregroundStyle(K.muted).frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog("Remove every card from the Wallet?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remove them all", role: .destructive, action: startOver)
        } message: { Text("They can't be opened any more. You can add them again after.") }
    }

    private var broken: (String, Bool)? { if case .broken(let why, let lost) = phase { (why, lost) } else { nil } }
}

private struct WalletEmpty: View {
    let add: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(Text("No cards yet.")) \(Text("Add your bank cards, KTP and SIM once, and stop looking for them.").foregroundStyle(K.muted))")
                .font(K.sans(27, bold: true)).tracking(-0.7).fixedSize(horizontal: false, vertical: true)
                .blurFade(index: 0)
            MetalCard(card: PocketWalletCard(kind: .money, name: "Your first card", label: .card), metal: 0, light: CGPoint(x: 0.7, y: 0.44))
                .aspectRatio(1.586, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: WalletSize.corner, style: .continuous))
                .padding(.top, 24).blurFade(index: 1).accessibilityHidden(true)
            Button(action: add) { Label("Add a card", systemImage: "plus").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                .pressable().padding(.top, 20).blurFade(index: 2)
            Text("They're encrypted on this iPhone. Not in a backup, not on your Mac, not online.")
                .font(K.sans(13)).foregroundStyle(K.muted).padding(.top, 14).blurFade(index: 3)
        }
        .padding(.horizontal, 20).padding(.top, 10)
    }
}

struct InkCapsule: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(K.sans(15, bold: true)).foregroundStyle(K.inverse)
            .padding(.horizontal, 30).frame(height: 48).background(K.fg, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(isEnabled ? 1 : 0.45)
            .animation(Motion.spring, value: configuration.isPressed)
    }
}

// MARK: What was copied

struct WalletFlight: Equatable { let id = UUID(); let text: String; let from: CGPoint }

/// A copied number on its way to the top of the screen.
private struct FlyingNumber: View {
    let flight: WalletFlight
    @State private var up = false

    var body: some View {
        GeometryReader { geometry in
            Text(verbatim: flight.text).font(K.sans(14, bold: true)).foregroundStyle(.white).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(height: 34).background(Color(white: 0.07), in: Capsule())
                .scaleEffect(up ? 0.5 : 1).opacity(up ? 0.2 : 1)
                .position(up ? CGPoint(x: geometry.size.width / 2, y: 8) : CGPoint(x: flight.from.x + 30, y: flight.from.y))
                .onAppear { withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: 0.58)) { up = true } }
        }
        .id(flight.id).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct WalletSaid: View {
    let text: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(red: 0.204, green: 0.827, blue: 0.6))
            Text(text).font(K.sans(13, bold: true)).foregroundStyle(.white)
        }
        .padding(.horizontal, 18).frame(height: 38)
        .background(Color(white: 0.07), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .padding(.top, 2)
        .transition(.scale(scale: 0.5, anchor: .top).combined(with: .opacity))
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The card as large as the screen lets it be, on black.
private struct WalletFull: View {
    let card: PocketWalletCard
    let image: UIImage?
    let light: CGPoint
    let close: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let across = card.tall ? min(geometry.size.width - 24, (geometry.size.height - 80) / 1.586) : 0
            let long = card.tall ? across * 1.586 : min(geometry.size.height - 60, (geometry.size.width - 24) * 1.586)
            ZStack {
                Color.black.ignoresSafeArea()
                WalletCardView(card: card, front: image, back: nil, light: light)
                    .frame(width: card.tall ? across : long, height: card.tall ? long : long / 1.586)
                    .rotationEffect(.degrees(card.tall ? 0 : 90))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle()).onTapGesture(perform: close)
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
        .accessibilityElement().accessibilityLabel(card.name + ", full screen").accessibilityAddTraits(.isButton)
        .accessibilityHint("Closes it").accessibilityAction { close() }
        .statusBarHidden()
    }
}

/// Covers the whole app, sheets too, while Pocket isn't in front, so the app
/// switcher never pictures a card.
@MainActor
final class WalletShield {
    static let shared = WalletShield()
    private var window: UIWindow?
    private var watching = false

    func start() {
        guard !watching else { return }
        watching = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { WalletShield.shared.cover() } }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { WalletShield.shared.window = nil } }
    }

    private func cover() {
        guard WalletStore.shared.phase == .open, window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let next = UIWindow(windowScene: scene)
        next.windowLevel = .alert + 1
        next.rootViewController = UIHostingController(rootView: ZStack {
            K.bg.ignoresSafeArea()
            Image(systemName: "lock.fill").font(.system(size: 30, weight: .semibold)).foregroundStyle(K.muted)
        })
        next.isHidden = false
        window = next
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
