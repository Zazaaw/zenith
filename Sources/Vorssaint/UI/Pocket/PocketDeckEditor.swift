// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Zenith fork: Pocket Deck's editor. The actions on the left, the phone's
/// grid in the middle (upright or on its side, page by page, a folder at a
/// time), the picked key on the right. Every change is saved at once and
/// reaches the phone a moment later (PocketDeckPart).
enum PocketDeckEditorWindow {
    private static var window: NSWindow?

    static func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Pocket Deck"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 980, height: 620)
        window.contentView = NSHostingView(rootView: PocketDeckEditor())
        window.center()
        window.setFrameAutosaveName("ZenithPocketDeckEditor")
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - The editor

struct PocketDeckEditor: View {
    @ObservedObject private var store = PocketDeckStore.shared
    @State private var folder: String?
    @State private var layout: PocketDeckLayout = .upright
    @State private var page = 0
    @State private var selection: String?

    private var keys: [PocketDeckKey] { store.deck.keys(in: folder) }
    /// Zenith fork: a profile is a deck of its own on the phone, with no Back key.
    private var inProfile: Bool { store.deck.isProfile(folder) }
    private var inFolder: Bool { folder != nil && !inProfile }
    private var pages: [[PocketDeckSlot]] { PocketDeckPaging.pages(keys, layout: layout, inFolder: inFolder) }

    var body: some View {
        HStack(spacing: 0) {
            PocketDeckLibrary(inFolder: folder != nil) { add($0) }
                .frame(width: 236)
            Divider()
            center
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            PocketDeckInspector(selection: $selection, openFolder: open)
                .frame(width: 320)
        }
        .padding(.top, 28)
        .frame(minWidth: 980, minHeight: 620)
        .onChange(of: layout) { _, _ in keepSelectionInView() }
        .onChange(of: store.deck) { _, _ in
            page = min(page, pages.count - 1)
            if let folder, store.deck.folder(folder) == nil, !store.deck.isProfile(folder) { self.folder = nil; page = 0 }
            if let selection, store.deck.key(selection) == nil { self.selection = nil }
        }
        .onDeleteCommand {
            guard let selection else { return }
            store.update { $0.remove(selection) }
        }
    }

    // MARK: Grid

    private var center: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                crumbs
                Spacer()
                Picker("", selection: $layout) {
                    Label("Upright", systemImage: "iphone").tag(PocketDeckLayout.upright)
                    Label("On its side", systemImage: "iphone.landscape").tag(PocketDeckLayout.side)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            pageTabs
            PocketDeckGrid(slots: pages[min(page, pages.count - 1)], layout: layout, selection: $selection,
                           openFolder: open, closeFolder: close)
            Text(inProfile ? "Shown on the phone while this app is in front on the Mac, the main deck a tap away."
                 : folder == nil ? "Drag keys to change their order. Double-click a folder to open it. ⌫ deletes the picked key."
                               : "This folder's keys. Back, on each page, is the phone's way out.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    private var crumbs: some View {
        HStack(spacing: 6) {
            profileMenu
            if inFolder, let folder, let key = store.deck.key(folder) {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                Text(key.title.isEmpty ? "Folder" : key.title).font(.system(size: 17, weight: .semibold))
            }
            Text(countLine).font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 6)
        }
    }

