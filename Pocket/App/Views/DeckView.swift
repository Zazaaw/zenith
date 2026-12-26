// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Pocket Deck: the keys made in Zenith, page by page, upright (3 × 4) or on
/// the phone's side (5 × 3, full screen, the phone kept awake). Live keys
/// say what the Mac says (the song, the mic, the timer); a pressed key shows
/// the Mac's answer on its face.
struct DeckView: View {
    @Environment(PocketModel.self) private var model
    let now: Date
    @State private var folder: String?
    @State private var page: Int? = 0
    @State private var side = false
    @State private var width: CGFloat = 390
    /// The main deck chosen while an app with a profile is in front.
    @State private var main = false

    var body: some View {
        let deck = model.deck
        let count = deck.map(PocketDeckPresentation.keyCount)
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Deck", badge: model.state?.locked == true ? PocketBadge("locked", .attention) : nil,
                 sentence: PocketDeckPresentation.sentence(keys: count, deckOn: model.deckOn || model.state == nil,
                                                          heard: model.state != nil || deck != nil,
                                                          locked: model.state?.locked ?? false),
                 onSettings: { model.showingSettings = true })
            if let deck, model.deckOn || model.state == nil {
                bar(deck)
                    .padding(.horizontal, 20).padding(.top, 22)
                    .blurFade(index: 1)
                if isSoundboard(deck) {
                    SoundboardLine(state: model.state?.soundboard)
                        .padding(.horizontal, 20).padding(.top, 10)
                }
                TimelineView(.periodic(from: .now, by: model.state?.soundboard?.playing.isEmpty == false ? 0.25 : 1)) { context in
                    DeckPages(keys: keys(deck), inFolder: folder != nil, layout: isSoundboard(deck) ? .pads : .upright,
                              page: $page, now: context.date, keySize: isSoundboard(deck) ? padKey : uprightKey,
                              spacing: isSoundboard(deck) ? 8 : 10, open: open, back: back)
                }
                .padding(.top, 12)
                .blurFade(index: 2)
            } else if model.deckOn {
                VStack(spacing: 10) {
                    Skeleton(height: 220, radius: 20)
                }
                .padding(.horizontal, 20).padding(.top, 24)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .fullScreenCover(isPresented: $side) {
            DeckSideView(folder: $folder).environment(model)
        }
        .onChange(of: model.deckHash) { _, _ in
            if let folder, model.deck?.folder(folder) == nil { self.folder = nil; page = 0 }
        }
        .onChange(of: folder) { _, _ in syncSoundboard() }
        .onChange(of: model.state?.frontApp) { _, _ in
            // Another app in front: its profile shows, if it has one.
            main = false
            if folder == nil { page = 0 }
        }
        .onAppear { syncSoundboard() }
        .onDisappear { model.setSoundboard(false) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.deckSide)) { side = ($0.object as? Bool) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.deckFolder)) { folder = $0.object as? String; page = 0 }
        #endif
    }

    private func isSoundboard(_ deck: PocketDeck) -> Bool {
        folder.map(deck.isSoundboard) ?? false
    }

    /// The Mac's microphone follows the folder: a soundboard open here is on it.
    private func syncSoundboard() {
        model.setSoundboard(model.deck.map(isSoundboard) ?? false)
    }

    private var padKey: CGSize {
        let side = max(64, (width - 40 - 24) / 4)
        return CGSize(width: side, height: (side * 0.8).rounded())
    }

    private var uprightKey: CGSize {
        let side = max(80, (width - 40 - 20) / 3)
        return CGSize(width: side, height: (side * 0.92).rounded())
    }

    private func keys(_ deck: PocketDeck) -> [PocketDeckKey] {
        guard let folder else { return model.deckTop(deck, main: main).keys }
        return deck.folder(folder) ?? []
    }

    private func bar(_ deck: PocketDeck) -> some View {
        HStack(spacing: 8) {
            if let folder, let key = deck.key(folder) {
                Button { back() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.backward").font(.system(size: 12, weight: .bold))
                        Text(key.title.isEmpty ? "Folder" : key.title).font(K.sans(13, bold: true))
                    }
                    .foregroundStyle(K.fg)
                }
                .pressable()
            } else if let profile = model.deck.flatMap({ deck in deck.profile(for: model.state?.frontApp) }) {
                DeckProfileChip(profile: profile, main: $main, icon: model.deckIcon(profile.bundleID)) { page = 0 }
            } else {
                SectionLabel(text: "Keys")
            }
            Spacer()
            Button { side = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.landscape.rotate").font(.system(size: 12, weight: .semibold))
                    Text("On its side").font(K.sans(12, bold: true))
                }
                .foregroundStyle(K.muted)
                .padding(.horizontal, 11).frame(height: 30)
                .background(K.wash, in: Capsule())
            }
            .pressable()
            .accessibilityHint("Shows the whole deck in landscape")
        }
    }

    private func open(_ key: PocketDeckKey) {
        guard case .folder = key.action else { return }
        withAnimation(Motion.spring) { folder = key.id; page = 0 }
    }

    private func back() {
        Haptics.select()
        withAnimation(Motion.spring) { folder = nil; page = 0 }
    }
}

