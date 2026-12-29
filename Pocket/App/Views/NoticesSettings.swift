// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UIKit

/// Settings → Notifications: six kinds, each with a switch, and its choices
/// under it when the row is pressed; then whether they say names and numbers.
struct NoticesSettingsSection: View {
    @State private var notices = PocketNotices.shared
    @State private var open: PocketAlertSettings.Kind?
    @Environment(\.openURL) private var openURL

    private var blocked: Bool { notices.permission == .denied }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Notifications", trailing: "tap a row to change it")
            if blocked { blockedCard }
            Group {
                Rows {
                    ForEach(PocketAlertSettings.Kind.allCases, id: \.self) { kind in
                        row(kind, divider: kind != PocketAlertSettings.Kind.allCases.last)
                    }
                    Rectangle().fill(K.border).frame(height: 1)
                    head("eye.slash", K.muted, "Hide details", "no names or numbers in alerts",
                         isOn: Binding(get: { notices.settings.hidesDetails }, set: { notices.settings.hidesDetails = $0 }))
                }
            }
            .opacity(blocked ? 0.45 : 1).disabled(blocked)
            Text("Pocket tells you about \(notices.settings.count). Recaps use the last numbers your Mac sent. Alerts from the Mac are quick when it's nearby, and can be late when you're out.")
                .font(K.sans(13)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .animation(Motion.spring, value: open)
        .animation(Motion.quick, value: notices.settings)
    }

    private var blockedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("iOS is blocking Pocket's notifications").font(K.sans(15, bold: true))
            Text("Turn them on in iPhone Settings. Your choices below are kept.").font(K.sans(13)).foregroundStyle(K.muted)
            PillButton(title: "Open iPhone Settings", primary: true) {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            .padding(.top, 4)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .surface(radius: 18, tint: K.amber)
    }

    private func row(_ kind: PocketAlertSettings.Kind, divider: Bool) -> some View {
        let on = notices.settings.on.contains(kind), isOpen = open == kind && on
        return VStack(spacing: 0) {
            head(kind.symbol, kind.tint, kind.title, notices.settings.summary(kind), isOn: Binding(get: { on }, set: { next in
                if next { notices.settings.on.insert(kind); open = kind } else { notices.settings.on.remove(kind) }
            })) {
                guard on else { return }
                Haptics.select()
                open = isOpen ? nil : kind
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { choices(kind) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 58).padding(.trailing, 14).padding(.bottom, 14)
                    .transition(.opacity)
            }
            if divider { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 58) }
        }
        .clipped()
    }

    private func head(_ symbol: String, _ tint: Color, _ title: String, _ detail: String, isOn: Binding<Bool>, press: (() -> Void)? = nil) -> some View {
        HStack(spacing: 12) {
            Button { press?() } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1))
                        .overlay(Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint))
                        .frame(width: 32, height: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                        Text(detail).font(K.mono(11)).foregroundStyle(K.muted).lineLimit(2).multilineTextAlignment(.leading)
                            .contentTransition(.opacity)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).allowsHitTesting(press != nil)
            Toggle(title, isOn: isOn).labelsHidden().tint(K.emerald)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    @ViewBuilder
    private func choices(_ kind: PocketAlertSettings.Kind) -> some View {
        let settings = notices.settings
        switch kind {
        case .night:
            chips(PocketAlertSettings.nightChoices, title: PocketAlertSettings.time, on: { settings.night == $0 }) { notices.settings.night = $0 }
        case .week:
            chips(PocketAlertSettings.WeekTime.allCases, title: \.title, on: { settings.week == $0 }) { notices.settings.week = $0 }
        case .prayer:
            chips(PocketAlertSettings.prayerChoices, title: { $0 == 0 ? "On time" : "\($0) min before" }, on: { settings.prayer == $0 }) { notices.settings.prayer = $0 }
        case .look:
            chips(PocketAlertSettings.Look.allCases, title: \.rawValue.capitalized, on: settings.look.contains) { notices.settings.look.formSymmetricDifference([$0]) }
            hint("You get one alert when a site goes down and one when it's back. Nothing in between.")
        case .claude:
            chips([false, true], title: { $0 ? "Always" : "Only when I'm away" }, on: { settings.claudeAlways == $0 }) { notices.settings.claudeAlways = $0 }
            hint("Away means the Mac is locked or hasn't been touched for 2 minutes.")
        case .meter:
            chips(PocketAlertSettings.meterMorningChoices, title: PocketAlertSettings.time, on: { settings.meterMorning == $0 }) { notices.settings.meterMorning = $0 }
            chips(PocketAlertSettings.meterEveningChoices, title: PocketAlertSettings.time, on: { settings.meterEvening == $0 }) { notices.settings.meterEvening = $0 }
            hint("Two readings a day show what the night uses and what the day uses.")
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(K.sans(12.5)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func chips<Value: Hashable>(_ values: [Value], title: @escaping (Value) -> String, on: @escaping (Value) -> Bool,
                                        pick: @escaping (Value) -> Void) -> some View {
        ChipFlow(spacing: 6) {
            ForEach(values, id: \.self) { value in
                let selected = on(value)
                Button {
                    Haptics.select()
                    pick(value)
                } label: {
                    Text(title(value)).font(K.sans(13, bold: true)).foregroundStyle(selected ? K.inverse : K.fg)
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(selected ? K.fg : K.track, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private extension PocketAlertSettings.Kind {
    var title: String {
        switch self {
        case .night: return "Night recap"
        case .week: return "Weekly recap"
        case .prayer: return "Prayer times"
        case .look: return "Needs a look"
        case .claude: return "Claude"
        case .meter: return "Meter reading"
        }
    }

    var symbol: String {
        switch self {
        case .night: return "moon.fill"
        case .week: return "chart.bar.fill"
        case .prayer: return "moon.stars.fill"
        case .look: return "exclamationmark.triangle.fill"
        case .claude: return "sparkle"
        case .meter: return "bolt.fill"
        }
    }

    var tint: Color {
        switch self {
        case .night, .claude: return K.purple
        case .week: return K.emerald
        case .prayer: return K.blue
        case .look, .meter: return K.amber
        }
    }
}

/// Chips side by side, on to the next line when they run out of room.
private struct ChipFlow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let spots = spots(subviews, width: width)
        return CGSize(width: proposal.width ?? spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, spots(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: .unspecified)
        }
    }

    private func spots(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            defer { x += size.width + spacing; row = max(row, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
