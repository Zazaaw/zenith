// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import QuickLook
import SwiftUI

/// All of Drive, folder by folder, as pictures or as a list.
struct DriveBrowser: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path: [PocketDriveItem] = []

    var body: some View {
        NavigationStack(path: $path) {
            DriveFolderPage(folder: nil)
                .navigationDestination(for: PocketDriveItem.self) { DriveFolderPage(folder: $0) }
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.font(K.sans(15, bold: true)) } }
        }
        .tint(K.fg)
        .presentationBackground(K.bg)
    }
}

private struct DriveFolderPage: View {
    @Environment(PocketModel.self) private var model
    @AppStorage("pocket.drive.list") private var asList = false
    /// Nil is the top of Drive, where finding looks everywhere.
    let folder: PocketDriveItem?

    @State private var files: [PocketDriveItem]?
    @State private var found: [PocketDriveItem]?
    @State private var query = ""
    @State private var trouble: DriveTrouble?
    @State private var opened: PocketDriveItem?
    @State private var sharing: PocketDriveItem?

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    private var shown: [PocketDriveItem]? {
        guard !query.isEmpty else { return files }
        return folder == nil ? found : files?.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            Group {
                if let trouble {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(trouble.line).font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
                        Button { Task { await load() } } label: { Text("Try again").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable()
                    }
                    .padding(.top, 20)
                } else if let shown {
                    if shown.isEmpty {
                        Text(query.isEmpty ? "This folder is empty." : "Nothing called \u{201C}\(query)\u{201D}.").font(K.sans(16)).foregroundStyle(K.muted)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 20)
                    } else if asList { list(shown) } else { grid(shown) }
                } else {
                    LazyVGrid(columns: columns, spacing: 22) { ForEach(0..<6, id: \.self) { _ in Skeleton(height: 170, radius: 22) } }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background(K.bg)
        .navigationTitle(folder?.name ?? "Drive")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, prompt: folder == nil ? "Find anything in Drive" : "Find in this folder")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { Haptics.select(); withAnimation(Motion.spring) { asList.toggle() } } label: { Image(systemName: asList ? "square.grid.2x2" : "list.bullet") }
                    .accessibilityLabel(asList ? "Show as pictures" : "Show as a list")
                if let folder { Button("Share") { sharing = folder }.font(K.sans(15, bold: true)) }
            }
        }
        .task { if files == nil { await load() } }
        .refreshable { await load() }
        .task(id: query) {
            guard folder == nil, !query.isEmpty else { found = nil; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let answer = await DriveStore.shared.find(query)
            guard !Task.isCancelled else { return }
            switch answer {
            case .success(let items): found = items; trouble = nil
            case .failure(let why): trouble = why
            }
        }
        .onChange(of: query) { if trouble != nil, files != nil { trouble = nil } }
        .sheet(item: $opened) { DriveFileSheet(item: $0).environment(model) }
        .sheet(item: $sharing) { DriveShareSheet(item: $0).environment(model) }
    }

    private func load() async {
        switch await DriveStore.shared.folder(folder?.id ?? "root") {
        case .success(let next): files = next.files; trouble = nil
        case .failure(let why): if !Task.isCancelled { trouble = why }
        }
    }

    private func grid(_ items: [PocketDriveItem]) -> some View {
        let shape = PocketDriveCard.shape(PocketDriveCard.all(items)) ?? 1.12
        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in entry(item) { DriveTile(item: item, tint: DriveInk.at(index), shape: shape) } }
        }
    }

    private func list(_ items: [PocketDriveItem]) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                entry(item) {
                    HStack(spacing: 14) {
                        DriveArt(item: item, tint: DriveInk.at(index)).frame(width: 56, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PocketDrivePresentation.title(item)).font(K.sans(16, bold: true)).foregroundStyle(K.fg).lineLimit(1)
                            Text(PocketDrivePresentation.meta(item)).font(K.sans(13)).foregroundStyle(K.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if item.folder { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(K.faint) }
                    }
                    .frame(minHeight: 60).contentShape(Rectangle())
                }
            }
        }
    }

    @ViewBuilder private func entry(_ item: PocketDriveItem, @ViewBuilder label: () -> some View) -> some View {
        Group {
            if item.folder { NavigationLink(value: item, label: label) } else { Button { opened = item } label: { label() } }
        }
        .buttonStyle(PressStyle())
        .contextMenu { Button("Share", systemImage: "link") { sharing = item } }
    }
}

