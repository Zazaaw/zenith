// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import EventKit
import PocketKit
import SwiftUI

/// Screens: every screenshot in piles by what it says, a word found inside
/// them, and Later, the pages put aside from the share sheet.
struct ScreensView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    let now: Date

    typealias Words = PocketScreensPresentation
    @State private var store = ScreensStore.shared
    @State private var later = LaterStore.shared
    @State private var isLater = false
    @State private var pile: PocketScreen.Kind?
    @State private var one: PocketScreen?
    @State private var word = ""
    @State private var cleaning = false
    @FocusState private var finding: Bool
    @Namespace private var room

    private var aside: Bool { one != nil || cleaning }
    private var old: [PocketScreen] { store.screens.filter { Words.old($0, now: now) != nil } }

    var body: some View {
        ZStack {
            if let pile { pilePage(pile).transition(.opacity) } else { home.transition(.opacity) }
            if let one { ScreenPage(screen: one, word: word, room: room, now: now, close: { show(nil) }, delete: { drop(one) }).transition(.opacity).zIndex(2) }
            if cleaning { ScreensDeck(all: old, now: now) { count in close(count) }.transition(.opacity).zIndex(3) }
        }
        .onAppear { store.look(); later.look() }
        .onChange(of: phase) { _, next in if next == .active { store.look(); later.look() } }
        .onChange(of: aside) { _, aside in model.barAside = aside }
        .onDisappear { model.barAside = false }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.screens)) { note in
            switch note.object as? String {
            case "pile": pile = .pay
            case "one": one = store.screens.first { $0.kind == .map }
            case "find": word = "medan"
            case "clean": cleaning = true
            case "later": isLater = true
            case "end": break
            default: pile = nil; one = nil; word = ""; cleaning = false; isLater = false
            }
        }
        #endif
    }

    // MARK: What happens

    private func show(_ screen: PocketScreen?) {
        finding = false
        if screen != nil { Haptics.soft() }
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { one = screen }
    }

    private func close(_ deleted: Int) {
        withAnimation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.26))) { cleaning = false }
        if deleted > 0 { Haptics.success(); model.show("\(deleted) deleted", ok: true) }
    }

    private func drop(_ screen: PocketScreen) {
        Task {
            guard await store.delete([screen.id]) else { return }
            Haptics.success()
            withAnimation(Motion.respecting(reduceMotion, Motion.spring)) {
                one = nil
                if let pile, !store.screens.contains(where: { $0.kind == pile }) { self.pile = nil }
            }
            model.show("Deleted", ok: true)
        }
    }

    // MARK: The first page

    private var home: some View {
        let words = isLater ? PocketLaterPresentation.hero(later.items) : hero
        return QuietPage(title: isLater ? "Later" : "Screens", bold: words.0, rest: words.1) {
            QuietChip(title: "Screens", on: !isLater) { isLater = false }
            QuietChip(title: "Later", on: isLater) { isLater = true; finding = false }
        } content: {
            if isLater { LaterList(store: later).transition(.opacity) } else { sorted.transition(.opacity) }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var hero: (String, String) {
        switch store.access {
        case .unasked: return ("Your screenshots, sorted.", "They're read on this iPhone and sent nowhere.")
        case .no: return ("Pocket can't see your photos.", "Allow them in Settings, and your screenshots get sorted here.")
        case .some, .all: return Words.hero(store.screens, total: store.isReading ? store.total : store.screens.count, now: now)
        }
    }

    @ViewBuilder private var sorted: some View {
        switch store.access {
        case .unasked: QuietButton(title: "Sort them", symbol: "photo.on.rectangle.angled", primary: true) { Task { await store.ask() } }.padding(.top, 22).blurFade(index: 2)
        case .no: QuietButton(title: "Open Settings", symbol: "gearshape", primary: true) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.padding(.top, 22).blurFade(index: 2)
        case .some, .all:
            if store.total > 0 { find.padding(.top, 14).blurFade(index: 2) }
            if word.trimmingCharacters(in: .whitespaces).isEmpty { piles } else { hits }
            if !store.isReading, !store.skipped.isEmpty {
                Text("\(Words.count(store.skipped.count)) couldn't be read yet. Pocket tries again when you're on Wi-Fi.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 34)
            }
            if store.access == .some {
                Text("Pocket only sees the photos you chose. Allow all of them in Settings to sort the rest.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 34)
            }
        }
    }

    private var find: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).accessibilityHidden(true)
            TextField("", text: $word, prompt: Text("Find a word in them").foregroundStyle(K.muted)).font(K.sans(16)).focused($finding).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search).accessibilityLabel("Find a word")
            if !word.isEmpty {
                Button { word = ""; finding = true } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 38, height: 38).background(K.track, in: Circle()) }.pressable().accessibilityLabel("Clear")
            }
        }
        .foregroundStyle(K.fg).padding(.leading, 18).padding(.trailing, 7).frame(height: 52)
        .background(K.card, in: Capsule()).overlay(Capsule().strokeBorder(finding ? K.fg.opacity(0.5) : K.border, lineWidth: 1))
        .contentShape(Capsule()).onTapGesture { finding = true }
    }

    @ViewBuilder private var piles: some View {
        let old = old
        // While it reads, more may still turn up.
        if !old.isEmpty, !store.isReading {
            Button { Haptics.press(); withAnimation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.26))) { cleaning = true } } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Look through them").font(K.sans(17, bold: true)).tracking(-0.3)
                        Text(Words.pile(old)).font(K.sans(14)).opacity(0.78).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "rectangle.stack").font(.system(size: 17, weight: .semibold)).foregroundStyle(K.fg).frame(width: 44, height: 44).background(K.inverse, in: Circle())
                }
                .foregroundStyle(K.inverse).padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 15)
                .background(K.fg, in: RoundedRectangle(cornerRadius: 24, style: .continuous)).contentShape(Rectangle())
            }
            .pressable().padding(.top, 34).blurFade(index: 3)
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 26) {
            ForEach(PocketScreen.Kind.allCases.filter { kind in store.screens.contains { $0.kind == kind } }, id: \.self) { kind in
                let inside = store.screens.filter { $0.kind == kind }
                Button { Haptics.soft(); withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { pile = kind } } label: {
                    VStack(spacing: 8) {
                        ZStack(alignment: .bottom) {
                            ForEach(Array(inside.prefix(3).enumerated().reversed()), id: \.element.id) { index, screen in
                                ScreenPicture(id: screen.id, width: 92, corner: 13).matchedGeometryEffect(id: screen.id, in: room, isSource: pile == nil && one?.id != screen.id)
                                    .frame(width: 92, height: 199).shadow(color: .black.opacity(0.12), radius: 9, y: 6)
                                    .rotationEffect(.degrees([0, 7, -7][index]), anchor: .bottom).offset(x: [0, 8, -8][index])
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: 214, alignment: .bottom)
                        HStack { Text(Words.name(kind)).font(K.sans(16, bold: true)).tracking(-0.3); Spacer(); Text("\(inside.count)").font(K.sans(15)).foregroundStyle(K.muted).monospacedDigit().contentTransition(.numericText()) }
                            .foregroundStyle(K.fg).padding(.horizontal, 4)
                    }
                    .contentShape(Rectangle())
                }
                .pressable().accessibilityElement(children: .ignore).accessibilityLabel("\(Words.name(kind)), \(Words.count(inside.count))").accessibilityAddTraits(.isButton)
            }
        }
        .padding(.top, 24).blurFade(index: 4)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: store.screens.count)
    }

    @ViewBuilder private var hits: some View {
        let found = store.screens.lazy.map { ($0, Words.marks(word, in: $0)) }.filter { !$0.1.isEmpty }.prefix(60)
        if found.isEmpty {
            Text("Nothing says \u{201C}\(word.trimmingCharacters(in: .whitespaces))\u{201D}." + (store.isReading ? " Some aren't read yet." : "")).font(K.sans(16)).foregroundStyle(K.muted).padding(.top, 26).padding(.horizontal, 4)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 18) {
                ForEach(Array(found), id: \.0.id) { screen, marks in
                    Button { show(screen) } label: {
                        VStack(spacing: 8) {
                            GeometryReader { box in
                                let tall = box.size.width * ScreenPicture.shape, y = CGFloat(marks[0].y) / 1000 * tall
                                ScreenPicture(id: screen.id, width: box.size.width, corner: 0).overlay { ScreenMarks(marks: marks) }
                                    .frame(width: box.size.width, height: tall).offset(y: -max(0, min(y - box.size.height * 0.42, tall - box.size.height)))
                            }
                            .aspectRatio(1.02, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                            HStack { Text(Words.name(screen.kind)).font(K.sans(15, bold: true)); Spacer(minLength: 4); Text(Words.when(screen.taken, now: now)).font(K.sans(14)).foregroundStyle(K.muted) }
                                .lineLimit(1).foregroundStyle(K.fg).padding(.horizontal, 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .pressable().accessibilityElement(children: .ignore).accessibilityLabel("\(screen.title), \(Words.when(screen.taken, now: now))").accessibilityAddTraits(.isButton)
                }
            }
            .padding(.top, 20)
        }
    }

    // MARK: One pile

    private func pilePage(_ kind: PocketScreen.Kind) -> some View {
        let inside = store.screens.filter { $0.kind == kind }, last = inside.first.map { Words.when($0.taken, now: now) } ?? ""
        return QuietPage(title: Words.name(kind), bold: "\(inside.count) in \(Words.name(kind)).", rest: "The newest is from \(last.first?.isNumber == true && !last.hasSuffix("ago") ? last : last.lowercased()).",
                         back: { withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { pile = nil } }) { EmptyView() } content: {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(inside) { screen in
                    Button { show(screen) } label: {
                        ScreenPicture(id: screen.id, width: 112, corner: 15).matchedGeometryEffect(id: screen.id, in: room, isSource: pile != nil && one?.id != screen.id).aspectRatio(1 / ScreenPicture.shape, contentMode: .fit)
                    }
                    .pressable().accessibilityLabel("\(screen.title), \(Words.when(screen.taken, now: now))")
                }
            }
        }
    }
}

/// A screenshot, filled into whatever it's given.
struct ScreenPicture: View {
    let id: String
    let width: CGFloat
    let corner: CGFloat
    /// As tall as this iPhone's own.
    static let shape: CGFloat = 844 / 390
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    private static let kept: NSCache<NSString, UIImage> = { let cache = NSCache<NSString, UIImage>(); cache.totalCostLimit = 80_000_000; return cache }()

    init(id: String, width: CGFloat, corner: CGFloat) {
        self.id = id; self.width = width; self.corner = corner
        // A smaller one will do until the sharp one is there.
        _image = State(initialValue: Self.kept.object(forKey: "\(id) \(Int(width))" as NSString) ?? Self.kept.object(forKey: id as NSString))
    }

    var body: some View {
        Color.clear
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } else { K.track } }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(K.border, lineWidth: corner > 0 ? 1 : 0))
            .background(K.card, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .task(id: id) {
                if PocketDemo.isOn { image = PocketDemo.screenPicture(id); return }
                guard Self.kept.object(forKey: "\(id) \(Int(width))" as NSString) == nil else { return }
                guard let found = await ScreensStore.picture(id, width: width * scale) else { return }
                Self.kept.setObject(found, forKey: "\(id) \(Int(width))" as NSString, cost: Int(found.size.width * found.size.height * found.scale * found.scale * 4))
                Self.kept.setObject(found, forKey: id as NSString)
                withAnimation(Motion.quick) { image = found }
            }
    }
}