// MARK: - On its side

/// The deck in landscape, filling the screen: 5 × 3, the phone kept awake,
/// for a phone leaning on the desk.
struct DeckSideView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var folder: String?
    @State private var page: Int? = 0
    @State private var main = false

    var body: some View {
        GeometryReader { geometry in
            let spacing: CGFloat = 10
            let top: CGFloat = 46
            let usableWidth = geometry.size.width - 32
            let usableHeight = geometry.size.height - top - 22
            let key = CGSize(width: (usableWidth - spacing * 4) / 5, height: (usableHeight - spacing * 2) / 3)
            TimelineView(.periodic(from: .now, by: model.state?.soundboard?.playing.isEmpty == false ? 0.25 : 1)) { context in
                VStack(spacing: 0) {
                    header
                        .frame(height: top)
                        .padding(.horizontal, 16)
                    DeckPages(keys: keys, inFolder: folder != nil, layout: .side, page: $page, now: context.date,
                              keySize: key, spacing: spacing, dots: false, open: open, back: back)
                }
            }
        }
        .background(K.bg.ignoresSafeArea())
        .remoteFullScreen(.landscape)
        .onChange(of: folder) { _, _ in
            page = 0
            model.setSoundboard(isSoundboard)
        }
    }

    private var keys: [PocketDeckKey] {
        guard let deck = model.deck else { return [] }
        guard let folder else { return model.deckTop(deck, main: main).keys }
        return deck.folder(folder) ?? []
    }

    private var isSoundboard: Bool {
        guard let folder, let deck = model.deck else { return false }
        return deck.isSoundboard(folder)
    }

    private var header: some View {
        let pages = PocketDeckPaging.pages(keys, layout: .side, inFolder: folder != nil).count
        return HStack(spacing: 12) {
            Text(title.uppercased()).font(K.sans(11, bold: true)).tracking(1.2).foregroundStyle(K.faint)
            if folder == nil, let profile = model.deck?.profile(for: model.state?.frontApp) {
                DeckProfileChip(profile: profile, main: $main, icon: model.deckIcon(profile.bundleID)) { page = 0 }
            }
            if model.state?.locked == true { Status(badge: PocketBadge("locked", .attention)) }
            if isSoundboard, let board = model.state?.soundboard {
                Status(badge: board.onMic ? PocketBadge("on the mic", .good) : PocketBadge("Mac only", .attention))
            }
            Spacer()
            if pages > 1 {
                DeckDots(count: pages, current: page ?? 0)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(K.muted)
                    .frame(width: 32, height: 32).background(K.wash, in: Circle())
            }
            .pressable()
            .accessibilityLabel("Close")
        }
    }

    private var title: String {
        guard let folder, let key = model.deck?.key(folder) else { return "Deck · \(model.state?.macName ?? "Mac")" }
        return "Deck · " + (key.title.isEmpty ? "Folder" : key.title)
    }

    private func open(_ key: PocketDeckKey) {
        guard case .folder = key.action else { return }
        withAnimation(Motion.spring) { folder = key.id }
    }

    private func back() {
        Haptics.select()
        withAnimation(Motion.spring) { folder = nil }
    }
}

// MARK: - Pages

/// The keys cut into pages, swiped sideways, with dots under them.
struct DeckPages: View {
    @Environment(PocketModel.self) private var model
    let keys: [PocketDeckKey]
    let inFolder: Bool
    let layout: PocketDeckLayout
    @Binding var page: Int?
    let now: Date
    let keySize: CGSize
    let spacing: CGFloat
    var dots = true
    let open: (PocketDeckKey) -> Void
    let back: () -> Void

