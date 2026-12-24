// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Settings → Modules: each module on or off, pinned or not, in the
/// Shelf's order (drag a row by its handle to move it).
struct ModulesSettingsSection: View {
    @Environment(PocketModel.self) private var model
    @State private var dragging: PocketModuleID?

    var body: some View {
        let prefs = model.modules
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Modules", trailing: "drag to order")
            Rows {
                ForEach(Array(prefs.order.enumerated()), id: \.element) { index, module in
                    row(module, prefs: prefs, index: index, last: index == prefs.order.count - 1)
                }
            }
            .animation(Motion.spring, value: prefs)
            Text("Pin up to \(PocketModulePrefs.maxPins) to the island bar. The rest wait on the Shelf.")
                .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private func row(_ module: PocketModuleID, prefs: PocketModulePrefs, index: Int, last: Bool) -> some View {
        let on = prefs.isOn(module), pinned = prefs.isPinned(module)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .semibold)).foregroundStyle(K.faint)
                    .frame(width: 18, height: 32).contentShape(Rectangle())
                    .draggable(module.rawValue) {
                        ModuleIcon(module: module, size: 40).onAppear { dragging = module }
                    }
                    .accessibilityHidden(true)
                ModuleIcon(module: module, size: 32, dimmed: !on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(module.title).font(K.sans(15, bold: true)).lineLimit(1)
                    // Two lines when it must: a caption cut mid-word says nothing.
                    Text(model.caption(module)).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { model.pin(module, !pinned) } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(pinned ? K.fg : K.faint)
                        .frame(width: 32, height: 32).background(pinned ? K.track : .clear, in: Circle())
                }
                .pressable()
                .disabled(!on)
                .opacity(on ? 1 : 0.4)
                .accessibilityLabel(pinned ? "Unpin \(module.title) from the island" : "Pin \(module.title) to the island")
                Toggle(module.title, isOn: Binding(get: { on }, set: { model.setModule(module, on: $0) }))
                    .labelsHidden().tint(K.emerald)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(dragging == module ? K.wash : .clear)
            if !last { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 88) }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            dragging = nil
            guard let raw = items.first, let moved = PocketModuleID(rawValue: raw), moved != module else { return false }
            Haptics.select()
            model.moveModule(moved, to: index)
            return true
        } isTargeted: { over in
            if over, let dragging, dragging != module { Haptics.soft() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if index > 0 { Button("Move Up") { model.moveModule(module, to: index - 1) } }
            if !last { Button("Move Down") { model.moveModule(module, to: index + 1) } }
        }
    }
}

/// Settings → On the Mac: the Zenith settings the Mac lets this iPhone
/// switch. Changed here or on the Mac, both show the same.
struct MacSettingsSection: View {
    @Environment(PocketModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "On the Mac", trailing: model.heardAt.map {
                "synced " + PocketDemo.shown($0).formatted(date: .omitted, time: .shortened)
            })
            if let toggles = model.state?.settings?.toggles, !toggles.isEmpty {
                Rows {
                    ForEach(Array(toggles.enumerated()), id: \.element.id) { index, toggle in
                        row(toggle, divider: index < toggles.count - 1)
                    }
                }
                .disabled(!model.canControl())
                .animation(Motion.spring, value: toggles)
                Text(model.controlProblem() ?? "Change it here or on the Mac, both stay the same.")
                    .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            } else {
                Text(model.state == nil
                     ? "Once your Mac is heard, a few of Zenith's settings show here."
                     : "Your Mac doesn't share its settings. Update Zenith, or turn on “Let the phone change some settings” in Zenith's iPhone & Watch settings.")
                    .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surface(radius: 18)
            }
        }
    }

    private func row(_ toggle: PocketMacSettings.Toggle, divider: Bool) -> some View {
        let tint = K.named(toggle.tint)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1))
                    .overlay(Image(systemName: toggle.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint))
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(toggle.title).font(K.sans(15, bold: true)).lineLimit(1)
                    Text(toggle.detail).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                Toggle(toggle.title, isOn: Binding(get: { toggle.on }, set: { model.setSetting(toggle.id, on: $0) }))
                    .labelsHidden().tint(K.emerald)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if divider { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 58) }
        }
    }
}
