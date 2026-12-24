// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Every module in one place, as tiles in the Shelf's order: a green dot
/// when on, a pin when it's in the island bar. A tap opens it; holding one
/// pins, unpins, or turns it on or off. Pocket's Settings orders them.
struct ShelfView: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        let prefs = model.modules
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Shelf", badge: nil, sentence: sentence(prefs), onSettings: { model.showingSettings = true })
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Modules", trailing: "hold to pin")
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Array(prefs.order.enumerated()), id: \.element) { index, module in
                        ShelfTile(module: module, on: prefs.isOn(module), pinned: prefs.isPinned(module),
                                  caption: model.caption(module))
                            .blurFade(index: index, base: 0.15)
                    }
                    ShelfMoreTile { model.showingSettings = true }
                        .blurFade(index: prefs.order.count, base: 0.15)
                }
            }
            .padding(.horizontal, 20).padding(.top, 24)
            .animation(Motion.spring, value: prefs)
        }
    }

    private func sentence(_ prefs: PocketModulePrefs) -> PocketSentence {
        let total = prefs.order.count, on = prefs.on.count, pinned = prefs.pinned.count
        let island = pinned == 0 ? "none in your island" : "\(pinned) in your island"
        let rest = on == total ? "all on and \(island)." : "\(on) on and \(island)."
        return PocketSentence(lead: "", value: "\(total) modules", after: ",", rest: rest, tone: .plain)
    }
}

/// One module on the Shelf.
private struct ShelfTile: View {
    @Environment(PocketModel.self) private var model
    let module: PocketModuleID
    let on: Bool
    let pinned: Bool
    let caption: String

    var body: some View {
        Button { model.open(module) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ModuleIcon(module: module, size: 44, dimmed: !on)
                    Spacer()
                    HStack(spacing: 8) {
                        if pinned {
                            Image(systemName: "pin.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(K.muted)
                                .rotationEffect(.degrees(35))
                                .transition(.scale.combined(with: .opacity))
                        }
                        Circle().fill(on ? K.emerald : K.dot).frame(width: 7, height: 7)
                            .shadow(color: on ? K.emerald.opacity(0.7) : .clear, radius: 4)
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 18)
                Text(module.title).font(K.sans(17, bold: true)).foregroundStyle(on ? K.fg : K.muted).lineLimit(1)
                Text(caption).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1).padding(.top, 2)
                    .contentTransition(.opacity)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
            .surface(radius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .pressable()
        .contextMenu {
            if on {
                Button(pinned ? "Unpin from Island" : "Pin to Island", systemImage: pinned ? "pin.slash" : "pin") {
                    model.pin(module, !pinned)
                }
            }
            Button(on ? "Turn Off" : "Turn On", systemImage: on ? "power" : "power.circle") {
                model.setModule(module, on: !on)
            }
        }
        .accessibilityLabel(module.title)
        .accessibilityValue([on ? "On" : "Off", pinned ? "pinned to the island" : nil, caption]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(on ? "Opens \(module.title)" : "Opens the Shelf. Turn it on first.")
        .accessibilityActions {
            if on { Button(pinned ? "Unpin from Island" : "Pin to Island") { model.pin(module, !pinned) } }
            Button(on ? "Turn Off" : "Turn On") { model.setModule(module, on: !on) }
        }
    }
}

/// The Shelf's last tile: where new modules will land, and a way to
/// Settings, where the order is changed.
private struct ShelfMoreTile: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(K.faint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .overlay(Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(K.faint))
                    .frame(width: 44, height: 44)
                Spacer(minLength: 18)
                Text("More soon").font(K.sans(17, bold: true)).foregroundStyle(K.muted).lineLimit(1)
                Text("order in Settings").font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1).padding(.top, 2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(K.border, style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .pressable()
        .accessibilityLabel("More modules")
        .accessibilityHint("New modules land on the Shelf. Opens Settings, where the order is changed.")
    }
}

/// A module's icon: its symbol in its colour, on a tinted rounded square.
struct ModuleIcon: View {
    let module: PocketModuleID
    var size: CGFloat = 36
    var dimmed = false

    var body: some View {
        let tint = dimmed ? K.faint : module.tint
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(tint.opacity(0.14))
            .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1))
            .overlay(Image(systemName: module.symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(tint))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
