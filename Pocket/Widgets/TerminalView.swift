// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppIntents
import PocketKit
import SwiftUI
import WidgetKit

/// Terminal's own colours, light and dark, each readable on its background
/// (at least 4.5 to 1). The Live Activity borrows its status inks.
struct TerminalPalette {
    let bg, text, dim, bar, green, amber, purple: Color
    let lights: [Color]

    init(_ scheme: ColorScheme, tinted: Bool = false) {
        if tinted {
            // Tinted and clear Home Screens keep only how opaque a thing is.
            bg = .white.opacity(0.2); text = .white; dim = .white.opacity(0.82); bar = .white.opacity(0.12)
            green = .white; amber = .white; purple = .white
            lights = Array(repeating: .white.opacity(0.75), count: 3)
            return
        }
        let dark = scheme == .dark
        bg = dark ? Self.hex(0x1C1C1E) : .white
        text = dark ? Self.hex(0xF2F2F4) : Self.hex(0x1D1D1F)
        dim = dark ? Self.hex(0x9B9BA3) : Self.hex(0x62626A)
        bar = dark ? Self.hex(0x2A2A2D) : Self.hex(0xECECEE)
        green = dark ? Self.hex(0x4CD471) : Self.hex(0x1F7A37)
        amber = dark ? Self.hex(0xF0B04A) : Self.hex(0x8D5300)
        purple = dark ? Self.hex(0xC79BFF) : Self.hex(0x7A35C9)
        lights = [Self.hex(0xFF5F57), Self.hex(0xFEBC2E), Self.hex(0x28C840)]
    }

    static func hex(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    func color(_ tone: PocketTerminal.Tone) -> Color {
        switch tone {
        case .plain: return text
        case .dim: return dim
        case .good: return green
        case .attention: return amber
        case .progress: return purple
        }
    }
}

struct TerminalView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorScheme) private var scheme
    let entry: TerminalEntry

    var body: some View {
        TerminalWindow(entry: entry, size: family == .systemSmall ? .small : family == .systemLarge ? .large : .medium,
                       palette: TerminalPalette(scheme, tinted: mode != .fullColor))
            .containerBackground(TerminalPalette(scheme).bg, for: .widget)
            .widgetURL(WidgetRoute.url(family == .systemMedium && entry.tab != .phone ? entry.tab.rawValue : "home"))
    }
}

/// The window itself: three lights, tabs where there is room, and the lines.
struct TerminalWindow: View {
    enum Size { case small, medium, large }
    let entry: TerminalEntry
    let size: Size
    let palette: TerminalPalette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(palette.lights[index]).frame(width: 11, height: 11).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                if size == .medium { tabs }
            }
            .padding(.leading, 16).padding(.trailing, 8)
            .frame(height: 32)
            .background(palette.bar)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, size == .small ? 14 : 16).padding(.vertical, size == .small ? 10 : 7)
        }
        .foregroundStyle(palette.text)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(PocketTerminal.Tab.allCases, id: \.self) { tab in
                let on = entry.tab == tab
                Button(intent: TerminalTabIntent(tab)) {
                    Text(tab.title).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(on ? palette.text : palette.dim)
                        .padding(.horizontal, 11).frame(height: 24)
                        .background(on ? palette.bg : .clear, in: Capsule())
                        .frame(height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch size {
        case .small:
            let (above, below) = PocketTerminal.small(entry.phone, now: entry.date)
            VStack(alignment: .leading, spacing: 0) {
                lines(above, height: 18)
                Text(midnight, style: .timer)
                    .font(.system(size: 22, design: .monospaced)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(height: 27)
                lines(below, height: 18)
            }
        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                switch entry.tab {
                case .phone: lines(phone, height: 16)
                case .mac: lines(mac, height: 16)
                case .claude:
                    lines(claude, height: 16)
                    if PocketTerminal.canFollow(entry.snapshot, now: entry.date) { follow }
                }
            }
            .id(entry.tab)
            .transition(.opacity)
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                lines(phone + [[]] + mac.prefix(4) + [[]] + claude.prefix(3), height: 18)
                HStack(spacing: 7.5) {
                    row([.text("p441z ~ %", .dim)], height: 18)
                    Rectangle().fill(palette.dim).frame(width: 7, height: 14).accessibilityHidden(true)
                }
                .fixedSize()
            }
        }
    }

    private var phone: [PocketTerminal.Line] { PocketTerminal.phone(entry.phone, now: entry.date) }
    private var mac: [PocketTerminal.Line] { PocketTerminal.mac(entry.snapshot, paired: entry.paired, now: entry.date) }
    private var claude: [PocketTerminal.Line] { PocketTerminal.claude(entry.snapshot, paired: entry.paired, now: entry.date) }

    private var midnight: Date { Calendar.current.startOfDay(for: entry.date) }

    private func lines(_ lines: [PocketTerminal.Line], height: CGFloat) -> some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line, height: height) }
    }

    private func row(_ line: PocketTerminal.Line, height: CGFloat) -> some View {
        line.reduce(Text("")) { text, part in Text("\(text)\(piece(part))") }
            .font(.system(size: 12.5, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(height: height, alignment: .leading)
    }

    private func piece(_ part: PocketTerminal.Part) -> Text {
        switch part {
        case .text(let text, let tone): return Text(text).foregroundStyle(palette.color(tone))
        // iOS ticks these by itself: the time of day is how long since midnight.
        case .clock: return Text(midnight, style: .timer)
        case .since(let date, let tone): return Text(date, style: .timer).foregroundStyle(palette.color(tone))
        }
    }

    private var follow: some View {
        Button(intent: FollowClaudeIntent()) {
            HStack(spacing: 6) {
                Image(systemName: entry.follows ? "checkmark" : "bell.fill").font(.system(size: 11, weight: .semibold))
                Text(entry.follows ? "On the lock screen" : "Follow on the lock screen").font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12).frame(height: 26)
            .background(palette.bar, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(entry.follows)
        .padding(.top, 5)
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