    var body: some View {
        let pages = PocketDeckPaging.pages(keys, layout: layout, inFolder: inFolder)
        VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { index in
                        grid(pages[index])
                            .frame(maxWidth: .infinity)
                            .containerRelativeFrame(.horizontal)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollDisabled(pages.count < 2)
            .onChange(of: page) { old, new in if old != nil, new != nil, old != new { Haptics.select() } }
            if dots, pages.count > 1 {
                DeckDots(count: pages.count, current: page ?? 0)
            }
        }
    }

    private func grid(_ slots: [PocketDeckSlot]) -> some View {
        let columns = Array(repeating: GridItem(.fixed(keySize.width), spacing: spacing), count: layout.columns)
        return LazyVGrid(columns: columns, spacing: spacing) {
            ForEach(0..<layout.perPage, id: \.self) { index in
                if index < slots.count {
                    slot(slots[index])
                } else {
                    Color.clear.frame(width: keySize.width, height: keySize.height)
                }
            }
        }
    }

    @ViewBuilder
    private func slot(_ slot: PocketDeckSlot) -> some View {
        switch slot {
        case .back:
            Button(action: back) {
                DeckKeyView(icon: .symbol("chevron.backward"), face: PocketDeckFace(title: "Back"), tint: nil,
                            keycap: nil, folder: false, mark: nil, image: nil, size: keySize)
            }
            .pressable(haptic: false)
            .accessibilityLabel("Back")
        case .key(let key):
            let face = PocketDeckPresentation.face(key, state: model.state, now: now)
            let view = DeckKeyView(icon: key.icon, face: face, tint: DeckTint.color(key.tint),
                                   keycap: PocketDeckPresentation.keycap(key.action),
                                   folder: { if case .folder = key.action { true } else { false } }(),
                                   mark: model.deckMarks[key.id], image: imageFor(key), size: keySize)
            if case .dial = key.action {
                DeckDialKey(key: key, label: view)
                    .accessibilityLabel([face.title, face.detail].compactMap { $0 }.joined(separator: ", "))
            } else {
                DeckLogicKey(key: key, open: open, label: view)
                    .accessibilityLabel([face.title, face.detail].compactMap { $0 }.joined(separator: ", "))
            }
        }
    }

    private func imageFor(_ key: PocketDeckKey) -> UIImage? {
        switch key.icon {
        case .app(let bundleID): model.deckIcon(bundleID)
        case .picture(let name): model.deckPicture(name)
        default: nil
        }
    }
}

/// Under a soundboard's bar: whether its sounds go into calls.
struct SoundboardLine: View {
    let state: PocketSoundboardState?

    var body: some View {
        let onMic = state?.onMic == true
        HStack(spacing: 8) {
            Image(systemName: onMic ? "mic.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(onMic ? K.emerald : K.amber)
            Text(line).font(K.mono(11)).foregroundStyle(K.muted).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background((onMic ? K.emerald : K.amber).opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(Motion.spring, value: onMic)
    }

    private var line: String {
        guard let state else { return "putting the sounds on your Mac's microphone…" }
        if state.onMic { return "on the mic · " + (state.micName.map { "BlackHole + \($0)" } ?? "BlackHole") }
        return state.problem ?? "on your Mac's speakers"
    }
}

struct DeckDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule().fill(index == current ? K.fg : K.dot)
                    .frame(width: index == current ? 16 : 6, height: 6)
            }
        }
        .animation(Motion.spring, value: current)
        .accessibilityElement()
        .accessibilityLabel("Page \(current + 1) of \(count)")
    }
}

enum DeckTint {
    /// A key's colour by name; slate (and any name this build doesn't know)
    /// is no colour: the card's own grey.
    static func color(_ name: String) -> Color? {
        switch name {
        case "blue": K.blue
        case "purple": K.purple
        case "amber": K.amber
        case "emerald": K.emerald
        case "red": K.red
        case "pink": Color(red: 0.925, green: 0.282, blue: 0.600)
        case "cyan": Color(red: 0.024, green: 0.714, blue: 0.831)
        default: nil
        }
    }
}

// MARK: - A key

