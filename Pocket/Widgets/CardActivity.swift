// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import ActivityKit
import AppIntents
import PocketKit
import SwiftUI
import WidgetKit

/// Claude Code's turn, or the Mac's timer, on the Lock Screen. The small
/// shapes are for iPhones with a Dynamic Island.
struct CardActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PocketCardAttributes.self) { context in
            CardView(card: context.isStale ? context.state.stale() : context.state, sessionID: context.attributes.sessionID)
                .activityBackgroundTint(nil)
                .widgetURL(WidgetRoute.url(context.attributes.kind == .claude ? "claude" : "mac"))
        } dynamicIsland: { context in
            let card = context.isStale ? context.state.stale() : context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { CardView(card: card, sessionID: context.attributes.sessionID) }
            } compactLeading: {
                Image(systemName: card.symbol).foregroundStyle(TerminalPalette(.dark).ink(card.tone))
            } compactTrailing: {
                CardClock(card: card).font(.system(size: 13, weight: .semibold, design: .monospaced)).frame(maxWidth: 52)
            } minimal: {
                Image(systemName: card.symbol).foregroundStyle(TerminalPalette(.dark).ink(card.tone))
            }
        }
    }
}

extension TerminalPalette {
    func ink(_ tone: PocketTone) -> Color {
        switch tone {
        case .good: return green
        case .attention, .alert: return amber
        case .progress, .info: return purple
        case .plain: return text
        case .quiet: return dim
        }
    }
}

extension PocketCard {
    var symbol: String {
        switch face {
        case .working, .stopping: return "sparkle"
        case .asks: return "hand.raised.fill"
        case .finished: return "checkmark"
        case .stopped: return "stop.fill"
        case .running, .over: return "timer"
        case .paused: return "pause.fill"
        case .quiet: return "moon.zzz.fill"
        }
    }
}

/// What ticks: a turn counting up, the timer counting down.
struct CardClock: View {
    let card: PocketCard

    var body: some View {
        if let since = card.since {
            Text(since, style: .timer).multilineTextAlignment(.trailing)
        } else if let endsAt = card.endsAt {
            Text(timerInterval: card.heardAt...max(card.heardAt, endsAt), countsDown: true).multilineTextAlignment(.trailing)
        } else if card.face == .paused, let left = card.left {
            Text(PocketPresentation.clock(left))
        }
    }
}

/// The card: at most 160 points high, all iOS gives it.
struct CardView: View {
    @Environment(\.colorScheme) private var scheme
    let card: PocketCard
    let sessionID: String?

    var body: some View {
        let ink = TerminalPalette(scheme), palette = WidgetPalette(scheme)
        let tone = ink.ink(card.tone)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image("PocketIcon").resizable().frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)).accessibilityHidden(true)
                Text(card.who).font(K.sans(13)).foregroundStyle(ink.dim)
                Spacer(minLength: 8)
                Text(card.status).font(K.sans(13, bold: true)).foregroundStyle(tone).contentTransition(.opacity)
            }
            .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(card.title).font(K.sans(21, bold: true)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                if card.since != nil || card.endsAt != nil || card.face == .paused {
                    CardClock(card: card)
                        .font(.system(size: 21, weight: .semibold, design: .monospaced)).tracking(-0.5)
                        .foregroundStyle(tone).lineLimit(1).frame(maxWidth: 104, alignment: .trailing)
                }
            }
            .frame(height: 27).padding(.top, 8)
            if let detail = card.detail {
                Text(detail).font(K.mono(13)).foregroundStyle(ink.dim).lineLimit(1).frame(height: 19)
            }
            if card.total != nil, card.face != .over { progress(ink, palette).padding(.top, 11) }
            buttons(palette).padding(.top, 11)
        }
        .foregroundStyle(palette.fg)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(palette.card)
    }

    @ViewBuilder
    private func progress(_ ink: TerminalPalette, _ palette: WidgetPalette) -> some View {
        let total = card.total ?? 1
        Group {
            if let endsAt = card.endsAt {
                ProgressView(timerInterval: endsAt.addingTimeInterval(-total)...endsAt, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
            } else {
                ProgressView(value: min(1, max(0, (card.left ?? 0) / total)))
            }
        }
        .progressViewStyle(.linear)
        .tint(card.face == .paused ? ink.dim : K.emerald)
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func buttons(_ palette: WidgetPalette) -> some View {
        HStack(spacing: 8) {
            switch card.face {
            case .working:
                if card.canStop {
                    Button(intent: CardButtonIntent(.stop, about: sessionID ?? "")) { label("Stop", palette) }
                } else {
                    Link(destination: WidgetRoute.url("claude")) { label("See it in Pocket", palette) }
                }
            case .asks:
                if let question = card.questionID {
                    Button(intent: CardButtonIntent(.deny, about: question)) { label("Deny", palette) }
                    Button(intent: AllowClaudeIntent(question)) { label("Allow", palette, primary: true) }
                } else {
                    Link(destination: WidgetRoute.url("claude")) { label("See it in Pocket", palette) }
                }
            case .finished, .stopped:
                Link(destination: WidgetRoute.url("claude")) { label("Reply in Pocket", palette) }
            case .quiet:
                Button(intent: CardButtonIntent(.checkAgain)) { label("Check again", palette) }
            case .running:
                Button(intent: CardButtonIntent(.endTimer)) { label("Stop", palette) }
                Button(intent: CardButtonIntent(.pause)) { label("Pause", palette, primary: true) }
            case .paused:
                Button(intent: CardButtonIntent(.endTimer)) { label("Stop", palette) }
                Button(intent: CardButtonIntent(.resume)) { label("Resume", palette, primary: true) }
            case .stopping, .over:
                EmptyView()
            }
        }
        .buttonStyle(.plain)
    }

    private func label(_ text: String, _ palette: WidgetPalette, primary: Bool = false) -> some View {
        Text(text).font(K.sans(14.5, bold: true))
            .foregroundStyle(primary ? palette.card : palette.fg)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(primary ? palette.fg : palette.track, in: Capsule())
            .contentShape(Capsule())
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
