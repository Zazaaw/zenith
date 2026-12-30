// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

extension K {
    /// A big quiet card, a shade warmer than the page.
    static let paper = dynamic(light: Color(red: 0.973, green: 0.969, blue: 0.957), dark: Color(red: 0.098, green: 0.106, blue: 0.110))
    /// The green under white signs, dark enough for them in both themes.
    static let leafDeep = Color(red: 0.043, green: 0.490, blue: 0.357)
}

/// The page a module gets: one big sentence, one plain line, one or two
/// buttons, then one big thing. The title comes into the bar once the
/// sentence has scrolled away.
struct QuietPage<Buttons: View, Content: View>: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let bold: String
    let rest: String
    /// The Shelf, unless the page is inside another.
    var back: (() -> Void)?
    /// Over a picture of its own (Alarm's sky) the bar stays clear until it scrolls.
    var clear = false
    /// The first words' colour over that picture, the picture, and what sits across from Back.
    var ink: Color?
    var backdrop: AnyView?
    var corner: AnyView?
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let content: Content
    @State private var titled = false
    static var header: CGFloat { 60 }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 13) {
                        Text(bold).font(K.sans(43, bold: true)).tracking(-1.6).lineHeight(.exact(points: 45)).contentTransition(.numericText()).foregroundStyle(ink ?? K.fg)
                        if !rest.isEmpty { Text(rest).font(K.sans(16)).foregroundStyle(ink?.opacity(0.85) ?? K.muted).contentTransition(.opacity) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(Motion.respecting(reduceMotion, Motion.spring), value: bold + rest)
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    .blurFade(index: 0)
                    HStack(spacing: 10) { buttons }.padding(.top, 22).blurFade(index: 1)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, Self.header + 6).padding(.bottom, 40)
                .background(alignment: .top) { if let backdrop { backdrop.offset(y: -90) } }
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 70 } action: { _, past in withAnimation(Motion.quick) { titled = past } }
            bar
        }
    }

    private var bar: some View {
        ZStack {
            Text(title).font(K.sans(17, bold: true)).tracking(-0.3).lineLimit(1).padding(.horizontal, 56).accessibilityAddTraits(.isHeader)
                .opacity(titled ? 1 : 0).offset(y: titled || reduceMotion ? 0 : 8)
            HStack {
                Button { if let back { back() } else { model.tab = .shelf } } label: { RoundSymbol(symbol: "chevron.left") }.pressable().accessibilityLabel("Back")
                Spacer()
                if let corner { corner }
            }
        }
        .padding(.horizontal, 16).frame(height: Self.header - 4)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: K.bg, location: 0.8), .init(color: K.bg.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 140).offset(y: -76).allowsHitTesting(false).opacity(clear && !titled ? 0 : 1)
        }
    }
}

/// A heading further down a quiet page.
struct QuietHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(K.sans(27, bold: true)).tracking(-0.8).fixedSize(horizontal: false, vertical: true).padding(.top, 68).padding(.bottom, 16).accessibilityAddTraits(.isHeader) }
}

/// A pill as wide as its words: ink, or a lifted card.
struct QuietPill: ViewModifier {
    var primary = false
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content.font(K.sans(15, bold: true)).lineLimit(1).foregroundStyle(primary ? K.inverse : K.fg)
            .padding(.horizontal, height > 48 ? 22 : 18).frame(height: height)
            .background(primary ? K.fg : K.card, in: Capsule())
            .overlay(Capsule().strokeBorder(primary ? .clear : K.border, lineWidth: 1))
            .contentShape(Capsule()).opacity(isEnabled ? 1 : 0.4)
    }
}

struct QuietButton: View {
    let title: String
    var symbol: String?
    var primary = false
    var height: CGFloat = 52
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace)) }
                Text(title).fixedSize()
            }
            .modifier(QuietPill(primary: primary, height: height))
        }
        .pressable()
    }
}

/// A row's sign: a symbol in a quiet circle.
struct QuietSign: View {
    let symbol: String
    var body: some View { Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(K.fg).frame(width: 48, height: 48).background(K.track, in: Circle()).accessibilityHidden(true) }
}

/// A text field in a sheet, its label above it.
struct QuietField: View {
    let label: String
    var prompt = ""
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(K.sans(14, bold: true)).padding(.horizontal, 4)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(K.muted))
                .font(K.sans(17, bold: keyboard == .numberPad || keyboard == .decimalPad)).monospacedDigit().keyboardType(keyboard).focused($typing)
                .padding(.horizontal, 18).frame(height: 52).background(K.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(typing ? K.fg.opacity(0.5) : K.border, lineWidth: 1))
                .accessibilityLabel(label)
        }
    }
}
/// One choice of a few: ink when it's the one.
struct QuietChip: View {
    let title: String
    var symbol: String?
    let on: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button { Haptics.select(); withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { action() } } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .bold)) }
                Text(title).font(K.sans(14, bold: true)).lineLimit(1)
            }
            .foregroundStyle(on ? K.inverse : K.fg).padding(.horizontal, 15).frame(height: 40).background(on ? K.fg : K.track, in: Capsule()).padding(.vertical, 2).contentShape(Rectangle())
        }
        .pressable(haptic: false).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Side by side, and on to the next line when it's full.
struct QuietFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let spots = place(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(bounds.width, subviews)) { view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: .init(spot.size)) }
    }
    private func place(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        return views.map { view in
            var size = view.sizeThatFits(.unspecified); size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += tall + 4; tall = 0 }
            defer { x += size.width + spacing; tall = max(tall, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

/// A thin line with a dark knob, from 0 to 1.
struct QuietSlider: View {
    @Binding var value: Double
    let label: String
    let said: String
    var body: some View {
        GeometryReader { box in
            let x = 11 + (box.size.width - 22) * min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(K.track).frame(height: 5)
                Circle().fill(K.fg).padding(4).background(K.card, in: Circle()).shadow(color: .black.opacity(0.16), radius: 4, y: 2).frame(width: 26, height: 26).position(x: x, y: box.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value = min(1, max(0, ($0.location.x - 11) / (box.size.width - 22))) })
        }
        .frame(height: 32)
        .accessibilityElement().accessibilityLabel(label).accessibilityValue(said)
        .accessibilityAdjustableAction { value = min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05))) }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