/// A word's places in a screenshot, as a marker pen would.
struct ScreenMarks: View {
    let marks: [PocketScreenLine]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false
    var body: some View {
        GeometryReader { box in
            ForEach(marks, id: \.self) { mark in
                let w = CGFloat(mark.w) / 1000 * box.size.width + 6, h = CGFloat(mark.h) / 1000 * box.size.height + 3
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(red: 1, green: 0.847, blue: 0.29).opacity(0.5))
                    .frame(width: w, height: h).scaleEffect(x: drawn || reduceMotion ? 1 : 0, anchor: .leading)
                    .offset(x: CGFloat(mark.x) / 1000 * box.size.width - 3, y: CGFloat(mark.y) / 1000 * box.size.height - 1.5)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .onAppear { withAnimation(Motion.respecting(reduceMotion, Motion.reveal.delay(0.12))) { drawn = true } }
    }
}

/// One screenshot, what it says, and the one thing to do with it.
struct ScreenPage: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.openURL) private var openURL
    let screen: PocketScreen
    let word: String
    let room: Namespace.ID
    let now: Date
    let close: () -> Void
    let delete: () -> Void
    typealias Words = PocketScreensPresentation

    /// A day that's gone can't be reminded of.
    private var act: PocketScreen.Act {
        if case .remind(let text, let day) = screen.act, day < now { return .copy(text) }
        return screen.act
    }

    var body: some View {
        let action = Words.action(act)
        VStack(spacing: 0) {
            ZStack {
                Text(Words.name(screen.kind)).font(K.sans(17, bold: true)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                HStack {
                    Button(action: close) { RoundSymbol(symbol: "chevron.left") }.pressable().accessibilityLabel("Back")
                    Spacer()
                    Button(action: delete) { RoundSymbol(symbol: "trash") }.pressable().accessibilityLabel("Delete")
                }
            }
            .frame(height: 56)
            GeometryReader { box in
                let tall = min(box.size.height, 520), wide = tall / ScreenPicture.shape
                ScreenPicture(id: screen.id, width: 300, corner: 30).overlay { ScreenMarks(marks: Words.marks(word, in: screen)) }
                    .matchedGeometryEffect(id: screen.id, in: room).frame(width: wide, height: tall)
                    .shadow(color: .black.opacity(0.14), radius: 24, y: 16).frame(maxWidth: .infinity)
            }
            .padding(.top, 8)
            VStack(alignment: .leading, spacing: 4) {
                Text(screen.title).font(K.sans(25, bold: true)).tracking(-0.8).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text(Words.when(screen.taken, now: now)).font(K.sans(16)).foregroundStyle(K.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 20).blurFade(index: 1)
            HStack(spacing: 8) {
                button("Copy all text", "doc.on.doc", primary: false) { UIPasteboard.general.string = screen.text; done("Text copied") }.disabled(screen.lines.isEmpty)
                button(action.title, action.symbol, primary: true) { run(action.done) }
            }
            .padding(.top, 26).padding(.bottom, 12).blurFade(index: 2)
        }
        .foregroundStyle(K.fg).padding(.horizontal, 16).background(K.bg.ignoresSafeArea())
        .accessibilityAction(.escape, close)
    }

    private func button(_ title: String, _ symbol: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)); Text(title).font(K.sans(15, bold: true)).lineLimit(1).minimumScaleFactor(0.85) }.padding(.horizontal, 10).modifier(WideCapsule(primary: primary))
        }
        .pressable()
    }

    private func done(_ line: String) { Haptics.success(); model.show(line, ok: true) }

    private func run(_ line: String?) {
        if let url = Words.link(act) {
            openURL(url) { opened in if !opened { Haptics.warning(); model.show("That app isn't on this iPhone", ok: false) } }
            return
        }
        switch act {
        case .copy(let text), .password(let text): UIPasteboard.general.string = text; if let line { done(line) }
        case .remind(let text, let day): Task { if await remind(text, day) { if let line { done(line) } } else { Haptics.warning(); model.show("Allow Reminders for Pocket in Settings", ok: false) } }
        case .mac:
            guard PocketDemo.isOn || model.canControl() else { Haptics.warning(); model.show(model.controlProblem() ?? "Your Mac is out of reach right now.", ok: false); return }
            Task {
                guard let file = await ScreensStore.file(screen.id) else { Haptics.warning(); model.show("The picture couldn't be opened", ok: false); return }
                FilesStore.shared.upload(file, name: file.lastPathComponent, to: nil, temporary: true, model: model)
                done("On its way to your Mac")
            }
        case .find, .celengan, .map, .open: break
        }
    }

    private func remind(_ text: String, _ day: Date) async -> Bool {
        guard !PocketDemo.isOn else { return true }
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true, let list = store.defaultCalendarForNewReminders() else { return false }
        let item = EKReminder(eventStore: store)
        item.calendar = list; item.title = text; item.notes = "From a screenshot"
        item.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: day)
        item.addAlarm(EKAlarm(absoluteDate: day))
        return (try? store.save(item, commit: true)) != nil
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