    /// Zenith fork: the main deck, or one app's profile.
    private var profileMenu: some View {
        let profile = store.deck.profiles.first { $0.id == folder }
        return Menu {
            Button("Main deck") { show(nil) }
            if !store.deck.profiles.isEmpty {
                Section("Profiles") {
                    ForEach(store.deck.profiles) { item in Button(item.name) { show(item.id) } }
                }
            }
            Divider()
            Button("New profile for an app…") { newProfile() }
                .disabled(store.deck.profiles.count >= PocketDeck.maxProfiles)
            if let profile {
                Button("Delete the \(profile.name) profile", role: .destructive) {
                    store.update { $0.removeProfile(profile.id) }
                    show(nil)
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let profile, let icon = PocketDeckIcons.image(profile.bundleID) {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                Text(profile?.name ?? "Deck").font(.system(size: 17, weight: .semibold))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func show(_ container: String?) {
        folder = container
        page = 0
        selection = nil
    }

    private func newProfile() {
        guard let url = PocketDeckPickers.app(), let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return }
        let name = PocketDeckIcons.appName(bundleID) ?? url.deletingPathExtension().lastPathComponent
        var made: String?
        store.update { made = $0.addProfile(bundleID: bundleID, name: name) }
        if let made { show(made) } else { ZenithQuiet.beep() }
    }

    private var countLine: String {
        let count = keys.count
        return count == 1 ? "1 key" : "\(count) keys"
    }

    private var pageTabs: some View {
        HStack(spacing: 6) {
            ForEach(pages.indices, id: \.self) { index in
                Button { page = index } label: {
                    Text("Page \(index + 1)")
                        .font(.system(size: 12, weight: index == page ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(index == page ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    // MARK: Changes

    private func add(_ key: PocketDeckKey) {
        var added = false
        store.update { added = $0.insert(key, in: folder) }
        guard added else { ZenithQuiet.beep(); return }
        selection = key.id
        page = PocketDeckPaging.page(of: key.id, in: keys, layout: layout, inFolder: inFolder)
    }

    private func open(_ id: String) {
        guard store.deck.folder(id) != nil else { return }
        folder = id
        page = 0
        selection = nil
    }

    private func close() {
        guard let folder, !inProfile else { return }
        self.folder = nil
        selection = folder
        keepSelectionInView()
    }

    private func keepSelectionInView() {
        guard let selection else { page = min(page, pages.count - 1); return }
        page = PocketDeckPaging.page(of: selection, in: keys, layout: layout, inFolder: inFolder)
    }
}

// MARK: - Grid

private struct PocketDeckGrid: View {
    let slots: [PocketDeckSlot]
    let layout: PocketDeckLayout
    @Binding var selection: String?
    let openFolder: (String) -> Void
    let closeFolder: () -> Void
    @ObservedObject private var store = PocketDeckStore.shared

    private var side: CGFloat { layout == .upright ? 92 : 84 }

    var body: some View {
        let columns = Array(repeating: GridItem(.fixed(side), spacing: 12), count: layout.columns)
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(0..<layout.perPage, id: \.self) { index in
                cell(index < slots.count ? slots[index] : nil)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color(white: 0.04)))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func cell(_ slot: PocketDeckSlot?) -> some View {
        switch slot {
        case .key(let key):
            PocketDeckTile(key: key, side: side, selected: selection == key.id)
                .onTapGesture(count: 2) { if case .folder = key.action { openFolder(key.id) } }
                .simultaneousGesture(TapGesture().onEnded { selection = key.id })
                .draggable(key.id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first, id != key.id else { return false }
                    store.update { $0.move(id, before: key.id) }
                    return true
                }
        case .back:
            PocketDeckKeyFace(symbol: "chevron.backward", title: "Back", tint: .gray, side: side, dashed: false)
                .onTapGesture { closeFolder() }
        case nil:
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: side, height: side)
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    store.update { $0.move(id, before: nil) }
                    return true
                }
        }
    }
}

/// A key as the phone draws it.
struct PocketDeckTile: View {
    let key: PocketDeckKey
    let side: CGFloat
    var selected = false

    var body: some View {
        let face = PocketDeckPresentation.face(key, state: nil, now: Date())
        PocketDeckKeyFace(icon: key.icon, symbol: face.symbol, title: face.title, tint: PocketDeckColors.color(key.tint),
                       side: side, dashed: false)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: selected ? 2.5 : 0))
            .overlay(alignment: .topTrailing) {
                if case .folder = key.action {
                    Image(systemName: "folder.fill").font(.system(size: 9)).foregroundStyle(.secondary).padding(8)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct PocketDeckKeyFace: View {
    var icon: PocketDeckIcon? = nil
    var symbol: String? = nil
    let title: String
    let tint: Color
    let side: CGFloat
    let dashed: Bool

    var body: some View {
        if case .picture(let name)? = icon, let picture = PocketDeckPictureStore.image(name) {
            pictureFace(picture)
        } else {
            plainFace
        }
    }

    /// A picture key: the picture fills the key, its title over the bottom.
    private func pictureFace(_ picture: NSImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Image(nsImage: picture).resizable().interpolation(.high).scaledToFill()
            .frame(width: side, height: side)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(8)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(tint.opacity(0.55), lineWidth: 1.5))
    }

    private var plainFace: some View {
        VStack(spacing: 7) {
            iconView.frame(width: side * 0.38, height: side * 0.38)
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 6)
            }
        }
        .frame(width: side, height: side)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0.14)], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .app(let bundleID)?:
            if let image = PocketDeckIcons.image(bundleID) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().scaleEffect(1.25)
            } else {
                Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(tint)
            }
        case .emoji(let emoji)?:
            Text(emoji).font(.system(size: side * 0.32))
        case .picture?:
            // A picture this Mac no longer has.
            Image(systemName: "photo").resizable().scaledToFit().foregroundStyle(tint).fontWeight(.semibold)
        case .symbol(let name)?:
            Image(systemName: symbol ?? name).resizable().scaledToFit().foregroundStyle(tint).fontWeight(.semibold)
        case nil:
            Image(systemName: symbol ?? "questionmark").resizable().scaledToFit().foregroundStyle(tint).fontWeight(.semibold)
        }
    }
}

enum PocketDeckColors {
    static func color(_ name: String) -> Color {
        switch name {
        case "blue": Color(red: 0.231, green: 0.510, blue: 0.965)
        case "purple": Color(red: 0.659, green: 0.333, blue: 0.969)
        case "amber": Color(red: 0.961, green: 0.620, blue: 0.043)
        case "emerald": Color(red: 0.063, green: 0.725, blue: 0.506)
        case "red": Color(red: 0.937, green: 0.267, blue: 0.267)
        case "pink": Color(red: 0.925, green: 0.282, blue: 0.600)
        case "cyan": Color(red: 0.024, green: 0.714, blue: 0.831)
        default: Color(red: 0.392, green: 0.455, blue: 0.545)
        }
    }
}

// MARK: - Library

private struct PocketDeckLibrary: View {
    let inFolder: Bool
    let add: (PocketDeckKey) -> Void
    @ObservedObject private var workspaces = WorkspaceService.shared

    private struct Item: Identifiable {
        let id = UUID()
        let title: String
        let symbol: String
        let tint: String
        let make: () -> PocketDeckKey?
    }

    private func item(_ title: String, _ symbol: String, _ tint: String, keyTitle: String? = nil,
                      _ action: PocketDeckAction) -> Item {
        Item(title: title, symbol: symbol, tint: tint) {
            PocketDeckKey(title: keyTitle ?? title, icon: .symbol(symbol), tint: tint, action: action)
        }
    }

    private var sections: [(String, [Item])] {
        var open = [
            Item(title: "App…", symbol: "app.badge", tint: "blue") { Self.pickApp() },
            item("Link", "link", "blue", .openURL("https://")),
            Item(title: "File or folder…", symbol: "doc", tint: "blue") { Self.pickFile() },
        ]
        open += workspaces.workspaces.map { workspace in
            item(workspace.name, workspace.symbol, "cyan", .workspace(id: workspace.id.uuidString))
        }
        var flow = [
            item("macOS Shortcut", "square.stack.3d.up.fill", "pink", keyTitle: "", .runShortcut(name: "")),
            item("Timer", "timer", "purple", keyTitle: "Focus", .timer(minutes: 25)),
            item("Several steps", "list.number", "purple", keyTitle: "Steps", .multi([])),
            item("Dial", "dial.medium.fill", "blue", keyTitle: "", .dial(.volume)),
        ]
        if !inFolder { flow.insert(item("Folder", "folder.fill", "slate", .folder([])), at: 0) }
        let press = { (key: PocketRemoteKey, modifiers: PocketModifiers) in
            PocketDeckAction.remote(.shortcut(PocketRemoteKeyPress(key, modifiers)))
        }
        return [
            ("Keyboard", [
                item("Shortcut", "command", "slate", keyTitle: "Copy", press(.character("c"), [.command])),
                item("Type text", "character.cursor.ibeam", "slate", keyTitle: "Text", .typeText("")),
                item("Copy text", "doc.on.clipboard", "slate", keyTitle: "Clip", .copyText("")),
            ]),
            ("Open", open),
            ("Media & sound", [
                item("Play or pause", "playpause.fill", "emerald", keyTitle: "", .remote(.playPause)),
                item("Previous", "backward.fill", "emerald", .remote(.previous)),
                item("Next", "forward.fill", "emerald", .remote(.next)),
                item("Volume down", "speaker.wave.1.fill", "blue", keyTitle: "Quieter", .remote(.volumeDown)),
                item("Volume up", "speaker.wave.3.fill", "blue", keyTitle: "Louder", .remote(.volumeUp)),
                item("Mute", "speaker.slash.fill", "blue", .remote(.mute)),
                item("Mic", "mic.fill", "red", keyTitle: "", .muteMic),
            ]),
            ("System", [
                item("Lock screen", "lock.fill", "slate", keyTitle: "Lock", .remote(.lockScreen)),
                item("Display to sleep", "moon.fill", "slate", keyTitle: "Sleep", .remote(.sleepDisplay)),
                item("Keep Awake", "cup.and.saucer.fill", "amber", keyTitle: "Awake", .keepAwake),
                item("Mission Control", "rectangle.3.group.fill", "cyan", keyTitle: "Spaces", .remote(.missionControl)),
                item("Show desktop", "menubar.dock.rectangle", "cyan", keyTitle: "Desktop", .remote(.showDesktop)),
                item("Spotlight", "magnifyingglass", "cyan", .remote(.spotlight)),
                item("Screenshot", "camera.viewfinder", "slate", keyTitle: "Shot", press(.character("4"), [.command, .shift])),
                item("Brighter", "sun.max.fill", "amber", .remote(.brightnessUp)),
                item("Dimmer", "sun.min.fill", "amber", .remote(.brightnessDown)),
                item("Window left", "rectangle.lefthalf.filled", "purple", keyTitle: "Left", .remote(.placeWindow(.leftHalf))),
                item("Window right", "rectangle.righthalf.filled", "purple", keyTitle: "Right", .remote(.placeWindow(.rightHalf))),
                item("Full screen", "arrow.up.left.and.arrow.down.right", "purple", .remote(.fullScreen)),
            ]),
            ("Flow", flow),
            ("Soundboard", soundboard),
            ("Zenith & Claude", [item("Claude Code", "sparkle", "pink", keyTitle: "", .claude)]
                + PocketSettingsPart.settings.map { setting in
                    item(setting.title, setting.symbol, setting.tint, keyTitle: "", .setting(id: setting.id))
                }),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Actions").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 8)
                ForEach(sections, id: \.0) { section in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.0.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.bottom, 2)
                        ForEach(section.1) { entry in
                            Button { if let key = entry.make() { add(key) } } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: entry.symbol)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(PocketDeckColors.color(entry.tint))
                                        .frame(width: 22, height: 22)
                                        .background(RoundedRectangle(cornerRadius: 6).fill(PocketDeckColors.color(entry.tint).opacity(0.15)))
                                    Text(entry.title).font(.system(size: 12.5)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    static func pickApp() -> PocketDeckKey? {
        guard let url = PocketDeckPickers.app(), let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return PocketDeckKey(title: name, icon: .app(id), tint: "slate", action: .remote(.openApp(bundleID: id)))
    }

    private var soundboard: [Item] {
        var items = [
            Item(title: "Sound file…", symbol: "waveform", tint: "pink") { Self.pickSound() },
            item("Stop all sounds", "stop.fill", "red", keyTitle: "Stop all", .stopSounds),
        ]
        if !inFolder {
            items.insert(Item(title: "Import a folder…", symbol: "square.grid.3x3.square", tint: "pink") { Self.importSounds() }, at: 0)
        }
        return items
    }

    static func pickSound() -> PocketDeckKey? {
        guard let url = PocketDeckPickers.sound(), let sound = PocketSoundboard.importFile(url) else { return nil }
        let title = url.deletingPathExtension().lastPathComponent
        return PocketDeckKey(title: title, icon: .symbol("waveform"), tint: "pink", action: .soundboard(sound))
    }

    /// A Soundboard folder: Stop all, then a key per sound in the folder, by name.
    static func importSounds() -> PocketDeckKey? {
        guard let folder = PocketDeckPickers.folder() else { return nil }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { PocketSoundboard.audioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .prefix(PocketDeck.maxFolderKeys - 1)
        let sounds = files.compactMap { url in
            PocketSoundboard.importFile(url).map { (title: url.deletingPathExtension().lastPathComponent, sound: $0) }
        }
        guard !sounds.isEmpty else { return nil }
        return PocketDeckKey(title: folder.lastPathComponent, icon: .symbol("waveform"), tint: "pink",
                             action: .folder(PocketSoundboardRules.folderKeys(sounds)))
    }

    static func pickFile() -> PocketDeckKey? {
        guard let url = PocketDeckPickers.file() else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return PocketDeckKey(title: name, icon: .symbol(url.hasDirectoryPath ? "folder.fill" : "doc.fill"), tint: "blue",
                             action: .openFile(path: url.path))
    }
}

enum PocketDeckPickers {
    /// An image for a key's picture (a meme, a GIF's first frame).
    static func picture() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func sound() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func folder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func app() -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func file() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: - Inspector

private struct PocketDeckInspector: View {
    @Binding var selection: String?
    let openFolder: (String) -> Void
    @ObservedObject private var store = PocketDeckStore.shared
    @ObservedObject private var workspaces = WorkspaceService.shared
    @State private var shortcuts: [String] = []

    var body: some View {
        if let id = selection, let key = store.deck.key(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header(key)
                    field("Title") {
                        TextField(livePlaceholder(key), text: binding(id, \.title))
                            .textFieldStyle(.roundedBorder)
                    }
                    iconPicker(key)
                    tintPicker(key)
                    Divider()
                    actionEditor(key)
                    if !isFolder(key), !isDial(key) {
                        Divider()
                        logicEditor(key)
                    }
                    if !isFolder(key), !store.deck.isProfile(store.deck.folder(holding: key.id)) { folderPicker(key) }
                    Divider()
                    HStack {
                        Button("Duplicate") {
                            var copy: String?
                            store.update { copy = $0.duplicate(id) }
                            if let copy { selection = copy }
                        }
                        Spacer()
                        Button("Delete", role: .destructive) { store.update { $0.remove(id) } }
                    }
                }
                .padding(18)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.grid.3x3.topleft.filled").font(.system(size: 28)).foregroundStyle(.tertiary)
                Text("Pick a key to change it,\nor add one from Actions.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Parts

    private func header(_ key: PocketDeckKey) -> some View {
        HStack(spacing: 14) {
            PocketDeckTile(key: key, side: 64).environment(\.colorScheme, .dark)
            VStack(alignment: .leading, spacing: 3) {
                Text(key.title.isEmpty ? PocketDeckPresentation.face(key, state: nil, now: Date()).title : key.title)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(PocketDeckText.action(key.action)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func livePlaceholder(_ key: PocketDeckKey) -> String {
        switch key.action {
        case .remote(.playPause): "Empty shows the song"
        case .muteMic: "Empty says Mic on or off"
        case .setting, .workspace, .claude: "Empty uses its own name"
        default: "No title"
        }
    }

    private enum IconKind: String, CaseIterable { case symbol = "Symbol", app = "App", emoji = "Emoji", picture = "Picture" }

    private func iconKind(_ icon: PocketDeckIcon) -> IconKind {
        switch icon {
        case .symbol: .symbol
        case .app: .app
        case .emoji: .emoji
        case .picture: .picture
        }
    }

    private static let symbols = ["star.fill", "bolt.fill", "heart.fill", "flame.fill", "terminal.fill", "hammer.fill",
                                  "paintbrush.fill", "camera.fill", "music.note", "gamecontroller.fill", "globe",
                                  "envelope.fill", "message.fill", "phone.fill", "video.fill", "doc.fill",
                                  "folder.fill", "cloud.fill", "moon.fill", "sun.max.fill", "leaf.fill",
                                  "cart.fill", "bell.fill", "wand.and.stars"]

    @ViewBuilder
    private func iconPicker(_ key: PocketDeckKey) -> some View {
        let id = key.id
        field("Icon") {
            Picker("", selection: Binding(get: { iconKind(key.icon) }, set: { kind in
                store.update { deck in deck.update(id) { key in
                    switch kind {
                    case .symbol: key.icon = .symbol("star.fill")
                    case .emoji: key.icon = .emoji("⭐️")
                    case .picture:
                        if let url = PocketDeckPickers.picture(), let name = PocketDeckPictureStore.importImage(url) {
                            key.icon = .picture(name)
                        }
                    case .app:
                        if case .remote(.openApp(let bundleID)) = key.action { key.icon = .app(bundleID) }
                        else if let url = PocketDeckPickers.app(), let bundleID = Bundle(url: url)?.bundleIdentifier {
                            key.icon = .app(bundleID)
                        }
                    }
                } }
            })) {
                ForEach(IconKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch key.icon {
            case .symbol(let name):
                TextField("SF Symbol name", text: Binding(get: { name }, set: { next in
                    store.update { $0.update(id) { $0.icon = .symbol(next) } }
                }))
                .textFieldStyle(.roundedBorder)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                    ForEach(Self.symbols, id: \.self) { symbol in
                        Button { store.update { $0.update(id) { $0.icon = .symbol(symbol) } } } label: {
                            Image(systemName: symbol).font(.system(size: 12))
                                .frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(symbol == name ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .app(let bundleID):
                HStack {
                    Text(PocketDeckIcons.appName(bundleID) ?? bundleID).font(.system(size: 12)).lineLimit(1)
                    Spacer()
                    Button("Choose…") {
                        guard let url = PocketDeckPickers.app(), let next = Bundle(url: url)?.bundleIdentifier else { return }
                        store.update { $0.update(id) { $0.icon = .app(next) } }
                    }
                }
            case .emoji(let emoji):
                TextField("Emoji", text: Binding(get: { emoji }, set: { next in
                    let trimmed = String(next.prefix(2))
                    store.update { $0.update(id) { $0.icon = .emoji(trimmed) } }
                }))
                .textFieldStyle(.roundedBorder)
            case .picture(let name):
                HStack {
                    if let image = PocketDeckPictureStore.image(name) {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Text("Picture missing").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Choose…") {
                        guard let url = PocketDeckPickers.picture(), let next = PocketDeckPictureStore.importImage(url) else { return }
                        store.update { $0.update(id) { $0.icon = .picture(next) } }
                    }
                }
            }
        }
    }

    private func tintPicker(_ key: PocketDeckKey) -> some View {
        field("Colour") {
            HStack(spacing: 8) {
                ForEach(PocketDeckKey.tints, id: \.self) { tint in
                    Button { store.update { $0.update(key.id) { $0.tint = tint } } } label: {
                        Circle().fill(PocketDeckColors.color(tint)).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(Color.primary, lineWidth: key.tint == tint ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .help(tint.capitalized)
                }
            }
        }
    }

    // MARK: What it does

    private func actionEditor(_ key: PocketDeckKey) -> some View {
        let id = key.id
        return editor(for: key.action, keyID: id, main: true) { next in store.update { $0.update(id) { $0.action = next } } }
    }

    /// Zenith fork: what an action asks for, for a key's own action, what
    /// holding or tapping it twice does, or one step of a multi-action.
    private func editor(for action: PocketDeckAction, keyID id: String, main: Bool,
                        set: @escaping (PocketDeckAction) -> Void) -> AnyView {
        AnyView(editorBody(action, keyID: id, main: main, set: set))
    }

    @ViewBuilder
    private func editorBody(_ action: PocketDeckAction, keyID id: String, main: Bool,
                            set: @escaping (PocketDeckAction) -> Void) -> some View {
        switch action {
        case .remote(.shortcut(let press)):
            field("Shortcut") {
                PocketDeckShortcutField(press: press) { set(.remote(.shortcut($0))) }
                Text("Pressed on the Mac in whatever app is in front.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .remote(.openApp(let bundleID)):
            field("App") {
                HStack {
                    Text(PocketDeckIcons.appName(bundleID) ?? bundleID).font(.system(size: 12)).lineLimit(1)
                    Spacer()
                    Button("Choose…") {
                        guard let url = PocketDeckPickers.app(), let next = Bundle(url: url)?.bundleIdentifier else { return }
                        guard main else { set(.remote(.openApp(bundleID: next))); return }
                        store.update { $0.update(id) { key in
                            key.action = .remote(.openApp(bundleID: next))
                            if case .app = key.icon { key.icon = .app(next) }
                        } }
                    }
                }
            }
        case .remote(.placeWindow(let placement)):
            field("Window") {
                Picker("", selection: Binding(get: { placement }, set: { set(.remote(.placeWindow($0))) })) {
                    ForEach(PocketWindowPlacement.allCases, id: \.self) { Text(PocketDeckText.placement($0)).tag($0) }
                }
                .labelsHidden()
            }
        case .remote(let remote):
            field("Button") {
                Picker("", selection: Binding(get: { remote }, set: { set(.remote($0)) })) {
                    ForEach(PocketDeckText.remoteActions, id: \.1) { Text($0.1).tag($0.0) }
                }
                .labelsHidden()
            }
        case .openURL(let link):
            field("Link") {
                TextField("https:// or an app's link", text: Binding(get: { link }, set: { set(.openURL($0)) }))
                    .textFieldStyle(.roundedBorder)
                if PocketDeckRules.url(link) == nil {
                    Label("This link won't open yet.", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(ZenithStatus.warning)
                } else if let port = PocketDeckPresentation.localPort(link) {
                    Text("The key says whether :\(port) is up.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        case .openFile(let path):
            field("File or folder") {
                HStack {
                    Text((path as NSString).abbreviatingWithTildeInPath).font(.system(size: 12)).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Button("Choose…") { if let url = PocketDeckPickers.file() { set(.openFile(path: url.path)) } }
                }
            }
        case .typeText(let text):
            field("Typed into the front app") { textEditor(text) { set(.typeText($0)) } }
        case .copyText(let text):
            field("Put on the Mac's clipboard") { textEditor(text) { set(.copyText($0)) } }
        case .runShortcut(let name):
            field("macOS Shortcut") {
                Picker("", selection: Binding(get: { name }, set: { set(.runShortcut(name: $0)) })) {
                    Text("Pick one").tag("")
                    ForEach(shortcuts + (shortcuts.contains(name) || name.isEmpty ? [] : [name]), id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .task { shortcuts = await PocketDeckShortcuts.names() }
                Text("Runs in the background, as the Shortcuts app's own menu bar does.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .timer(let minutes):
            field("Timer") {
                Stepper("\(minutes) min", value: Binding(get: { minutes }, set: { set(.timer(minutes: $0)) }), in: 1...180)
                Text("Pressed again while it runs, it stops.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .setting(let settingID):
            field("Zenith setting") {
                Picker("", selection: Binding(get: { settingID }, set: { set(.setting(id: $0)) })) {
                    ForEach(PocketSettingsPart.settings, id: \.id) { Text($0.title).tag($0.id) }
                }
                .labelsHidden()
                Text("Each press switches it on or off.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .workspace(let workspaceID):
            field("Workspace") {
                Picker("", selection: Binding(get: { workspaceID }, set: { set(.workspace(id: $0)) })) {
                    ForEach(workspaces.workspaces) { Text($0.name).tag($0.id.uuidString) }
                }
                .labelsHidden()
            }
        case .folder(let inside):
            field("Folder") {
                HStack {
                    Text(inside.count == 1 ? "1 key inside" : "\(inside.count) keys inside").font(.system(size: 12))
                    Spacer()
                    Button("Open Folder") { openFolder(id) }
                }
            }
        case .keepAwake:
            note("Turns Keep Awake on until you turn it off, or off when it's on.")
        case .muteMic:
            note("Mutes the microphone, or turns it back on. Needs Mic Mute on in Zenith.")
        case .claude:
            note("Opens Claude Code's page on the phone. The key shows when a session works or asks.")
        case .soundboard(let sound):
            field("Sound") {
                HStack {
                    Text((sound.file as NSString).deletingPathExtension).font(.system(size: 12)).lineLimit(1)
                    Spacer()
                    Button { PocketSoundboard.shared.preview(sound) } label: { Image(systemName: "play.fill") }
                        .help("Play it here")
                    Button("Replace…") {
                        if let url = PocketDeckPickers.sound(), let next = PocketSoundboard.importFile(url) {
                            set(.soundboard(PocketDeckSound(file: next.file, volume: sound.volume, duration: next.duration)))
                        }
                    }
                }
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { sound.volume }, set: { next in
                        var changed = sound; changed.volume = (next * 100).rounded() / 100
                        set(.soundboard(changed))
                    }), in: 0.05...1)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                Text("Plays on this Mac. With its folder open on the phone, it goes into calls too.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .stopSounds:
            note("Stops every Soundboard sound playing.")
        case .unsupported:
            note("A newer Zenith made this key.")
        case .multi(let steps):
            stepsEditor(steps, keyID: id, set: set)
        case .pause(let milliseconds):
            field("Wait") {
                Stepper(PocketDeckText.seconds(milliseconds), value: Binding(get: { milliseconds }, set: { set(.pause(milliseconds: $0)) }),
                        in: 100...PocketDeckDial.maxPause, step: 100)
            }
        case .dial(let dial):
            field("Dial") {
                Picker("", selection: Binding(get: { dial }, set: { set(.dial($0)) })) {
                    ForEach(PocketDeckDial.allCases, id: \.self) { Text(PocketDeckText.dialTitle($0)).tag($0) }
                }
                .labelsHidden()
                Text("Slide a finger left or right on the key to turn it, a step at a time.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Multi-actions and Key Logic

    /// The steps in order, each editable, with a pause where one is wanted.
    private func stepsEditor(_ steps: [PocketDeckAction], keyID id: String, set: @escaping (PocketDeckAction) -> Void) -> some View {
        field("Steps, in order") {
            VStack(alignment: .leading, spacing: 10) {
                if steps.isEmpty {
                    Text("No steps yet. Add the first one below.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("\(index + 1)").font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary).frame(width: 16)
                            Text(PocketDeckText.action(step)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Spacer()
                            Button { set(.multi(Self.moved(steps, index, by: -1))) } label: { Image(systemName: "chevron.up") }
                                .disabled(index == 0).help("Earlier")
                            Button { set(.multi(Self.moved(steps, index, by: 1))) } label: { Image(systemName: "chevron.down") }
                                .disabled(index == steps.count - 1).help("Later")
                            Button { var next = steps; next.remove(at: index); set(.multi(next)) } label: { Image(systemName: "minus.circle") }
                                .help("Remove this step")
                        }
                        .buttonStyle(.borderless)
                        if Self.hasOptions(step) {
                            editor(for: step, keyID: id, main: false) { changed in
                                var next = steps
                                if index < next.count { next[index] = changed }
                                set(.multi(next))
                            }
                            .padding(.leading, 22)
                        }
                    }
                }
                if steps.count < PocketDeckAction.maxSteps {
                    HStack {
                        actionMenu("Add step", steps: true) { set(.multi(steps + [$0])) }
                        Button("Add pause") { set(.multi(steps + [.pause(milliseconds: 300)])) }
                    }
                }
                Text("Run one after another on the Mac. If one can't run, none do.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    /// Key Logic: what holding the key, or tapping it twice, does instead.
    private func logicEditor(_ key: PocketDeckKey) -> some View {
        let id = key.id
        return VStack(alignment: .leading, spacing: 14) {
            logicRow("When held", action: key.hold, keyID: id) { next in store.update { $0.update(id) { $0.hold = next } } }
            logicRow("Tapped twice", action: key.doubleTap, keyID: id) { next in store.update { $0.update(id) { $0.doubleTap = next } } }
            if key.doubleTap != nil {
                Text("A key that knows two taps waits a moment after one, to tell them apart.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func logicRow(_ title: String, action: PocketDeckAction?, keyID id: String,
                          set: @escaping (PocketDeckAction?) -> Void) -> some View {
        field(title) {
            HStack {
                Text(action.map(PocketDeckText.action) ?? "Same as a tap").font(.system(size: 12))
                    .foregroundStyle(action == nil ? .secondary : .primary).lineLimit(1)
                Spacer()
                actionMenu(action == nil ? "Choose" : "Change", steps: false) { set($0) }
                if action != nil { Button("Clear") { set(nil) } }
            }
            if let action, Self.hasOptions(action) {
                editor(for: action, keyID: id, main: false) { set($0) }
            }
        }
    }

    /// The actions a step or a gesture may be: as the library has them,
    /// without folders, sounds or lists.
    private func actionMenu(_ title: String, steps: Bool, pick: @escaping (PocketDeckAction) -> Void) -> some View {
        Menu(title) {
            ForEach(PocketDeckText.choices.indices, id: \.self) { section in
                Section(PocketDeckText.choices[section].0) {
                    ForEach(PocketDeckText.choices[section].1.indices, id: \.self) { index in
                        let choice = PocketDeckText.choices[section].1[index]
                        Button(choice.0) { pick(choice.1) }
                    }
                }
            }
            if !steps {
                Section("Steps") { Button("Several steps") { pick(.multi([])) } }
            }
            Button("App…") {
                if let url = PocketDeckPickers.app(), let bundleID = Bundle(url: url)?.bundleIdentifier {
                    pick(.remote(.openApp(bundleID: bundleID)))
                }
            }
        }
        .fixedSize()
    }

    private static func moved(_ steps: [PocketDeckAction], _ index: Int, by offset: Int) -> [PocketDeckAction] {
        var next = steps
        let target = index + offset
        guard next.indices.contains(index), next.indices.contains(target) else { return steps }
        next.swapAt(index, target)
        return next
    }

    /// Whether an action has something to set (a pause does; Lock doesn't).
    private static func hasOptions(_ action: PocketDeckAction) -> Bool {
        switch action {
        case .keepAwake, .muteMic, .claude, .stopSounds, .unsupported: false
        case .remote(let remote):
            switch remote {
            case .shortcut, .openApp, .placeWindow: true
            default: false
            }
        default: true
        }
    }

    private func note(_ text: String) -> some View {
        field("What it does") { Text(text).font(.system(size: 12)).foregroundStyle(.secondary) }
    }

    private func textEditor(_ text: String, _ set: @escaping (String) -> Void) -> some View {
        TextEditor(text: Binding(get: { text }, set: set))
            .font(.system(size: 12))
            .frame(height: 90)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func folderPicker(_ key: PocketDeckKey) -> some View {
        let folders = store.deck.keys.filter { if case .folder = $0.action { true } else { false } }
        let current = store.deck.folder(holding: key.id) ?? ""
        return field("On") {
            Picker("", selection: Binding(get: { current }, set: { target in
                store.update { deck in
                    guard let moving = deck.key(key.id) else { return }
                    deck.remove(key.id)
                    if !deck.insert(moving, in: target.isEmpty ? nil : target) { deck.insert(moving, in: nil) }
                }
            })) {
                Text("The deck").tag("")
                ForEach(folders) { Text($0.title.isEmpty ? "Folder" : $0.title).tag($0.id) }
            }
            .labelsHidden()
        }
    }

    private func isFolder(_ key: PocketDeckKey) -> Bool {
        if case .folder = key.action { return true }
        return false
    }

    private func isDial(_ key: PocketDeckKey) -> Bool {
        if case .dial = key.action { return true }
        return false
    }

    private func binding(_ id: String, _ path: WritableKeyPath<PocketDeckKey, String>) -> Binding<String> {
        Binding(get: { store.deck.key(id)?[keyPath: path] ?? "" },
                set: { next in store.update { $0.update(id) { $0[keyPath: path] = next } } })
    }
}

// MARK: - Shortcut field

/// Click, then press the keys: the next key down with its modifiers is the
/// shortcut. Escape alone stops listening.
private struct PocketDeckShortcutField: View {
    let press: PocketRemoteKeyPress
    let changed: (PocketRemoteKeyPress) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button { monitor == nil ? listen() : stop() } label: {
            Text(monitor == nil ? PocketDeckText.shortcut(press) : "Press the keys…")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .onDisappear { stop() }
    }

    private func listen() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = PocketDeckKeys.modifiers(event.modifierFlags)
            if event.keyCode == 53, modifiers.isEmpty { stop(); return nil }
            if let key = PocketDeckKeys.key(event) { changed(PocketRemoteKeyPress(key, modifiers)) }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

enum PocketDeckKeys {
    static func modifiers(_ flags: NSEvent.ModifierFlags) -> PocketModifiers {
        var out: PocketModifiers = []
        if flags.contains(.command) { out.insert(.command) }
        if flags.contains(.option) { out.insert(.option) }
        if flags.contains(.control) { out.insert(.control) }
        if flags.contains(.shift) { out.insert(.shift) }
        return out
    }

    private static let special: [UInt16: PocketRemoteKey] = [
        36: .return, 48: .tab, 49: .space, 51: .delete, 117: .forwardDelete, 53: .escape,
        126: .up, 125: .down, 123: .left, 124: .right, 115: .home, 119: .end, 116: .pageUp, 121: .pageDown,
        122: .function(1), 120: .function(2), 99: .function(3), 118: .function(4), 96: .function(5), 97: .function(6),
        98: .function(7), 100: .function(8), 101: .function(9), 109: .function(10), 103: .function(11), 111: .function(12),
    ]

    /// The key itself, as the Mac's layout types it without modifiers.
    static func key(_ event: NSEvent) -> PocketRemoteKey? {
        if let key = special[event.keyCode] { return key }
        guard let typed = event.characters(byApplyingModifiers: []), typed.count == 1,
              let scalar = typed.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar) else { return nil }
        return .character(typed.lowercased())
    }
}

// MARK: - macOS Shortcuts

enum PocketDeckShortcuts {
    /// The names `shortcuts list` gives, read off the main thread.
    static func names() async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }.value
    }
}