/// One key, as the mockup has it: its icon top left, a light when it's on,
/// the title and what the Mac says at the bottom, and the Mac's answer as a
/// badge for a moment after a press.
struct DeckKeyView: View {
    let icon: PocketDeckIcon
    let face: PocketDeckFace
    let tint: Color?
    let keycap: String?
    let folder: Bool
    let mark: PocketModel.DeckMark?
    let image: UIImage?
    let size: CGSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(22, size.width * 0.2), style: .continuous)
        let accent = face.alert ? K.red : tint
        let compact = size.height < 92
        let tiny = size.height < 76
        // A picture key (a meme on a Soundboard pad) wears it whole, its title over it.
        let picture: UIImage? = { if case .picture = icon { image } else { nil } }()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                if !tiny, picture == nil { iconView(compact: compact) }
                Spacer(minLength: 0)
                if face.alert {
                    Circle().fill(K.red).frame(width: 7, height: 7).shadow(color: K.red.opacity(0.8), radius: 4).padding(.top, 2)
                } else if face.on == true {
                    Circle().fill(tint ?? K.emerald).frame(width: 7, height: 7)
                        .shadow(color: (tint ?? K.emerald).opacity(0.8), radius: 4).padding(.top, 2)
                }
                if folder {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(K.faint).padding(.top, 2)
                }
            }
            Spacer(minLength: 2)
            if let keycap, !compact {
                Text(keycap).font(K.mono(10.5, .semibold)).foregroundStyle(K.muted)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(K.track, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.bottom, 5)
            }
            if let progress = face.progress {
                GeometryReader { bar in
                    Capsule().fill(K.track)
                        .overlay(alignment: .leading) { Capsule().fill(tint ?? K.fg).frame(width: bar.size.width * progress) }
                }
                .frame(height: 3)
                .padding(.bottom, 6)
            }
            if !face.title.isEmpty {
                Text(face.title).font(K.sans(tiny ? 11.5 : compact ? 12.5 : 13.5, bold: true)).foregroundStyle(K.fg)
                    .lineLimit(tiny || picture != nil ? 2 : 1)
                    .minimumScaleFactor(0.8)
                    .shadow(color: .black.opacity(picture == nil ? 0 : 0.7), radius: 2, y: 1)
            }
            if let detail = face.detail, !tiny {
                Text(detail).font(K.mono(10)).foregroundStyle(picture == nil ? (accent ?? K.faint) : .white.opacity(0.85))
                    .lineLimit(1).padding(.top, 1)
                    .shadow(color: .black.opacity(picture == nil ? 0 : 0.7), radius: 2, y: 1)
            }
        }
        .padding(tiny ? 9 : compact ? 11 : 13)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background {
            if let picture {
                Image(uiImage: picture).resizable().interpolation(.high).scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .overlay(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.15), .black.opacity(0.78)],
                                            startPoint: .top, endPoint: .bottom))
            } else {
                shape.fill(tint.map { $0.opacity(0.13) } ?? K.card)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(face.alert ? K.red.opacity(0.55) : (tint.map { $0.opacity(picture == nil ? 0.32 : 0.6) } ?? K.border),
                                    lineWidth: picture == nil ? 1 : 1.5))
        .overlay(alignment: .topTrailing) {
            if let mark {
                Image(systemName: mark.ok ? "checkmark" : "xmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
                    .frame(width: 22, height: 22).background(mark.ok ? K.emerald : K.red, in: Circle())
                    .overlay(Circle().strokeBorder(K.bg, lineWidth: 2.5))
                    .offset(x: 6, y: -6)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: mark)
        .contentShape(shape)
    }

    @ViewBuilder
    private func iconView(compact: Bool) -> some View {
        switch icon {
        case .app:
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).frame(width: compact ? 30 : 34, height: compact ? 30 : 34)
                    .padding(-3)
            } else {
                Image(systemName: "app.fill").font(.system(size: compact ? 18 : 20)).foregroundStyle(K.fg).frame(height: 26)
            }
        case .emoji(let emoji):
            Text(emoji).font(.system(size: compact ? 20 : 22)).frame(height: 26)
        case .picture:
            // The picture hasn't come yet: the key's own symbol (a sound's waveform).
            Image(systemName: face.symbol ?? "photo").font(.system(size: compact ? 18 : 20, weight: .semibold))
                .foregroundStyle(tint ?? K.fg).frame(height: 26)
        case .symbol(let name):
            Image(systemName: face.symbol ?? name).font(.system(size: compact ? 18 : 20, weight: .semibold))
                .foregroundStyle((face.alert ? K.red : tint) ?? K.fg).frame(height: 26)
                .contentTransition(.symbolEffect(.replace))
        }
    }
}


