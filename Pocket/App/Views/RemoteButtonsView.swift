// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// The Buttons mode: a grid of Mac keys and actions the person arranges.
/// They go over the local link when it's up, else through the relay.
struct ButtonsPanel: View {
    let session: RemoteSession
    @AppStorage(RemotePrefs.buttons) private var stored = ""
    @State private var editing = false

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        let actions = RemoteButtons.decode(stored)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("BUTTONS").font(K.sans(11, bold: true)).tracking(1.1).foregroundStyle(K.faint)
                    Text(session.isReady ? "local" : "relay").font(K.mono(11)).foregroundStyle(K.muted)
                        .contentTransition(.opacity)
                    Spacer()
                    Button("Edit") { editing = true }
                        .font(K.sans(13, bold: true)).foregroundStyle(K.fg)
                        .buttonStyle(PressStyle())
                }
                .padding(.horizontal, 4)
                LazyVGrid(columns: Self.columns, spacing: 10) {
                    ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                        tile(action, all: actions)
                            .blurFade(index: min(index, 12))
                    }
                    Button { editing = true } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).frame(height: 24)
                            Text("Add").font(K.sans(12, bold: true))
                        }
                        .foregroundStyle(K.muted)
                        .frame(maxWidth: .infinity).frame(height: 84)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(K.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Add a button")
                }
            }
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        // Scrolled, the grid fades out under the mode picker instead of
        // being cut off there; at rest the fade sits in the margin above it.
        .contentMargins(.top, 12, for: .scrollContent)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Rectangle()
            }
        }
        .padding(.top, -12)
        .sheet(isPresented: $editing) { RemoteButtonsEditor() }
    }

    private func tile(_ action: PocketRemoteAction, all: [PocketRemoteAction]) -> some View {
        Button {
            Haptics.press()
            session.press(action)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: RemoteButtons.symbol(action)).font(.system(size: 20, weight: .semibold)).frame(height: 24)
                Text(RemoteButtons.title(action)).font(K.sans(12, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(K.fg)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity).frame(height: 84)
            .background(K.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(K.border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressStyle(haptic: false))
        .contextMenu {
            Button("Edit buttons", systemImage: "slider.horizontal.3") { editing = true }
            Button("Remove", systemImage: "minus.circle", role: .destructive) {
                stored = RemoteButtons.encode(all.filter { $0 != action })
            }
        }
        .accessibilityLabel(RemoteButtons.title(action))
    }
}

// MARK: - Editing

/// Pick, remove and reorder the grid's buttons; add an app to open or a
/// shortcut to press.
struct RemoteButtonsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RemotePrefs.buttons) private var stored = ""
    @State private var actions: [PocketRemoteAction] = []
    @State private var adding: Adding?
    @State private var loaded = false

    private enum Adding: String, Identifiable {
        case app, shortcut
        var id: String { rawValue }
    }

    var body: some View {
        let available = RemoteButtons.catalog.filter { !actions.contains($0) }
        ZStack {
            K.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                        .pressable()
                }
                .padding(.horizontal, 24).padding(.top, 18)
                Hero(eyebrow: "Buttons", badge: nil,
                     sentence: PocketSentence(lead: "", value: actions.count == 1 ? "1 button" : "\(actions.count) buttons",
                                              after: " on the grid,", rest: "in the order you drag them.", tone: .plain))
                List {
                    Section {
                        ForEach(actions, id: \.self) { action in
                            row(action, trailing: EmptyView())
                        }
                        .onMove { actions.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { actions.remove(atOffsets: $0) }
                    } header: {
                        header("On the grid")
                    }
                    Section {
                        ForEach(available, id: \.self) { action in
                            Button {
                                Haptics.tap()
                                withAnimation(Motion.spring) { actions.append(action) }
                            } label: {
                                row(action, trailing: Image(systemName: "plus.circle.fill").foregroundStyle(K.fg))
                            }
                        }
                        Button { adding = .app } label: {
                            row(.openApp(bundleID: ""), title: "Open an app…", detail: "Safari, Music, or any bundle id",
                                trailing: Image(systemName: "chevron.right").foregroundStyle(K.faint))
                        }
                        Button { adding = .shortcut } label: {
                            row(.shortcut(PocketRemoteKeyPress(.space)), title: "A shortcut…", detail: "a key with ⌘ ⌥ ⌃ ⇧",
                                trailing: Image(systemName: "chevron.right").foregroundStyle(K.faint))
                        }
                    } header: {
                        header("Add")
                    }
                    Section {
                        Button {
                            Haptics.warning()
                            withAnimation(Motion.spring) { actions = RemoteButtons.defaults }
                        } label: {
                            Text("Back to the first set").font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                        }
                        .listRowBackground(K.card)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                .padding(.top, 12)
            }
        }
        .foregroundStyle(K.fg)
        .presentationBackground(K.bg)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            actions = RemoteButtons.decode(stored)
        }
        .onChange(of: actions) { _, next in stored = RemoteButtons.encode(next) }
        .sheet(item: $adding) { kind in
            switch kind {
            case .app: OpenAppSheet { add(.openApp(bundleID: $0)) }
            case .shortcut: ShortcutSheet { add(.shortcut($0)) }
            }
        }
    }

    private func add(_ action: PocketRemoteAction) {
        adding = nil
        guard !actions.contains(action) else { return }
        withAnimation(Motion.spring) { actions.append(action) }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased()).font(K.sans(11, bold: true)).tracking(1.1).foregroundStyle(K.faint)
    }

    private func row<Trailing: View>(_ action: PocketRemoteAction, title: String? = nil, detail: String? = nil,
                                     trailing: Trailing) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(K.border, lineWidth: 1)
                .background(K.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(Image(systemName: RemoteButtons.symbol(action)).font(.system(size: 13, weight: .medium)).foregroundStyle(K.muted))
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? RemoteButtons.title(action)).font(K.sans(15, bold: true)).foregroundStyle(K.fg).lineLimit(1)
                Text(detail ?? RemoteButtons.detail(action)).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .contentShape(Rectangle())
        .listRowBackground(K.card)
    }
}

