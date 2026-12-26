// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// The tab bar as Zenith's island, in Liquid Glass: Home, Claude, Mac, the
/// modules pinned from the Shelf, and the Shelf. The selected tab is a
/// solid pill with its name (black in light, white in dark) that slides
/// between tabs, with a dot where something needs a look (amber and pulsing
/// on Claude while it waits or asks, red on Devices when a battery is low,
/// or on the Shelf when Devices isn't pinned). A module opened from the
/// Shelf takes the Shelf's place in the bar while it's open.
///
/// When Claude asks for permission, or finishes a turn and waits, the same
/// piece of glass morphs into a card that says so; folding it away morphs
/// it back. Both shapes share one `glassEffectID`, so iOS melts one into
/// the other instead of cross-fading two panes.
struct IslandBar: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    @Namespace private var pill
    /// Waiting turns folded away here, by session and turn.
    @State private var dismissedWaits: Set<String> = []

    private struct Item: Identifiable {
        let tab: PocketModel.Tab
        let symbol: String
        let title: String
        var id: String { tab.id }
    }

    /// The module open from the Shelf (not pinned), shown in the Shelf's place.
    private var visiting: PocketModuleID? {
        guard case .module(let module) = model.tab, !model.modules.isPinned(module) else { return nil }
        return module
    }

    private var items: [Item] {
        model.barTabs.map { tab in
            switch tab {
            case .home: Item(tab: tab, symbol: "house.fill", title: "Home")
            case .claude: Item(tab: tab, symbol: "sparkles", title: "Claude")
            case .mac: Item(tab: tab, symbol: "macbook", title: "Mac")
            case .module(let module): Item(tab: tab, symbol: module.symbol, title: module.title)
            case .shelf:
                if let module = visiting { Item(tab: tab, symbol: module.symbol, title: module.title) }
                else { Item(tab: tab, symbol: "square.grid.2x2.fill", title: "Shelf") }
            }
        }
    }

    /// What the island is open on, if anything. A question outranks a wait.
    private enum Open: Equatable {
        case question(PocketMacState.AgentQuestion)
        case waiting(PocketClaude.Session)

        var id: String {
            switch self {
            case .question(let question): return "q:" + question.id
            case .waiting(let session): return "w:" + IslandBar.waitKey(session)
            }
        }
    }

    private var open: Open? {
        if let question = model.islandQuestion { return .question(question) }
        if model.tab != .claude, let session = model.waitingSession(), !dismissedWaits.contains(Self.waitKey(session)) {
            return .waiting(session)
        }
        return nil
    }

    nonisolated static func waitKey(_ session: PocketClaude.Session) -> String {
        session.id + "@" + String(Int(session.waitingSince?.timeIntervalSince1970 ?? 0))
    }

    var body: some View {
        let open = open
        GlassEffectContainer(spacing: 18) {
            switch open {
            case .question(let question):
                card { questionCard(question) }
            case .waiting(let session):
                card { waitingCard(session) }
            case nil:
                bar
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .glassEffectID("island", in: glass)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
        }
        .animation(Motion.respecting(reduceMotion, Motion.island), value: open?.id)
        .onChange(of: open?.id) { old, new in
            if new != nil && old == nil { Haptics.soft() }
        }
    }

    /// The open island: the same glass, grown into a rounded card.
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(18)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
            .glassEffectID("island", in: glass)
            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
    }

    private var bar: some View {
        let attention = PocketPresentation.attention(model.state, phone: model.phone, watch: model.watch)
        let asking = model.claude?.sessions.contains { $0.state == .asking } ?? false
        let claudeDot = attention.agents || asking || model.waitingSession() != nil
        let items = items
        let visiting = visiting
        let devicesDot = attention.devices && model.modules.isOn(.devices)
        // Six fit an iPhone's width when the idle ones sit a little closer.
        let slot: CGFloat = items.count > 5 ? 44 : 52
        return HStack(spacing: 0) {
            ForEach(items) { item in
                let tab = item.tab
                let selected = model.tab == tab || (tab == .shelf && visiting != nil)
                Button {
                    if tab == .shelf, visiting != nil { Haptics.select(); model.tab = .shelf; return }
                    guard !selected else { return }
                    Haptics.select()
                    if case .module(let module) = tab { model.open(module) } else { model.tab = tab }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: item.symbol)
                            .font(.system(size: selected ? 16 : 17, weight: selected ? .semibold : .medium))
                            .contentTransition(.symbolEffect(.replace))
                        if selected {
                            Text(item.title).font(K.sans(14, bold: true)).fixedSize()
                                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                        }
                    }
                    .foregroundStyle(selected ? K.inverse : K.muted)
                    .padding(.horizontal, selected ? 16 : 0)
                    .frame(minWidth: slot, minHeight: 44)
                    .background {
                        if selected {
                            Capsule().fill(K.fg).matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if !selected && tab == .claude && claudeDot { dot(K.amber, pulsing: true) }
                        if !selected && tab == .devices && devicesDot { dot(K.red) }
                        if !selected && tab == .shelf && devicesDot && !model.modules.isPinned(.devices) { dot(K.red) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityLabel(item.title)
                .accessibilityValue(!selected && tab == .claude && claudeDot ? "Claude is waiting for you" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(6)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: model.tab)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: model.modules)
    }

    private func dot(_ color: Color, pulsing: Bool = false) -> some View {
        AttentionDot(color: color, pulsing: pulsing).offset(x: -10, y: 6)
            .transition(.scale.combined(with: .opacity))
    }

    // MARK: Cards

    private func questionCard(_ question: PocketMacState.AgentQuestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                badge
                VStack(alignment: .leading, spacing: 1) {
                    Text("Claude · \(question.project)").font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                    Text(PocketPresentation.questionTitle(question)).font(K.sans(17, bold: true))
                    if let detail = PocketPresentation.questionDetail(question) {
                        Text(detail).font(K.sans(15)).foregroundStyle(K.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    fold { model.collapseIsland() }
                    Text(PocketPresentation.ago(question.askedAt, now: Date()).replacingOccurrences(of: " ago", with: ""))
                        .font(K.mono(11)).foregroundStyle(K.faint)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                model.tab = .claude
                model.collapseIsland()
            }
            AnswerButtons(question: question, compact: true)
        }
    }

    private func waitingCard(_ session: PocketClaude.Session) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                badge
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude · \(session.project)").font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                    Text("Claude is waiting for you").font(K.sans(17, bold: true))
                    if let message = session.lastMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
                        Text(message).font(K.sans(14)).foregroundStyle(K.muted).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    fold { dismissedWaits.insert(Self.waitKey(session)) }
                    if let since = session.waitingSince {
                        Text(PocketPresentation.ago(since, now: Date()).replacingOccurrences(of: " ago", with: ""))
                            .font(K.mono(11)).foregroundStyle(K.faint)
                    }
                }
            }
            HStack(spacing: 8) {
                PillButton(title: "Later", compact: true) { dismissedWaits.insert(Self.waitKey(session)) }
                PillButton(title: "Open Claude", primary: true, compact: true) {
                    dismissedWaits.insert(Self.waitKey(session))
                    model.tab = .claude
                }
            }
        }
    }

    private var badge: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(K.amber.opacity(0.16))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(K.amber.opacity(0.25), lineWidth: 1))
            .overlay(Image(systemName: "sparkle").font(.system(size: 15, weight: .bold)).foregroundStyle(K.amber)
                .symbolEffect(.breathe, options: .repeating))
            .frame(width: 36, height: 36)
    }

    private func fold(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(K.muted)
                .frame(width: 28, height: 28).background(K.track, in: Circle())
        }
        .pressable()
        .accessibilityLabel("Close")
    }
}

