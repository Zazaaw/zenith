// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// The old ones, one card at a time: left lets it go, right keeps it. Nothing
/// is deleted until the end, and iOS asks once more.
struct ScreensDeck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date
    /// How many went.
    let close: (Int) -> Void
    typealias Words = PocketScreensPresentation

    @State private var queue: [PocketScreen]
    @State private var done: [(screen: PocketScreen, keep: Bool)] = []
    /// Taken back on the last page.
    @State private var saved: Set<String> = []
    @State private var pull: CGFloat = 0
    @State private var gone: (id: String, keep: Bool)?
    @State private var falling = false
    @State private var busy = false
    /// A sitting, not a chore.
    private static let sitting = 30

    init(all: [PocketScreen], now: Date, close: @escaping (Int) -> Void) {
        self.now = now; self.close = close
        _queue = State(initialValue: Array(all.sorted { $0.taken < $1.taken }.prefix(Self.sitting)))
    }

    private var bin: [PocketScreen] { done.filter { !$0.keep }.map(\.screen) }
    private var leaving: Set<String> { Set(bin.map(\.id)).subtracting(saved) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(queue.isEmpty ? "" : "\(queue.count) left").font(K.sans(17, bold: true)).tracking(-0.3).monospacedDigit().contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                HStack {
                    Button { finish(0) } label: { RoundSymbol(symbol: "xmark") }.pressable().accessibilityLabel("Close")
                    Spacer()
                    if !queue.isEmpty, !done.isEmpty { Button(action: undo) { RoundSymbol(symbol: "arrow.uturn.backward") }.pressable().accessibilityLabel("Undo").transition(.scale.combined(with: .opacity)) }
                }
            }
            .frame(height: 56)
            if queue.isEmpty { end.transition(.opacity) } else { cards.transition(.opacity) }
        }
        .foregroundStyle(K.fg).padding(.horizontal, 16).background(K.bg.ignoresSafeArea())
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: queue.count)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.screens)) { note in
            if note.object as? String == "end" { done = queue.map { ($0, false) }; queue = [] }
        }
        #endif
    }

    // MARK: The cards

    private var cards: some View {
        VStack(spacing: 0) {
            GeometryReader { box in
                let tall = min(box.size.height - 26, 500), wide = tall / ScreenPicture.shape
                ZStack {
                    ForEach(Array(queue.prefix(3).enumerated().reversed()), id: \.element.id) { depth, screen in
                        ScreenPicture(id: screen.id, width: 300, corner: 30).frame(width: wide, height: tall)
                            .shadow(color: .black.opacity(depth == 0 ? 0.14 : 0.06), radius: 22, y: 14)
                            .scaleEffect(1 - CGFloat(depth) * 0.05, anchor: .bottom).offset(y: CGFloat(depth) * 11)
                            .rotationEffect(.degrees(depth == 0 ? Double(pull) * 0.05 : 0)).offset(x: depth == 0 ? pull : 0)
                            .transition(.asymmetric(insertion: .opacity, removal: away))
                            .accessibilityHidden(depth > 0).accessibilityLabel(screen.title)
                    }
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4).onChanged { drag in
                    let was = side; pull = drag.translation.width
                    if side != was, side != nil { Haptics.select() }
                }.onEnded { drag in
                    if abs(drag.translation.width) > 90 || abs(drag.predictedEndTranslation.width) > 260 { decide(drag.translation.width > 0) } else { withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { pull = 0 } }
                })
            }
            .padding(.top, 6)
            if let first = queue.first {
                VStack(spacing: 2) {
                    Text(Words.old(first, now: now) ?? "").font(K.sans(23, bold: true)).tracking(-0.6)
                    Text(first.title).font(K.sans(16)).foregroundStyle(K.muted).lineLimit(2).multilineTextAlignment(.center)
                }
                .frame(height: 78, alignment: .top).id(first.id).transition(.opacity).padding(.top, 14)
            }
            HStack(spacing: 8) {
                choice("Let it go", "trash", on: side == false) { decide(false) }
                choice("Keep", "heart", on: side == true) { decide(true) }
            }
            .padding(.top, 10).padding(.bottom, 12)
        }
    }

    /// Where the finger is taking it: true keeps.
    private var side: Bool? { pull < -50 ? false : pull > 50 ? true : nil }

    private var away: AnyTransition {
        let keep = gone?.keep ?? false
        return reduceMotion ? .opacity : .offset(x: keep ? 420 : -420, y: 20).combined(with: .opacity)
    }

    private func choice(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)); Text(title).font(K.sans(15, bold: true)) }
                .foregroundStyle(on ? K.inverse : K.fg).frame(maxWidth: .infinity).frame(height: 52).background(on ? K.fg : K.track, in: Capsule()).contentShape(Capsule())
                .scaleEffect(on && !reduceMotion ? 1.04 : 1).animation(Motion.quick, value: on)
        }
        .pressable()
    }

    private func decide(_ keep: Bool) {
        guard let first = queue.first else { return }
        Haptics.tap()
        gone = (first.id, keep)
        // The removal has to know its side before the card goes.
        Task { @MainActor in
            withAnimation(Motion.respecting(reduceMotion, .spring(response: 0.4, dampingFraction: 0.86))) {
                done.append((first, keep)); queue.removeFirst(); pull = 0
            }
        }
    }

    private func undo() {
        guard let last = done.last else { return }
        Haptics.select()
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { done.removeLast(); queue.insert(last.screen, at: 0) }
    }

    // MARK: The last page

    private var end: some View {
        let count = leaving.count
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("\(Text(count == 0 ? "You kept them all." : "\(count) can go.").foregroundStyle(K.fg)) \(Text(count == 0 ? "They won't come up again." : "Tap one to keep it after all.").foregroundStyle(K.muted))")
                        .font(K.sans(30, bold: true)).tracking(-1).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(Array(bin.enumerated()), id: \.element.id) { index, screen in
                            let off = saved.contains(screen.id)
                            Button {
                                Haptics.select()
                                withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { if off { saved.remove(screen.id) } else { saved.insert(screen.id) } }
                            } label: {
                                ScreenPicture(id: screen.id, width: 84, corner: 12).aspectRatio(1 / ScreenPicture.shape, contentMode: .fit).opacity(off ? 0.3 : 1)
                                    .overlay { if off { Image(systemName: "heart.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(K.fg).transition(.scale.combined(with: .opacity)) } }
                            }
                            .pressable(haptic: false)
                            .offset(y: falling && !off && !reduceMotion ? 900 : 0).rotationEffect(.degrees(falling && !off && !reduceMotion ? (index.isMultiple(of: 2) ? 14 : -12) : 0)).opacity(falling && !off ? 0 : 1)
                            .animation(Motion.respecting(reduceMotion, .easeIn(duration: 0.55).delay(Double(index % 9) * 0.03)), value: falling)
                            .accessibilityLabel(screen.title).accessibilityValue(off ? "Kept" : "Goes")
                        }
                    }
                }
                .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 20)
            }
            .scrollIndicators(.hidden).scrollClipDisabled(falling)
            Button { count == 0 ? finish(0) : burn() } label: {
                HStack(spacing: 8) { if count > 0 { Image(systemName: "trash").font(.system(size: 15, weight: .semibold)) }; Text(count == 0 ? "Done" : "Delete \(Words.count(count))").font(K.sans(15, bold: true)).contentTransition(.numericText()) }.modifier(WideCapsule(primary: true))
            }
            .pressable().disabled(busy).padding(.bottom, count == 0 ? 12 : 6)
            if count > 0 { Text("They stay in Recently Deleted for 30 days.").font(K.sans(14)).foregroundStyle(K.muted).frame(maxWidth: .infinity).padding(.bottom, 12) }
        }
    }

    private func burn() {
        let ids = leaving
        busy = true
        Task {
            guard await ScreensStore.shared.delete(ids) else { busy = false; return }
            falling = true
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.25 : 0.8))
            finish(ids.count)
        }
    }

    /// Those kept don't come up again, even when it's left halfway.
    private func finish(_ count: Int) {
        ScreensStore.shared.keep(Set(done.filter(\.keep).map(\.screen.id)).union(saved))
        close(count)
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
