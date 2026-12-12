// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PhotosUI
import PocketKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The Mac tab's way into Pocket Files.
struct MacFilesCard: View {
    let open: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(K.amber.opacity(0.14))
                    .overlay(Image(systemName: "folder.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(K.amber))
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Files on Mac").font(K.sans(15, bold: true)).foregroundStyle(K.fg)
                    Text("browse, preview, take or send any file").font(K.mono(11)).foregroundStyle(K.faint)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(K.faint)
            }
            .macCard(padding: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct FolderRoute: Hashable {
    let path: String
    let name: String
}

/// Pocket Files: favorites, recent files and search on top, folders pushed
/// in, transfers under way and done, previews in Quick Look.
struct FilesSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [FolderRoute] = []
    @State private var preview: URL?

    var body: some View {
        NavigationStack(path: $path) {
            FilesHome(preview: $preview)
                .navigationDestination(for: FolderRoute.self) { route in
                    FolderView(route: route, preview: $preview)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { dismiss() }.font(K.sans(15, bold: true))
                    }
                }
        }
        .tint(K.fg)
        .quickLookPreview($preview)
        .presentationBackground(K.bg)
        .environment(model)
    }
}

// MARK: - Home

private struct FilesHome: View {
    @Environment(PocketModel.self) private var model
    @Binding var preview: URL?
    @State private var query = ""
    @State private var results: [PocketFileEntry]?
    @State private var searching = false
    @State private var loading = true

