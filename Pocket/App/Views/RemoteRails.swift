// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// A side column of the full-screen screen and trackpad: pages of controls
/// the person arranges in Settings, swiped sideways (or picked by their
/// dots), the page's name on top. The last page shown is remembered.
struct RemoteRail: View {
    let session: RemoteSession
    let side: RemoteRailSide
    @AppStorage private var stored: String
    @AppStorage private var page: Int
    @State private var shown: UUID?

    init(session: RemoteSession, side: RemoteRailSide) {
        self.session = session
        self.side = side
        _stored = AppStorage(wrappedValue: "", side.key)
        _page = AppStorage(wrappedValue: 0, side.pageKey)
    }

    var body: some View {
        let pages = RemoteRails.decode(stored, side: side)
        let index = min(max(0, page), pages.count - 1)
        VStack(spacing: 8) {
            Text(pages[index].name.uppercased())
                .font(K.sans(10, bold: true)).tracking(1).foregroundStyle(K.faint)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.opacity)
                .animation(Motion.quick, value: index)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pages) { page in
                        RemoteRailPageView(session: session, page: page)
                            .containerRelativeFrame(.horizontal)
                            .id(page.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $shown)
            .frame(maxHeight: .infinity)
            if pages.count > 1 {
                HStack(spacing: 6) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { offset, item in
                        Circle().fill(offset == index ? K.fg : K.dot)
                            .frame(width: 6, height: 6)
                            .padding(4)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Haptics.select()
                                withAnimation(Motion.spring) { shown = item.id }
                            }
                            .accessibilityLabel(item.name)
                            .accessibilityAddTraits(offset == index ? .isSelected : [])
                    }
                }
                .animation(Motion.quick, value: index)
            }
        }
        .padding(.vertical, 10)
        .onAppear { shown = pages[index].id }
        .onChange(of: shown) { _, id in
            guard let id, let next = pages.firstIndex(where: { $0.id == id }), next != page else { return }
            Haptics.select()
            page = next
        }
    }
}

/// One page: its controls in a column, centred.
private struct RemoteRailPageView: View {
    let session: RemoteSession
    let page: RemoteRailPage