/// One file: a look at it, opening it, and sharing it.
struct DriveFileSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PocketDriveItem
    @State private var preview: URL?
    @State private var part: Double?
    @State private var work: Task<Void, Never>?
    @State private var sharing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: "") { dismiss() }
                DriveArt(item: item, tint: DriveInk.at(item.id.utf8.reduce(0) { $0 + Int($1) }), big: true)
                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                Text(PocketDrivePresentation.title(item)).font(K.sans(28, bold: true)).tracking(-0.9).lineLimit(3)
                    .padding(.horizontal, 4).padding(.top, 20)
                Text([PocketDrivePresentation.meta(item), item.changed.map { "changed " + $0.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB"))) }].compactMap { $0 }.joined(separator: ", "))
                    .font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 5)
                HStack(spacing: 10) {
                    Button(action: open) {
                        Text(part.map { "\(Int($0 * 100))%" } ?? "Open").font(K.sans(15, bold: true)).monospacedDigit().contentTransition(.numericText()).modifier(WideCapsule(primary: true))
                    }
                    .pressable().accessibilityHint(part == nil ? "" : "Press to stop")
                    Button { sharing = true } label: { Text("Share").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: false)) }.pressable()
                }
                .padding(.top, 22)
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.large]).presentationCornerRadius(32)
        .quickLookPreview($preview)
        .sheet(isPresented: $sharing) { DriveShareSheet(item: item).environment(model) }
        .onDisappear { if preview == nil { work?.cancel() } }
    }

    /// Pressed again while it comes down, it stops.
    private func open() {
        if part != nil { work?.cancel(); withAnimation(Motion.quick) { part = nil }; return }
        withAnimation(Motion.quick) { part = 0 }
        work = Task {
            let answer = await DriveStore.shared.fetch(item) { now in if part != nil { withAnimation(Motion.quick) { part = now } } }
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { part = nil }
            switch answer {
            case .success(let url): preview = url
            case .failure(let why): Haptics.failure(); model.show(why.line, ok: false); dismiss()
            }
        }
    }
}

// MARK: - Links

/// 1, 7 or 30 days, a day of your own, or no end.
private struct LifePicker: View {
    @Binding var life: PocketDriveLife?
    @State private var day = Date().addingTimeInterval(14 * 86_400)

    private var dated: Bool { if case .date = life { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                chip("1 day", life == .days(1)) { life = .days(1) }
                chip("7 days", life == .days(7)) { life = .days(7) }
                chip("30 days", life == .days(30)) { life = .days(30) }
                chip("A date", dated) { life = .date(day) }
                chip("No end", life == .always) { life = .always }
            }
            if dated {
                DatePicker("Closes at the end of", selection: $day, in: Date()..., displayedComponents: .date)
                    .font(K.sans(15)).padding(.horizontal, 16).frame(height: 56).surface(radius: 18)
                    .onChange(of: day) { life = .date(day) }
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .animation(Motion.spring, value: dated)
    }

    private func chip(_ title: String, _ on: Bool, _ pick: @escaping () -> Void) -> some View {
        DriveChip(title: title, on: on, pick: pick)
    }
}

private struct DriveChip: View {
    let title: String
    let on: Bool
    let pick: () -> Void
    var body: some View {
        Button { Haptics.select(); withAnimation(Motion.spring) { pick() } } label: {
            Text(title).font(K.sans(14, bold: true)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on ? K.inverse : K.fg)
                .frame(maxWidth: .infinity).frame(height: 46).background(on ? K.fg : K.track, in: Capsule()).contentShape(Capsule())
        }
        .pressable(haptic: false).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct LookPicker: View {
    @Binding var look: PocketDriveLink.Look
    var body: some View {
        HStack(spacing: 8) { ForEach(PocketDriveLink.Look.allCases, id: \.self) { each in DriveChip(title: each.rawValue.capitalized, on: look == each) { look = each } } }
    }
}

/// Only opening it, or also picking the good ones and marking what feels off.
private struct AskPicker: View {
    @Binding var asks: Bool
    @Binding var most: Int
    let folder: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                DriveChip(title: "Just open it", on: !asks) { asks = false }
                DriveChip(title: "Pick and mark", on: asks) { asks = true }
            }
            if asks {
                VStack(alignment: .leading, spacing: 0) {
                    if folder {
                        Text("How many can they pick?").font(K.sans(15, bold: true)).padding(.horizontal, 4).padding(.top, 20).padding(.bottom, 10)
                        HStack(spacing: 8) { ForEach([0, 1, 2, 3, 5], id: \.self) { each in DriveChip(title: each == 0 ? "Any" : "\(each)", on: most == each) { most = each } } }
                    }
                    Text("They star the ones they like, press a spot that feels off and write why. You read it here.")
                        .font(K.sans(14)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 12)
                }
                .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .animation(Motion.spring, value: asks)
    }
}

private func question(_ text: String) -> some View { Text(text).font(K.sans(15, bold: true)).padding(.horizontal, 4).padding(.top, 24).padding(.bottom, 10) }

/// What's really inside, laid out the way it will open. The pictures glide
/// from one layout to the next.
private struct FolderPreview: View {
    let root: String
    let look: PocketDriveLink.Look
    @State private var cards: [PocketDriveCard]?
    @State private var failed = false
    @Namespace private var space