    private var store: FilesStore { FilesStore.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !store.transfers.isEmpty { TransfersSection(preview: $preview) }
                if !query.isEmpty {
                    searchResults
                } else if let home = store.home {
                    if !home.favorites.isEmpty {
                        SectionLabel(text: "Favorites")
                        Rows {
                            ForEach(Array(home.favorites.enumerated()), id: \.element.id) { index, folder in
                                NavigationLink(value: FolderRoute(path: folder.path, name: folder.name)) {
                                    EntryRow(entry: folder, divider: index < home.favorites.count - 1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    SectionLabel(text: "Recent", trailing: "last 2 weeks").padding(.top, 6)
                    if home.recents.isEmpty {
                        Text("Nothing opened lately.").font(K.sans(13)).foregroundStyle(K.faint).padding(.horizontal, 4)
                    } else {
                        EntryList(entries: home.recents, preview: $preview)
                    }
                    NavigationLink(value: FolderRoute(path: home.home, name: "Home")) {
                        Label("Browse your home folder", systemImage: "house").font(K.sans(14, bold: true))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .macCard(padding: 14)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
                if let problem = store.problem, store.home == nil || !loading {
                    Text(problem).font(K.sans(13)).foregroundStyle(K.faint).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(K.bg)
        .navigationTitle(model.state?.macName ?? model.pairing?.macName ?? "Mac")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, prompt: "Search your Mac")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SendMenu(folder: nil) } }
        .task {
            await store.loadHome(model: model)
            loading = false
        }
        .refreshable { await store.loadHome(model: model) }
        .task(id: query) {
            guard !query.isEmpty else { results = nil; return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            searching = true
            let found = await store.search(query, model: model)
            guard !Task.isCancelled else { return }
            results = found
            searching = false
        }
    }

    @ViewBuilder private var searchResults: some View {
        if searching && results == nil {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
        } else if let results, results.isEmpty {
            Text("Nothing on your Mac is called that.").font(K.sans(13)).foregroundStyle(K.faint).padding(.horizontal, 4)
        } else if let results {
            SectionLabel(text: "On your Mac", trailing: "\(results.count)")
            EntryList(entries: results, preview: $preview)
        }
    }
}

// MARK: - A folder

private struct FolderView: View {
    @Environment(PocketModel.self) private var model
    let route: FolderRoute
    @Binding var preview: URL?
    @State private var listing: PocketFolderListing?
    @State private var entries: [PocketFileEntry] = []
    @State private var failure: String?
    @State private var loadingMore = false

    private var store: FilesStore { FilesStore.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let failure {
                    Text(failure).font(K.sans(14)).foregroundStyle(K.muted).macCard()
                } else if listing == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if entries.isEmpty {
                    Text("This folder is empty.").font(K.sans(13)).foregroundStyle(K.faint).padding(.horizontal, 4)
                } else {
                    SectionLabel(text: "\(listing?.total ?? entries.count) items",
                                 trailing: PocketFilesLook.abbreviated(route.path, home: store.home?.home))
                    EntryList(entries: entries, preview: $preview)
                    if listing?.hasMore == true {
                        Button {
                            Task { await more() }
                        } label: {
                            HStack {
                                if loadingMore { ProgressView().controlSize(.small) }
                                Text("Show more").font(K.sans(14, bold: true))
                            }
                            .frame(maxWidth: .infinity)
                            .macCard(padding: 12)
                        }
                        .buttonStyle(PressStyle())
                        .disabled(loadingMore)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(K.bg)
        .navigationTitle(listing?.name ?? route.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let listing {
                    Button {
                        Haptics.tap()
                        let on = !listing.favorite
                        self.listing?.favorite = on
                        Task { await store.setFavorite(listing.path, on: on, model: model) }
                    } label: {
                        Image(systemName: listing.favorite ? "star.fill" : "star")
                    }
                    .accessibilityLabel(listing.favorite ? "Remove from Favorites" : "Add to Favorites")
                }
                SendMenu(folder: route.path)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        switch await store.list(route.path, page: 0, model: model) {
        case .success(let page):
            listing = page
            entries = page.entries
            failure = nil
        case .failure(let why):
            failure = why.line
        }
    }

    private func more() async {
        guard let listing, listing.hasMore else { return }
        loadingMore = true
        if case .success(let page) = await store.list(route.path, page: listing.page + 1, model: model) {
            self.listing = page
            entries += page.entries
        }
        loadingMore = false
    }
}

// MARK: - Rows

private struct EntryList: View {
    @Environment(PocketModel.self) private var model
    let entries: [PocketFileEntry]
    @Binding var preview: URL?

    var body: some View {
        Rows {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                let divider = index < entries.count - 1
                if entry.folder {
                    NavigationLink(value: FolderRoute(path: entry.path, name: entry.name)) {
                        EntryRow(entry: entry, divider: divider)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Download as Zip", systemImage: "arrow.down.circle") { FilesStore.shared.download(entry, model: model) }
                        Button("Add to Favorites", systemImage: "star") {
                            Task { await FilesStore.shared.setFavorite(entry.path, on: true, model: model) }
                        }
                    }
                } else {
                    Button {
                        open(entry)
                    } label: {
                        EntryRow(entry: entry, divider: divider)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Download", systemImage: "arrow.down.circle") { FilesStore.shared.download(entry, model: model) }
                    }
                }
            }
        }
        .onAppear { FilesStore.shared.wantThumbnails(entries, model: model) }
        .onChange(of: entries) { _, next in FilesStore.shared.wantThumbnails(next, model: model) }
    }

    /// A file already here opens; otherwise it comes down first.
    private func open(_ entry: PocketFileEntry) {
        Haptics.tap()
        if let done = FilesStore.shared.transfers.first(where: { $0.source == entry.path }),
           case .done(let url?) = done.phase, FileManager.default.fileExists(atPath: url.path) {
            preview = url
            return
        }
        FilesStore.shared.download(entry, model: model)
    }
}

private struct EntryRow: View {
    let entry: PocketFileEntry
    let divider: Bool

    var body: some View {
        let store = FilesStore.shared
        let transfer = store.transfers.first { $0.source == entry.path }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if let image = store.thumbnail(entry) {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(K.wash)
                            .overlay(Image(systemName: PocketFilesLook.symbol(entry))
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(entry.folder ? K.amber : K.muted))
                    }
                }
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).font(K.sans(15, bold: true)).foregroundStyle(K.fg).lineLimit(1).truncationMode(.middle)
                    Text(PocketFilesLook.meta(entry)).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let transfer, transfer.isActive {
                    ProgressView(value: transfer.fraction).progressViewStyle(.circular).controlSize(.small)
                } else if let transfer, case .done = transfer.phase {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(K.emerald)
                } else if entry.folder {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(K.faint)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
            if divider { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 64) }
        }
    }
}

// MARK: - Transfers

private struct TransfersSection: View {
    @Environment(PocketModel.self) private var model
    @Binding var preview: URL?

    var body: some View {
        let store = FilesStore.shared
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(text: "Transfers")
                if store.transfers.contains(where: { !$0.isActive }) {
                    Button("Clear") { withAnimation(Motion.spring) { store.clearFinished() } }
                        .font(K.sans(12, bold: true)).foregroundStyle(K.muted)
                }
            }
            Rows {
                ForEach(Array(store.transfers.enumerated()), id: \.element.id) { index, transfer in
                    TransferRow(transfer: transfer, divider: index < store.transfers.count - 1, preview: $preview)
                }
            }
        }
        .animation(Motion.spring, value: store.transfers)
    }
}

private struct TransferRow: View {
    @Environment(PocketModel.self) private var model
    let transfer: FilesStore.Transfer
    let divider: Bool
    @Binding var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: transfer.direction == .fromMac ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 22)).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(transfer.name).font(K.sans(14, bold: true)).lineLimit(1).truncationMode(.middle)
                    if transfer.isActive {
                        ProgressView(value: transfer.fraction).tint(tint)
                    }
                    Text(line).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(2)
                }
                Spacer(minLength: 8)
                if transfer.isActive {
                    Button { FilesStore.shared.cancel(transfer.id, model: model) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(K.faint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel")
                } else if case .done(let url?) = transfer.phase {
                    Button("Open") { preview = url }.font(K.sans(13, bold: true)).buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if divider { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 48) }
        }
    }