/// A tab's "needs a look" dot. Pulsing, a ring swells out of it and fades
/// every couple of seconds, like a heartbeat; still under Reduce Motion.
/// The ring runs in its own keyframe timeline, so the bar's springs and the
/// dot's own entrance don't bend it.
private struct AttentionDot: View {
    let color: Color
    var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .shadow(color: color.opacity(0.8), radius: 4)
            .background {
                if pulsing && !reduceMotion {
                    Circle().strokeBorder(color, lineWidth: 1.5)
                        .frame(width: 7, height: 7)
                        .keyframeAnimator(initialValue: 0.0, repeating: true) { ring, t in
                            ring.scaleEffect(1 + 1.6 * t).opacity(0.9 * (1 - t))
                        } keyframes: { _ in
                            LinearKeyframe(1.0, duration: 1.3, timingCurve: .easeOut)
                            LinearKeyframe(1.0, duration: 0.8)
                        }
                }
            }
    }
}

/// Deny and Allow, and what the Mac said back. Only a question Zenith marks
/// answerable gets the buttons (the Mac's own dialog stays open meanwhile);
/// otherwise the line says where to answer it. Allow asks for Face ID first:
/// it lets Claude Code act on the Mac.
struct AnswerButtons: View {
    @Environment(PocketModel.self) private var model
    let question: PocketMacState.AgentQuestion
    var compact = false
    var now = Date()

    @State private var checking = false

    var body: some View {
        let busy = model.answering.contains(question.id) || checking
        let blocker = PocketPresentation.answerBlocker(question, reachable: model.canControl(now: now), now: now)
        let said = model.answers[question.id]
        VStack(alignment: .leading, spacing: 8) {
            if blocker == nil || said != nil {
                HStack(spacing: 8) {
                    PillButton(title: "Deny", compact: compact) { model.answer(question, allow: false) }
                    PillButton(title: "Allow", primary: true, compact: compact) { allow() }
                }
                .disabled(busy || blocker != nil)
            }
            Text(said ?? (busy ? "Asking your Mac…" : blocker ?? waits))
                .font(K.mono(11)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(Motion.quick, value: said)
        }
    }

    /// "Your Mac's dialog is open too · waits until 14:32".
    private var waits: String {
        guard let deadline = question.answerDeadline else { return "Your Mac's dialog is open too." }
        return "Your Mac's dialog is open too · waits until " + deadline.formatted(date: .omitted, time: .shortened)
    }

    private func allow() {
        checking = true
        Task {
            let outcome = await OwnerCheck.confirm(reason: "Let Claude Code go ahead on your Mac")
            checking = false
            switch outcome {
            case .passed: model.answer(question, allow: true)
            case .cancelled: break
            case .unavailable(let why): model.show(why, ok: false)
            }
        }
    }
}