    private let height: CGFloat = 232

    var body: some View {
        if !failed {
            VStack(alignment: .leading, spacing: 10) {
                GeometryReader { geometry in
                    if let cards {
                        if cards.isEmpty {
                            Image(systemName: "folder").font(.system(size: 34, weight: .semibold)).foregroundStyle(K.faint).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            layout(cards, width: geometry.size.width - 32).padding(16).frame(width: geometry.size.width, height: height, alignment: .top)
                        }
                    } else { Skeleton(height: height, radius: 26) }
                }
                .frame(height: height)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .surface(radius: 26)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                Text(cards.map { PocketDrivePresentation.inside($0) + "." } ?? "Looking inside.").font(K.sans(14)).foregroundStyle(K.muted).contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
            .animation(Motion.spring, value: look)
            .animation(Motion.spring, value: cards == nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cards.map { "Preview. " + PocketDrivePresentation.inside($0) } ?? "Looking inside")
            .task(id: root) {
                switch await DriveStore.shared.folder(root) {
                case .success(let folder): cards = PocketDriveCard.all(folder.files)
                // The link can still be made; only the look inside is missing.
                case .failure: if !Task.isCancelled { failed = true }
                }
            }
        }
    }

    @ViewBuilder private func layout(_ cards: [PocketDriveCard], width: CGFloat) -> some View {
        let shape = PocketDriveCard.shape(cards) ?? 1.12, first = Array(cards.prefix(8).enumerated())
        switch look {
        case .grid:
            let across = shape < 0.9 ? 4 : 3, side = (width - CGFloat(across - 1) * 10) / CGFloat(across)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 10), count: across), spacing: 12) {
                ForEach(first, id: \.element.id) { index, card in
                    VStack(alignment: .leading, spacing: 5) {
                        art(card, index, side, side / shape)
                        Text(card.name).font(K.sans(11, bold: true)).lineLimit(1).frame(width: side, alignment: .leading)
                    }
                }
            }
        case .stack:
            ZStack(alignment: .top) {
                ForEach(first.prefix(4), id: \.element.id) { index, card in
                    let tall: CGFloat = 116
                    VStack(alignment: .leading, spacing: 8) {
                        Text(card.name).font(K.sans(13, bold: true)).lineLimit(1).frame(height: 20)
                        HStack(spacing: 8) {
                            art(card, index, min(width - 28, tall * shape), tall)
                            if index == 0, let back = card.back { picture(back, 0, tall * shape, tall).transition(.opacity) }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9).frame(width: width, height: 162, alignment: .topLeading)
                    .background(K.bg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                    .offset(y: index == 0 ? 0 : 162 + CGFloat(index - 1) * 36 - 6)
                }
            }
        case .list:
            VStack(spacing: 8) {
                ForEach(first.prefix(5), id: \.element.id) { index, card in
                    HStack(spacing: 12) {
                        art(card, index, shape < 0.9 ? 28 : 46, shape < 0.9 ? 28 / shape : 38)
                        Text(card.name).font(K.sans(14, bold: true)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(card.back == nil ? PocketDrivePresentation.meta(card.front) : "Front and back").font(K.sans(12)).foregroundStyle(K.muted).lineLimit(1)
                    }
                }
            }
        }
    }

    private func art(_ card: PocketDriveCard, _ index: Int, _ width: CGFloat, _ height: CGFloat) -> some View {
        picture(card.front, index, width, height).matchedGeometryEffect(id: card.id, in: space)
    }
    private func picture(_ item: PocketDriveItem, _ index: Int, _ width: CGFloat, _ height: CGFloat) -> some View {
        let edge = RoundedRectangle(cornerRadius: min(12, width * 0.2), style: .continuous)
        return DriveArt(item: item, tint: DriveInk.at(index)).frame(width: width, height: height).clipShape(edge).overlay(edge.strokeBorder(K.border, lineWidth: 1))
    }
}

/// The link itself, to copy or send.
private struct LinkCard: View {
    let link: PocketDriveLink
    @State private var copied = false

