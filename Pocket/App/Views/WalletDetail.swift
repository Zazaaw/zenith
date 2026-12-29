// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UniformTypeIdentifiers

/// What stands under an open card: its name, what's on it, and its numbers one tap away.
struct WalletDetail: View {
    @Environment(\.openURL) private var openURL
    @Environment(PocketModel.self) private var model
    let card: PocketWalletCard
    let now: Date
    let cards: [PocketWalletCard]
    let flip: () -> Void
    let full: () -> Void
    let marked: () -> Void
    let edit: () -> Void
    /// What was copied, how it's shown, and where from.
    let copied: (String, String, CGRect) -> Void
    @State private var did: String?
    @State private var count = 0
    @State private var numberAt = CGRect.zero
    @State private var holderAt = CGRect.zero

    var body: some View {
        let notes = CelenganNotes.shared
        let note = PocketWalletPresentation.isEmoney(card, among: cards, note: notes.card, chosen: notes.chosen) ? notes.card : nil
        let under = [PocketWalletPresentation.under(card, now: now), note.flatMap { $0.checked }.map { "checked " + PocketEmoneyPresentation.when($0, now: now) } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        VStack(alignment: .leading, spacing: 0) {
            Text(card.name).font(K.sans(23, bold: true)).tracking(-0.5).padding(.horizontal, 4).blurFade(delay: 0.1)
            if let note {
                Rolling(text: PocketEmoneyPresentation.rupiah(note.balance, hidden: note.hidden)).font(K.sans(34, bold: true)).tracking(-1)
                    .padding(.horizontal, 4).blurFade(delay: 0.14)
            }
            if !under.isEmpty { Text(under.prefix(1).uppercased() + under.dropFirst()).font(K.sans(14)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 2).blurFade(delay: 0.17) }
            actions.padding(.top, 14).blurFade(delay: 0.22)
            rows(notes, note).padding(.top, 14).blurFade(delay: 0.28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if card.hasBack { button("Flip", "arrow.left.arrow.right", action: flip).fixedSize(horizontal: true, vertical: false) }
            if card.isDocument {
                button("Full screen", "arrow.up.left.and.arrow.down.right", action: full)
                button("Marked copy", "checkmark.seal", primary: true, action: marked)
            } else if card.number.isEmpty {
                button("Add its number", "pencil", primary: true, action: edit)
            } else {
                button(did == "number" ? "Copied" : "Copy \(card.label.inline)", did == "number" ? "checkmark" : "square.on.square", primary: true) { copy("number") }
            }
        }
    }

    private func button(_ title: String, _ symbol: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                Text(title).font(K.sans(14, bold: true)).lineLimit(1).contentTransition(.opacity)
            }
            .foregroundStyle(primary ? K.inverse : K.fg)
            .padding(.horizontal, 16).frame(maxWidth: .infinity).frame(height: 48)
            .background(primary ? K.fg : K.track, in: Capsule())
            .contentShape(Capsule())
        }
        .pressable()
    }

    private func rows(_ notes: CelenganNotes, _ note: PocketEmoney?) -> some View {
        VStack(spacing: 0) {
            if !card.number.isEmpty {
                copyRow(card.label.title, PocketWalletPresentation.masked(card.number), "number", rolls: true)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WalletView.space)) } action: { numberAt = $0 }
            }
            if !card.holder.isEmpty {
                divider(!card.number.isEmpty)
                copyRow(card.kind == .money ? "Name on the account" : "Full name", card.holder, "holder")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WalletView.space)) } action: { holderAt = $0 }
            }
            if let held = PocketWalletPresentation.held(card, in: notes.held) {
                divider(!card.number.isEmpty || !card.holder.isEmpty)
                row("In Celengan") { Rolling(text: held).font(K.sans(15, bold: true)) }
            }
            if let note {
                divider(!card.number.isEmpty || !card.holder.isEmpty)
                if let top = note.tops.max(by: { $0.date < $1.date }) {
                    row("Last top up, \(PocketEmoneyPresentation.when(top.date, now: now))") {
                        Text("\(PocketEmoneyPresentation.rupiah(top.amount, hidden: note.hidden)) \(PocketEmoneyPresentation.source(top).lowercasedFirst)").font(K.sans(15, bold: true))
                    }
                    divider(true)
                }
                action("Check balance in Celengan", "arrow.up.right", check)
            } else if PocketWalletPresentation.couldBeEmoney(card, among: cards, note: notes.card, chosen: notes.chosen) {
                divider(!card.number.isEmpty || !card.holder.isEmpty)
                action("Show Celengan's e-money here", "link") { Haptics.soft(); withAnimation(Motion.spring) { notes.chosen = card.id } }
            }
        }
        .surface(radius: 20)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Text(title).font(K.sans(15, bold: true))
                Spacer()
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(K.muted)
            }
            .padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }

    @ViewBuilder private func divider(_ on: Bool) -> some View { if on { Rectangle().fill(K.border).frame(height: 1) } }

    private func row<Value: View>(_ title: String, @ViewBuilder _ value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(K.sans(12)).foregroundStyle(K.muted)
            value().lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    private func copyRow(_ title: String, _ shown: String, _ key: String, rolls: Bool = false) -> some View {
        Button { copy(key) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(K.sans(12)).foregroundStyle(K.muted)
                    if rolls { Rolling(text: shown).font(K.sans(15, bold: true)) } else { Text(shown).font(K.sans(15, bold: true)).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Image(systemName: did == key ? "checkmark" : "square.on.square").font(.system(size: 16, weight: .medium))
                    .foregroundStyle(did == key ? K.leaf : K.muted).contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .accessibilityHint("Copies it")
    }

    private func copy(_ key: String) {
        let number = key == "number", text = number ? card.number : card.holder
        // An ID's number stays on this iPhone and is gone in five minutes; an
        // account number may be pasted on the Mac.
        let options: [UIPasteboard.OptionsKey: Any] = card.kind == .id ? [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)] : [:]
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: options)
        count += 1
        let mine = count
        withAnimation(Motion.spring) { did = key }
        copied(number ? card.label.title : "Name", number ? PocketWalletPresentation.masked(text) : text, number ? numberAt : holderAt)
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if mine == count { withAnimation(Motion.spring) { did = nil } }
        }
    }

    private func check() {
        guard let url = URL(string: "celengan://emoney") else { return }
        openURL(url) { opened in if !opened { model.show("Celengan isn't on this iPhone.", ok: false) } }
    }
}

private struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.background(configuration.isPressed ? K.track : .clear) }
}

/// Digits that roll into place as they appear.
struct Rolling: View {
    let text: String
    @State private var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: shown ?? String(text.map { $0.isNumber ? "0" : $0 }))
            .monospacedDigit().contentTransition(.numericText())
            .onAppear { if reduceMotion { shown = text } else { withAnimation(Motion.reveal.speed(0.75).delay(0.2)) { shown = text } } }
            .onChange(of: text) { _, next in withAnimation(Motion.spring) { shown = next } }
            .accessibilityLabel(text)
    }
}

private extension String { var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() } }

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
