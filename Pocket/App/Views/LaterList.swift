// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Later: the shortest one large, the others below it.
struct LaterList: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    let store: LaterStore
    typealias Words = PocketLaterPresentation
    /// Ticked a moment ago: it stays put until the tick has been seen.
    @State private var ticked: Set<String> = []

    var body: some View {
        let first = Words.first(store.items), rest = Words.order(store.items).filter { $0.id != first?.id }
        VStack(alignment: .leading, spacing: 0) {
            if let first { large(first).padding(.top, 20).blurFade(index: 2) }
            VStack(spacing: 14) { ForEach(rest) { row($0) } }.padding(.top, 26).blurFade(index: 3)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold)).frame(width: 24)
                Text("In any app, tap Share and choose Pocket. It lands here.").font(K.sans(15)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(K.muted).padding(.top, store.items.isEmpty ? 4 : 34).padding(.horizontal, 4).accessibilityElement(children: .combine)
            QuietButton(title: "Paste a link", symbol: "doc.on.clipboard", primary: store.items.isEmpty, height: store.items.isEmpty ? 52 : 44, action: paste).padding(.top, 18)
        }
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: store.items)
    }

    private func paste() {
        let board = UIPasteboard.general, url = board.url ?? board.string.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if let url, store.add(url) { Haptics.success() } else { Haptics.warning(); model.show("There's no link on the clipboard", ok: false) }
    }

    private func open(_ item: PocketLater) { if let url = URL(string: item.url) { openURL(url) } }

    private func tick(_ item: PocketLater) {
        guard !ticked.contains(item.id) else { return }
        if item.done != nil { Haptics.select(); store.toggle(item); return }
        Haptics.success()
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { _ = ticked.insert(item.id) }
        Task {
            try? await Task.sleep(for: .seconds(0.65))
            store.toggle(item); ticked.remove(item.id)
        }
    }

    private func large(_ item: PocketLater) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { open(item) } label: { LaterPicture(item: item).frame(height: 208).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(K.border, lineWidth: 1)) }
                .pressable().accessibilityHidden(true)
            HStack(spacing: 10) { words(item, size: 19); check(item) }.padding(.horizontal, 4)
        }
        .id(item.id).transition(.blurReplace).modifier(menu(item))
    }

    private func row(_ item: PocketLater) -> some View {
        HStack(spacing: 14) {
            Button { open(item) } label: { LaterPicture(item: item).frame(width: 116, height: 78).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(K.border, lineWidth: 1)) }
                .pressable().accessibilityHidden(true)
            words(item, size: 16)
            check(item)
        }
        .opacity(item.done == nil ? 1 : 0.55).modifier(menu(item))
    }

    private func words(_ item: PocketLater, size: CGFloat) -> some View {
        Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(K.sans(size, bold: true)).tracking(-0.3).foregroundStyle(K.fg).lineLimit(2).strikethrough(isDone(item)).multilineTextAlignment(.leading)
                Text(Words.detail(item)).font(K.sans(14)).foregroundStyle(K.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .pressable().accessibilityElement(children: .combine)
    }

    private func isDone(_ item: PocketLater) -> Bool { item.done != nil || ticked.contains(item.id) }

    private func check(_ item: PocketLater) -> some View {
        let on = isDone(item)
        return Button { tick(item) } label: {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(K.inverse).opacity(on ? 1 : 0).scaleEffect(on || reduceMotion ? 1 : 0.3)
                .frame(width: 26, height: 26).background(on ? K.fg : .clear, in: Circle()).overlay(Circle().strokeBorder(on ? .clear : K.faint, lineWidth: 2)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .pressable(haptic: false).accessibilityLabel("Read").accessibilityAddTraits(on ? .isSelected : [])
    }

    private func menu(_ item: PocketLater) -> some ViewModifier { Menu(remove: { withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.remove(item) } }) }
    private struct Menu: ViewModifier {
        let remove: () -> Void
        func body(content: Content) -> some View { content.contentShape(Rectangle()).contextMenu { Button("Remove", systemImage: "trash", role: .destructive, action: remove) }.accessibilityAction(named: "Remove", remove) }
    }
}

/// The page's own picture, or its site's first letter.
private struct LaterPicture: View {
    let item: PocketLater
    @State private var image: UIImage?
    var body: some View {
        Color.clear.overlay {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                ZStack { K.paper; Text(item.site.prefix(1).uppercased()).font(K.sans(34, bold: true)).foregroundStyle(K.muted) }
            }
        }
        .clipped().task(id: item.image) { image = await LaterStore.shared.picture(item) }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