    var body: some View {
        if let url = DriveStore.shared.address(link) {
            VStack(alignment: .leading, spacing: 12) {
                Text(url.absoluteString.replacingOccurrences(of: "https://", with: "")).font(K.sans(15)).foregroundStyle(K.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 54).surface(radius: 18)
                HStack(spacing: 10) {
                    ShareLink(item: url) { Text("Send").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable()
                    Button {
                        UIPasteboard.general.url = url; Haptics.success(); withAnimation(Motion.spring) { copied = true }
                        Task { try? await Task.sleep(for: .seconds(1.6)); withAnimation(Motion.spring) { copied = false } }
                    } label: { Text(copied ? "Copied" : "Copy").font(K.sans(15, bold: true)).contentTransition(.opacity).modifier(WideCapsule(primary: false)) }
                    .pressable(haptic: false)
                }
            }
        }
    }
}

/// Making a link for one folder or file.
struct DriveShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: PocketDriveItem
    @State private var title = ""
    @State private var look = PocketDriveLink.Look.grid
    @State private var life: PocketDriveLife? = .days(7)
    @State private var asks = false
    @State private var most = 0
    @State private var made: PocketDriveLink?
    @State private var making = false
    @State private var trouble: DriveTrouble?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: "") { dismiss() }
                if let made { done(made).transition(.blurReplace) } else { form.transition(.blurReplace) }
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.large]).presentationCornerRadius(32)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.drive)) { note in
            if let name = note.object as? String, name.hasPrefix("look-"), let next = PocketDriveLink.Look(rawValue: String(name.dropFirst(5))) { look = next }
            if note.object as? String == "ask" { asks = true; most = 3 }
        }
        #endif
        .onAppear { if title.isEmpty { title = String(PocketDrivePresentation.title(item).prefix(120)) } }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.folder ? "Share this folder." : "Share this file.").font(K.sans(32, bold: true)).tracking(-0.9).padding(.horizontal, 4)
            Text(item.folder ? "They can open what's inside it, and nothing else in your Drive." : "They can open this file, and nothing else in your Drive.")
                .font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 6)
            if item.folder { FolderPreview(root: item.id, look: look).padding(.top, 22) }
            question("The title they see")
            TextField("Title", text: $title, prompt: Text("Title").foregroundStyle(K.muted)).font(K.sans(16)).focused($typing).submitLabel(.done)
                .padding(.horizontal, 16).frame(height: 54).surface(radius: 18)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(typing ? K.fg : .clear, lineWidth: 1.5))
                .onChange(of: title) { if title.count > 120 { title = String(title.prefix(120)) } }
            question("What they can do"); AskPicker(asks: $asks, most: $most, folder: item.folder)
            if item.folder { question("How it opens"); LookPicker(look: $look) }
            question("Open for")
            LifePicker(life: $life)
            if let trouble { Text(trouble.line).font(K.sans(14)).foregroundStyle(K.red).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 16) }
            Button(action: make) { Text(making ? "Making it" : "Make the link").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                .pressable().disabled(making || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).padding(.top, 28)
        }
    }

    private func done(_ link: PocketDriveLink) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(link.title).font(K.sans(32, bold: true)).tracking(-0.9).lineLimit(4).padding(.horizontal, 4)
            Text("The link is ready. " + PocketDrivePresentation.line(link, now: Date()) + ".").font(K.sans(16)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 6).padding(.bottom, 24)
            LinkCard(link: link)
            Text("The preview in a chat shows the title and the first pictures inside.").font(K.sans(13)).foregroundStyle(K.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 16)
        }
    }

    private func make() {
        guard !making, let life else { return }
        making = true; typing = false; trouble = nil
        Task {
            let answer = await DriveStore.shared.share(item, title: title, view: look, life: life, review: asks, most: item.folder ? most : 0)
            making = false
            switch answer {
            case .success(let link): Haptics.success(); withAnimation(Motion.spring) { made = link }
            case .failure(let why): Haptics.failure(); trouble = why
            }
        }
    }
}