    private var tint: Color {
        switch transfer.phase {
        case .failed: return K.red
        case .cancelled: return K.faint
        case .done: return K.emerald
        default: return K.blue
        }
    }

    private var line: String {
        let size = ByteCountFormatter.string(fromByteCount: transfer.size, countStyle: .file)
        switch transfer.phase {
        case .starting: return transfer.direction == .fromMac ? "Asking your Mac…" : "Getting it ready…"
        case .moving:
            let moved = ByteCountFormatter.string(fromByteCount: transfer.moved, countStyle: .file)
            return "\(moved) of \(size)"
        case .saving: return "Saving on your Mac…"
        case .done:
            return transfer.direction == .fromMac ? "\(size) · on this iPhone" : "\(size) · saved on your Mac"
        case .failed(let reason): return reason
        case .cancelled: return "Cancelled"
        }
    }
}

// MARK: - Sending to the Mac

/// "+": a photo or video, or a file from the Files app, into `folder` on the
/// Mac (nil: the Mac's inbox, Downloads/Pocket unless changed).
private struct SendMenu: View {
    @Environment(PocketModel.self) private var model
    let folder: String?
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingPhotos = false
    @State private var importing = false

    var body: some View {
        Menu {
            Button("Photos & Videos", systemImage: "photo.on.rectangle") { choosingPhotos = true }
            Button("From Files", systemImage: "folder") { importing = true }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel(folder == nil ? "Send to Mac" : "Send to this folder")
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: 20,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls { sendFile(url) }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            for item in items { Task { await sendPhoto(item) } }
        }
    }

    /// Copied out of the Files app's reach first, so the transfer can outlive the picker.
    private func sendFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        let target = copy.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            FilesStore.shared.upload(target, name: url.lastPathComponent, to: folder, temporary: true, model: model)
        } catch {
            model.show("Pocket couldn't read that file.", ok: false)
        }
    }

    private func sendPhoto(_ item: PhotosPickerItem) async {
        let type = item.supportedContentTypes.first
        let ext = type?.preferredFilenameExtension ?? "jpg"
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
            .dateSeparator(.dash).timeSeparator(.omitted))
        if type?.conforms(to: .movie) == true, let movie = try? await item.loadTransferable(type: PickedMovie.self) {
            FilesStore.shared.upload(movie.url, name: "Video \(stamp).\(ext)", to: folder, temporary: true, model: model)
            return
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.show("Pocket couldn't read that photo.", ok: false)
            return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        do {
            try data.write(to: file)
            FilesStore.shared.upload(file, name: "Photo \(stamp).\(ext)", to: folder, temporary: true, model: model)
        } catch {
            model.show("Pocket couldn't read that photo.", ok: false)
        }
    }
}

/// A video from Photos, as a file of its own (a film can be too big for memory).
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

// MARK: - Look

enum PocketFilesLook {
    static func symbol(_ entry: PocketFileEntry) -> String {
        if entry.folder { return "folder.fill" }
        guard let type = entry.type.flatMap(UTType.init) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .application) || type.conforms(to: .applicationBundle) { return "app" }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) { return "chevron.left.forwardslash.chevron.right" }
        if type.conforms(to: .presentation) { return "rectangle.on.rectangle" }
        if type.conforms(to: .spreadsheet) { return "tablecells" }
        if type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }

    static func meta(_ entry: PocketFileEntry) -> String {
        var parts: [String] = []
        if entry.folder { parts.append("Folder") }
        if let size = entry.size { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        if let modified = entry.modified { parts.append(modified.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " · ")
    }

    static func abbreviated(_ path: String, home: String?) -> String {
        guard let home else { return path }
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