// MARK: - Key Logic and dials

/// A key: a tap, and with Key Logic a hold or two taps. A key that knows
/// two taps waits a moment after one to tell them apart; others answer at once.
struct DeckLogicKey<Label: View>: View {
    @Environment(PocketModel.self) private var model
    let key: PocketDeckKey
    let open: (PocketDeckKey) -> Void
    let label: Label

    @State private var held = false
    @State private var waiting: Task<Void, Never>?

    var body: some View {
        Button(action: tapped) {
            label.overlay(alignment: .bottomTrailing) { marks }
        }
        .pressable(haptic: false)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            guard key.hold != nil else { return }
            held = true
            model.press(key, gesture: .hold)
            // A press the button never finished doesn't swallow the next tap.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                held = false
            }
        }, including: key.hold == nil ? .subviews : .all)
    }

    private func tapped() {
        // The hold already answered for this press.
        if held { held = false; return }
        guard key.doubleTap != nil else {
            model.press(key)
            open(key)
            return
        }
        if let waiting {
            waiting.cancel()
            self.waiting = nil
            model.press(key, gesture: .doubleTap)
            return
        }
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            waiting = nil
            model.press(key)
            open(key)
        }
    }

    /// Small marks for what else the key does.
    @ViewBuilder private var marks: some View {
        let symbols = PocketDeckPresentation.logicMarks(key)
        if !symbols.isEmpty {
            HStack(spacing: 3) {
                ForEach(symbols, id: \.self) { Image(systemName: $0).font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(K.faint)
            .padding(8)
            .accessibilityHidden(true)
        }
    }
}

/// A dial: a finger slid left or right turns it a step each few points,
/// with a tick under the finger; the steps go to the Mac a few times a second.
struct DeckDialKey<Label: View>: View {
    @Environment(PocketModel.self) private var model
    let key: PocketDeckKey
    let label: Label

    /// Points of slide per step.
    private let stride: CGFloat = 22
    @State private var counted = 0
    @State private var unsent = 0
    @State private var flushing: Task<Void, Never>?
    @State private var turning = false

    var body: some View {
        label
            .overlay(alignment: .bottom) {
                HStack {
                    Image(systemName: "chevron.left")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(turning ? K.fg : K.faint)
                .padding(.horizontal, 10).padding(.bottom, 9)
                .accessibilityHidden(true)
            }
            .scaleEffect(turning ? 0.97 : 1)
            .animation(Motion.quick, value: turning)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { drag in
                    turning = true
                    let steps = Int((drag.translation.width / stride).rounded(.towardZero))
                    guard steps != counted else { return }
                    unsent += steps - counted
                    counted = steps
                    Haptics.select()
                    flushSoon()
                }
                .onEnded { _ in
                    turning = false
                    counted = 0
                    flush()
                })
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: model.turn(key, steps: 1)
                case .decrement: model.turn(key, steps: -1)
                @unknown default: break
                }
            }
    }

    private func flushSoon() {
        guard flushing == nil else { return }
        flushing = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            flushing = nil
            flush()
        }
    }

    private func flush() {
        guard unsent != 0 else { return }
        model.turn(key, steps: unsent)
        unsent = 0
    }
}

/// The app in front has keys of its own: its name, and a tap to the main
/// deck and back.
struct DeckProfileChip: View {
    let profile: PocketDeckProfile
    @Binding var main: Bool
    let icon: UIImage?
    let changed: () -> Void

    var body: some View {
        Button {
            Haptics.select()
            withAnimation(Motion.spring) { main.toggle() }
            changed()
        } label: {
            HStack(spacing: 6) {
                if let icon, !main {
                    Image(uiImage: icon).resizable().frame(width: 16, height: 16)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Image(systemName: main ? "square.grid.2x2" : "app.fill").font(.system(size: 11, weight: .semibold))
                }
                Text(main ? "Main deck" : profile.name).font(K.sans(13, bold: true)).lineLimit(1)
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(K.faint)
            }
            .foregroundStyle(K.fg)
            .padding(.horizontal, 11).frame(height: 30)
            .background(K.wash, in: Capsule())
            .contentTransition(.opacity)
        }
        .pressable()
        .accessibilityLabel(main ? "Main deck. Shows \(profile.name)'s keys" : "\(profile.name)'s keys. Shows the main deck")
    }
}