/// A link already out: sending it again, how long it stays, closing it.
struct DriveLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var link: PocketDriveLink
    @State private var life: PocketDriveLife?
    @State private var look: PocketDriveLink.Look
    @State private var busy = false
    @State private var trouble: DriveTrouble?
    @State private var removing = false
    @State private var asks: Bool
    @State private var most: Int
    @State private var answers: [PocketDriveAnswer]?

    init(link: PocketDriveLink) {
        _asks = State(initialValue: link.asks); _most = State(initialValue: link.most ?? 0)
        _link = State(initialValue: link); _look = State(initialValue: link.view); _life = State(initialValue: link.until == nil ? .always : nil)
    }

    var body: some View {
        let open = link.isOpen(now: Date())
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: "") { dismiss() }
                Text(link.title).font(K.sans(32, bold: true)).tracking(-0.9).lineLimit(4).padding(.horizontal, 4)
                Text(PocketDrivePresentation.line(link, now: Date()) + ".").font(K.sans(16)).foregroundStyle(K.muted).contentTransition(.numericText())
                    .padding(.horizontal, 4).padding(.top, 6).padding(.bottom, 24)
                if let answers {
                    ForEach(answers) { DriveAnswerView(answer: $0, most: link.most).padding(.bottom, 34) }
                } else if (link.answers ?? 0) > 0 { Skeleton(height: 190, radius: 26).padding(.bottom, 34) }
                if open { LinkCard(link: link).transition(.blurReplace) }
                question(open ? "Open for, from now" : "Open it again for")
                LifePicker(life: $life).disabled(busy)
                question("What they can do"); AskPicker(asks: $asks, most: $most, folder: link.folder != 0).disabled(busy)
                if link.folder != 0 {
                    question("How it opens"); LookPicker(look: $look).disabled(busy)
                    FolderPreview(root: link.root, look: look).padding(.top, 14)
                }
                if let trouble { Text(trouble.line).font(K.sans(14)).foregroundStyle(K.red).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 16) }
                if open {
                    Button { change(.init(shut: true)) } label: { Text("Close the link now").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: false)) }
                        .pressable().disabled(busy).padding(.top, 28)
                }
                Button("Delete the link") { removing = true }.font(K.sans(14, bold: true)).foregroundStyle(K.red).frame(maxWidth: .infinity, minHeight: 50).disabled(busy).padding(.top, open ? 4 : 22)
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.large]).presentationCornerRadius(32)
        // Picking a time also opens a link that was closed.
        .onChange(of: life) { _, next in if let next { change(.init(life: next, shut: false)) } }
        .onChange(of: look) { _, next in if next != link.view { change(.init(view: next)) } }
        .onChange(of: asks) { _, next in if next != link.asks { change(.init(review: next)) } }
        .onChange(of: most) { _, next in if next != link.most ?? 0 { change(.init(most: next)) } }
        .task {
            guard (link.answers ?? 0) > 0 || link.asks else { return }
            switch await DriveStore.shared.answers(link) {
            case .success(let all): withAnimation(Motion.spring) { answers = all }
            case .failure(let why): if !Task.isCancelled { withAnimation(Motion.spring) { answers = []; trouble = why } }
            }
        }
        .confirmationDialog("Delete this link?", isPresented: $removing, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { remove() }
        } message: { Text("The address stops working for good. The files stay in your Drive.") }
    }

    private func change(_ change: PocketDriveChange) {
        busy = true; trouble = nil
        Task {
            let why = await DriveStore.shared.change(link, change)
            withAnimation(Motion.spring) {
                busy = false; trouble = why
                // A time that didn't take can be pressed again.
                if why != nil { life = nil }
                if let next = DriveStore.shared.links?.first(where: { $0.id == link.id }) { link = next; look = next.view; asks = next.asks; most = next.most ?? 0; if next.shut != 0 { life = nil } }
            }
            if why == nil { Haptics.success() } else { Haptics.failure() }
        }
    }

    private func remove() {
        busy = true
        Task {
            if let why = await DriveStore.shared.remove(link) { busy = false; trouble = why; Haptics.failure() } else { Haptics.success(); dismiss() }
        }
    }
}