/// Open app: a few common apps, or any bundle id. The Mac checks it and
/// says when it has no such app.
struct OpenAppSheet: View {
    let pick: (String) -> Void
    @State private var bundleID = ""
    @FocusState private var typing: Bool

    var body: some View {
        let clean = RemoteButtons.cleanBundleID(bundleID)
        MacSheetFrame(eyebrow: "Open app",
                      sentence: PocketSentence(lead: "Open ", value: "an app", after: "", rest: "on your Mac with one tap.", tone: .info)) {
            HStack(spacing: 10) {
                TextField("com.example.app", text: $bundleID)
                    .font(K.mono(15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .focused($typing)
                    .onSubmit { if let clean { pick(clean) } }
                Button("Add") { if let clean { pick(clean) } }
                    .font(K.sans(14, bold: true)).foregroundStyle(clean == nil ? K.faint : K.fg)
                    .disabled(clean == nil)
                    .pressable()
            }
            .padding(.horizontal, 14).frame(height: 50)
            .surface(radius: 16)
            Text("A bundle id names an app on the Mac. In Terminal: osascript -e 'id of app \"Notes\"'.")
                .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            SectionLabel(text: "Common").padding(.top, 6)
            Rows {
                ForEach(Array(RemoteButtons.apps.enumerated()), id: \.element.bundleID) { index, app in
                    Button { pick(app.bundleID) } label: {
                        Row(symbol: "arrow.up.forward.app", title: app.name, meta: app.bundleID,
                            divider: index < RemoteButtons.apps.count - 1) {
                            Image(systemName: "plus.circle.fill").foregroundStyle(K.fg)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }
}

/// A shortcut: the modifiers, then a character or a named key.
struct ShortcutSheet: View {
    let pick: (PocketRemoteKeyPress) -> Void
    @State private var modifiers: PocketModifiers = [.command]
    @State private var character = ""
    @State private var special: PocketRemoteKey?

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    private var key: PocketRemoteKey? {
        if let special { return special }
        guard let first = character.first, !first.isWhitespace else { return nil }
        return .character(String(first).lowercased())
    }

    var body: some View {
        let press = key.map { PocketRemoteKeyPress($0, modifiers) }
        MacSheetFrame(eyebrow: "Shortcut",
                      sentence: PocketSentence(lead: "Press ", value: press?.label ?? "a shortcut", after: "",
                                               rest: "on your Mac with one tap.", tone: press == nil ? .quiet : .info)) {
            SectionLabel(text: "Hold")
            HStack(spacing: 8) {
                ForEach(RemoteModifierCap.order, id: \.title) { item in
                    let on = modifiers.contains(item.modifier)
                    Button {
                        Haptics.select()
                        if on { modifiers.remove(item.modifier) } else { modifiers.insert(item.modifier) }
                    } label: {
                        Text(item.title).font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(on ? K.inverse : K.fg)
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(on ? K.fg : K.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? .clear : K.border, lineWidth: 1))
                    }
                    .buttonStyle(PressStyle(haptic: false))
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            SectionLabel(text: "Then press").padding(.top, 6)
            TextField("A letter, digit or sign", text: $character)
                .font(K.sans(15, bold: true))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14).frame(height: 50)
                .surface(radius: 16)
                .onChange(of: character) { _, next in
                    if next.count > 1 { character = String(next.suffix(1)) }
                    if !character.isEmpty { special = nil }
                }
            LazyVGrid(columns: Self.columns, spacing: 8) {
                ForEach(RemoteKeys.special, id: \.self) { key in
                    let on = special == key
                    Button {
                        Haptics.select()
                        special = on ? nil : key
                        if !on { character = "" }
                    } label: {
                        Text(key.label).font(K.sans(13, bold: true))
                            .foregroundStyle(on ? K.inverse : K.fg)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(on ? K.fg : K.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? .clear : K.border, lineWidth: 1))
                    }
                    .buttonStyle(PressStyle(haptic: false))
                    .accessibilityLabel(key.name)
                }
            }
            PillButton(title: press.map { "Add " + $0.label } ?? "Add", primary: true) {
                if let press { pick(press) }
            }
            .disabled(press == nil)
            .padding(.top, 6)
        }
    }
}