    var body: some View {
        VStack(spacing: RemoteRailMetrics.spacing) {
            ForEach(Array(page.items.enumerated()), id: \.offset) { _, item in
                RemoteRailControl(session: session, item: item)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum RemoteRailMetrics {
    static let button: CGFloat = 44
    static let spacing: CGFloat = 6
    /// Narrower than this, a column doesn't stand beside the picture.
    static let minimumWidth: CGFloat = 60

    static func height(slots: Int) -> CGFloat {
        CGFloat(slots) * button + CGFloat(max(0, slots - 1)) * spacing
    }
}

/// A control as it stands in a column.
private struct RemoteRailControl: View {
    let session: RemoteSession
    let item: RemoteRailItem

    var body: some View {
        let disabled = item.needsLocal && !session.isReady
        Group {
            switch item {
            case .volume:
                RemoteStepStrip(symbol: "speaker.wave.2.fill", label: "Volume",
                                up: .volumeUp, down: .volumeDown, tap: .mute, session: session)
            case .brightness:
                RemoteStepStrip(symbol: "sun.max.fill", label: "Brightness",
                                up: .brightnessUp, down: .brightnessDown, tap: nil, session: session)
            case .modifier(let raw):
                let modifier = PocketModifiers(rawValue: raw)
                let on = session.armed.contains(modifier)
                RemoteRailButton(item: item, on: on) {
                    Haptics.select()
                    if on { session.armed.remove(modifier) } else { session.armed.insert(modifier) }
                }
            case .keyboard:
                RemoteRailButton(item: item, on: session.keyboardUp) {
                    Haptics.tap()
                    session.showKeyboard(!session.keyboardUp)
                }
            case .clipboardToMac:
                RemoteRailButton(item: item, on: false) { session.sendClipboard() }
            case .clipboardFromMac:
                RemoteRailButton(item: item, on: false) {
                    Haptics.tap()
                    session.fetchClipboard()
                }
            case .dictate:
                RemoteRailButton(item: item, on: session.dictation.listening) {
                    Haptics.tap()
                    session.toggleDictation()
                }
            case .airMouse:
                RemoteHoldButton(item: item, on: session.airMouse,
                                 begin: { session.startAirMouse() }, end: { session.stopAirMouse() })
            case .key(let key):
                RemoteRailButton(item: item, on: false) {
                    Haptics.tap()
                    session.key(key)
                }
            case .action(let action):
                RemoteRailButton(item: item, on: false) {
                    Haptics.press()
                    session.press(action)
                }
            }
        }
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// A round-cornered glass key: its symbol, or its glyph (esc, ⌘, ⌘C).
private struct RemoteRailButton: View {
    let item: RemoteRailItem
    let on: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            Group {
                if let symbol = RemoteRails.symbol(item) {
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                } else {
                    Text(RemoteRails.glyph(item)).font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .foregroundStyle(on ? K.inverse : K.fg)
            .frame(width: RemoteRailMetrics.button, height: RemoteRailMetrics.button)
            .background { if on { shape.fill(K.fg) } }
            .glassEffect(.regular.interactive(), in: shape)
            .contentShape(shape)
            .animation(Motion.quick, value: on)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(RemoteRails.title(item))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A key that works while held: the air mouse moves the pointer only
/// while a finger stays on it.
struct RemoteHoldButton: View {
    let item: RemoteRailItem
    let on: Bool
    let begin: () -> Void
    let end: () -> Void
    @State private var held = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Image(systemName: RemoteRails.symbol(item) ?? "hand.point.up")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(on ? K.inverse : K.fg)
            .frame(width: RemoteRailMetrics.button, height: RemoteRailMetrics.button)
            .background { if on { shape.fill(K.fg) } }
            .glassEffect(.regular.interactive(), in: shape)
            .contentShape(shape)
            .scaleEffect(held ? 0.94 : 1)
            .animation(Motion.quick, value: held)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !held else { return }
                        held = true
                        Haptics.soft()
                        begin()
                    }
                    .onEnded { _ in
                        held = false
                        end()
                    }
            )
            .onDisappear { if held { held = false; end() } }
            .accessibilityLabel(RemoteRails.title(item))
            .accessibilityHint("Hold, then point the iPhone to move the pointer")
            .accessibilityAddTraits(.isButton)
    }
}

/// Volume or brightness as a tall strip: dragging steps it a notch per
/// `step` points (a tick under the finger each time), a tap on the upper or
/// lower half steps it once, the symbol in the middle mutes.
private struct RemoteStepStrip: View {
    let symbol: String
    let label: String
    let up: PocketRemoteAction
    let down: PocketRemoteAction
    let tap: PocketRemoteAction?
    let session: RemoteSession
    @State private var travel: CGFloat = 0
    @State private var stepped: CGFloat = 0
    @State private var bump = 0
    @State private var dragging = false

    static let step: CGFloat = 16

    var body: some View {
        let height = RemoteRailMetrics.height(slots: 3)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(spacing: 0) {
            Image(systemName: "plus").font(.system(size: 12, weight: .bold)).foregroundStyle(K.muted)
                .frame(maxHeight: .infinity)
            Button {
                guard let tap else { return }
                Haptics.press()
                session.press(tap)
            } label: {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(K.fg)
                    .symbolEffect(.bounce, value: bump)
                    .frame(width: RemoteRailMetrics.button, height: RemoteRailMetrics.button)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(haptic: false))
            .allowsHitTesting(tap != nil)
            .accessibilityLabel(tap.map { RemoteButtons.title($0) } ?? label)
            Image(systemName: "minus").font(.system(size: 12, weight: .bold)).foregroundStyle(K.muted)
                .frame(maxHeight: .infinity)
        }
        .frame(width: RemoteRailMetrics.button, height: height)
        .overlay(alignment: .center) {
            // The notch that follows the finger, then settles.
            Capsule().fill(K.fg.opacity(dragging ? 0.5 : 0))
                .frame(width: 18, height: 3)
                .offset(y: max(-height / 2 + 8, min(height / 2 - 8, travel - stepped)))
                .allowsHitTesting(false)
        }
        .glassEffect(.regular.interactive(), in: shape)
        .contentShape(shape)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    dragging = true
                    travel = value.translation.height
                    while travel - stepped <= -Self.step { stepped -= Self.step; once(up) }
                    while travel - stepped >= Self.step { stepped += Self.step; once(down) }
                }
                .onEnded { _ in
                    withAnimation(Motion.spring) { dragging = false; travel = 0 }
                    stepped = 0
                }
                .exclusively(before: SpatialTapGesture().onEnded { value in
                    once(value.location.y < height / 2 ? up : down)
                })
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: once(up)
            case .decrement: once(down)
            @unknown default: break
            }
        }
    }

    private func once(_ action: PocketRemoteAction) {
        Haptics.select()
        bump += 1
        session.press(action)
    }
}

// MARK: - Editing

/// Settings' side columns: each side's pages, in order; a page opens to
/// its controls.
struct RemoteRailsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RemotePrefs.railsLeft) private var storedLeft = ""
    @AppStorage(RemotePrefs.railsRight) private var storedRight = ""
    @State private var left: [RemoteRailPage] = []
    @State private var right: [RemoteRailPage] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                section(.left, pages: $left)
                section(.right, pages: $right)
                Section {
                    Button {
                        Haptics.warning()
                        withAnimation(Motion.spring) {
                            left = RemoteRails.defaults(.left)
                            right = RemoteRails.defaults(.right)
                        }
                    } label: {
                        Text("Back to the first set").font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                    }
                    .listRowBackground(K.card)
                } footer: {
                    Text("Beside the full-screen screen and trackpad. Swipe a column sideways for its next page.")
                        .font(K.sans(13)).foregroundStyle(K.faint)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(K.bg)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Side controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                }
            }
            .navigationDestination(for: PageRoute.self) { route in
                RemoteRailPageEditor(page: binding(route))
            }
        }
        .foregroundStyle(K.fg)
        .presentationBackground(K.bg)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            left = RemoteRails.decode(storedLeft, side: .left)
            right = RemoteRails.decode(storedRight, side: .right)
        }
        .onChange(of: left) { _, next in storedLeft = RemoteRails.encode(next) }
        .onChange(of: right) { _, next in storedRight = RemoteRails.encode(next) }
    }

    private struct PageRoute: Hashable {
        let side: RemoteRailSide
        let id: UUID
    }

    private func binding(_ route: PageRoute) -> Binding<RemoteRailPage> {
        let pages = route.side == .left ? $left : $right
        return Binding {
            pages.wrappedValue.first { $0.id == route.id } ?? RemoteRailPage(name: "", items: [])
        } set: { next in
            guard let index = pages.wrappedValue.firstIndex(where: { $0.id == route.id }) else { return }
            pages.wrappedValue[index] = next
        }
    }

    private func section(_ side: RemoteRailSide, pages: Binding<[RemoteRailPage]>) -> some View {
        Section {
            ForEach(pages.wrappedValue) { page in
                NavigationLink(value: PageRoute(side: side, id: page.id)) {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(K.border, lineWidth: 1)
                            .background(K.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(Image(systemName: page.items.first.flatMap(RemoteRails.symbol) ?? "rectangle.portrait")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(K.muted))
                            .frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(page.name.isEmpty ? "Untitled" : page.name).font(K.sans(15, bold: true)).lineLimit(1)
                            Text(page.items.map(RemoteRails.title).joined(separator: " · ").ifEmpty("empty"))
                                .font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(K.card)
            }
            .onMove { pages.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { offsets in
                // A column keeps one page.
                guard pages.wrappedValue.count - offsets.count >= 1 else { return Haptics.failure() }
                pages.wrappedValue.remove(atOffsets: offsets)
            }
            if pages.wrappedValue.count < RemoteRails.maxPages {
                Button {
                    Haptics.tap()
                    withAnimation(Motion.spring) {
                        pages.wrappedValue.append(RemoteRailPage(name: "Page \(pages.wrappedValue.count + 1)", items: []))
                    }
                } label: {
                    Label("Add a page", systemImage: "plus.circle.fill").font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                }
                .listRowBackground(K.card)
            }
        } header: {
            Text("\(side.title) column".uppercased()).font(K.sans(11, bold: true)).tracking(1.1).foregroundStyle(K.faint)
        }
    }
}

/// One page: its name, its controls in order, and what can be added while
/// there's room.
private struct RemoteRailPageEditor: View {
    @Binding var page: RemoteRailPage
    @State private var adding: Adding?

    private enum Adding: String, Identifiable {
        case app, shortcut
        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                TextField("Name", text: $page.name)
                    .font(K.sans(15, bold: true))
                    .listRowBackground(K.card)
            } header: {
                header("Name")
            }
            Section {
                ForEach(Array(page.items.enumerated()), id: \.offset) { _, item in
                    row(item, trailing: EmptyView())
                }
                .onMove { page.items.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { page.items.remove(atOffsets: $0) }
            } header: {
                header("On this page", trailing: "\(page.slots) of \(RemoteRails.slotsPerPage)")
            }
            ForEach(RemoteRails.catalog, id: \.section) { group in
                Section {
                    ForEach(group.items, id: \.self) { item in
                        let fits = RemoteRails.fits(item, in: page)
                        Button {
                            add(item)
                        } label: {
                            row(item, trailing: Image(systemName: "plus.circle.fill").foregroundStyle(fits ? K.fg : K.faint))
                        }
                        .disabled(!fits)
                    }
                    if group.section == "Buttons" {
                        Button { adding = .app } label: {
                            row(.action(.openApp(bundleID: "")), title: "Open an app…", detail: "Safari, Music, or any bundle id",
                                trailing: Image(systemName: "chevron.right").foregroundStyle(K.faint))
                        }
                        .disabled(page.slots >= RemoteRails.slotsPerPage)
                        Button { adding = .shortcut } label: {
                            row(.action(.shortcut(PocketRemoteKeyPress(.space))), title: "A shortcut…", detail: "a key with ⌘ ⌥ ⌃ ⇧",
                                trailing: Image(systemName: "chevron.right").foregroundStyle(K.faint))
                        }
                        .disabled(page.slots >= RemoteRails.slotsPerPage)
                    }
                } header: {
                    header("Add · " + group.section)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(K.bg)
        .environment(\.editMode, .constant(.active))
        .navigationTitle(page.name.isEmpty ? "Page" : page.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $adding) { kind in
            switch kind {
            case .app: OpenAppSheet { add(.action(.openApp(bundleID: $0))) }
            case .shortcut: ShortcutSheet { add(.action(.shortcut($0))) }
            }
        }
    }

    private func add(_ item: RemoteRailItem) {
        adding = nil
        guard RemoteRails.fits(item, in: page) else { return Haptics.failure() }
        Haptics.tap()
        withAnimation(Motion.spring) { page.items.append(item) }
    }

    private func header(_ text: String, trailing: String? = nil) -> some View {
        HStack {
            Text(text.uppercased()).font(K.sans(11, bold: true)).tracking(1.1).foregroundStyle(K.faint)
            Spacer()
            if let trailing { Text(trailing).font(K.mono(11)).foregroundStyle(K.muted) }
        }
    }

    private func row<Trailing: View>(_ item: RemoteRailItem, title: String? = nil, detail: String? = nil,
                                     trailing: Trailing) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(K.border, lineWidth: 1)
                .background(K.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    if let symbol = RemoteRails.symbol(item) {
                        Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(K.muted)
                    } else {
                        Text(RemoteRails.glyph(item)).font(.system(size: 12, weight: .semibold)).foregroundStyle(K.muted)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? RemoteRails.title(item)).font(K.sans(15, bold: true)).foregroundStyle(K.fg).lineLimit(1)
                Text(detail ?? RemoteRails.detail(item)).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
            }
            Spacer(minLength: 8)
            if item.slots > 1 {
                Text("\(item.slots) slots").font(K.mono(11)).foregroundStyle(K.muted)
            }
            trailing
        }
        .contentShape(Rectangle())
        .listRowBackground(K.card)
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