// MARK: - Answers

/// What one person said: how many they picked, those pictures, and each
/// marked picture whole, with its spots numbered.
private struct DriveAnswerView: View {
    let answer: PocketDriveAnswer
    let most: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PocketDrivePresentation.said(answer, most: most)).font(K.sans(27, bold: true)).tracking(-0.8).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(answer.sent.formatted(.relative(presentation: .named, unitsStyle: .wide).locale(Locale(identifier: "en_GB"))).capitalizedFirst + ".").font(K.sans(15)).foregroundStyle(K.muted).padding(.top, 3)
            if !answer.picks.isEmpty {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(answer.picks.enumerated()), id: \.element.f) { index, pick in
                            let item = PocketDriveItem(id: pick.f, name: pick.n, kind: "", look: true)
                            VStack(alignment: .leading, spacing: 8) {
                                DriveWhole(item: item, tint: DriveInk.at(index), height: 132) { Color.clear }
                                Label(PocketDrivePresentation.title(item), systemImage: "star.fill").font(K.sans(14, bold: true)).labelStyle(TightLabel()).lineLimit(1)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden).scrollClipDisabled().padding(.horizontal, -20).padding(.top, 16)
            }
            ForEach(Array(answer.marked.enumerated()), id: \.element.id) { index, each in
                VStack(alignment: .leading, spacing: 12) {
                    DriveWhole(item: .init(id: each.id, name: each.name, kind: "", look: true), tint: DriveInk.at(index), big: true, height: nil) {
                        GeometryReader { geometry in
                            ForEach(Array(each.notes.enumerated()), id: \.offset) { number, note in
                                NoteNumber(number: number + 1).overlay(Circle().strokeBorder(K.bg, lineWidth: 2.5).padding(-2.5))
                                    .position(x: geometry.size.width * note.x / 100, y: geometry.size.height * note.y / 100)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(each.notes.enumerated()), id: \.offset) { number, note in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                NoteNumber(number: number + 1)
                                Text(verbatim: note.t).font(K.sans(16)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.top, 24)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

private struct NoteNumber: View {
    let number: Int
    var body: some View { Text("\(number)").font(K.sans(13, bold: true)).monospacedDigit().foregroundStyle(K.inverse).frame(width: 27, height: 27).background(K.fg, in: Circle()) }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 6) { configuration.icon.font(.system(size: 11)); configuration.title } }
}

/// A picture never cut: as wide as there is room, or as tall as asked.
private struct DriveWhole<Marks: View>: View {
    let item: PocketDriveItem
    let tint: Color
    var big = false
    let height: CGFloat?
    @ViewBuilder let marks: () -> Marks
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 22, style: .continuous), ratio = image.map { $0.size.width / max(1, $0.size.height) } ?? 1.5
        ZStack {
            K.card
            if let image { Image(uiImage: image).resizable().transition(.opacity) }
            else if missing { Image(systemName: "photo").font(.system(size: 30, weight: .semibold)).foregroundStyle(tint) }
        }
        .overlay { if image != nil { marks() } }
        .frame(width: height.map { $0 * ratio }, height: height)
        .aspectRatio(ratio, contentMode: .fit)
        .clipShape(edge).overlay(edge.strokeBorder(K.border, lineWidth: 1))
        .animation(Motion.quick, value: image)
        .task(id: item.id) { image = await DriveStore.shared.picture(item, big: big); missing = image == nil }
        .accessibilityHidden(true)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
