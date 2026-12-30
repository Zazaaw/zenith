// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Drive: how much room is left, what changed lately, and the links that
/// are out. Drive itself opens as a sheet, folder by folder.
struct DriveView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let now: Date

    private enum Sheet: Identifiable {
        case browse, scan, file(PocketDriveItem), share(PocketDriveItem), link(PocketDriveLink)
        var id: String {
            switch self {
            case .browse: "browse"
            case .scan: "scan"
            case .file(let item): "file" + item.id
            case .share(let item): "share" + item.id
            case .link(let link): "link" + link.id
            }
        }
    }

    @State private var store = DriveStore.shared
    @State private var sheet: Sheet?
    @State private var leaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.key == nil { unlinked } else { linked }
        }
        .animation(Motion.spring, value: store.key)
        .animation(Motion.spring, value: store.links)
        .task(id: scenePhase) { if scenePhase == .active { await store.load() } }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .browse: DriveBrowser().environment(model)
            case .scan: DriveScan().environment(model)
            case .file(let item): DriveFileSheet(item: item).environment(model)
            case .share(let item): DriveShareSheet(item: item).environment(model)
            case .link(let link): DriveLinkSheet(link: link).environment(model)
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.drive)) { note in
            sheet = switch note.object as? String {
            case "browse": .browse
            case "file": store.recent?.first.map(Sheet.file)
            case "share": .share(PocketDemo.driveFiles[0])
            case "link": store.links?.first.map(Sheet.link)
            case "answers": store.links?.first(where: \.asks).map(Sheet.link)
            case let name? where name.hasPrefix("look-") || name == "ask": sheet
            default: nil
            }
        }
        #endif
        .confirmationDialog("Disconnect Drive?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { store.disconnect() }
        } message: {
            Text("This iPhone forgets the key. Your files and the links you sent stay as they are.")
        }
    }

    private var unlinked: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Drive", badge: nil,
                 sentence: PocketSentence(lead: "Your ", value: "Google Drive", after: ", in here.", rest: "Scan the code on your Mac once.", tone: .plain),
                 onSettings: { model.showingSettings = true })
            VStack(alignment: .leading, spacing: 14) {
                Button { sheet = .scan } label: { Label("Scan the code", systemImage: "qrcode.viewfinder").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                    .pressable()
                Text("Browse everything, open it, and send a link that opens just one folder.")
                    .font(K.sans(14)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
            .padding(.horizontal, 20).padding(.top, 26)
            .blurFade(index: 3)
        }
    }

    private var linked: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Drive", badge: nil, sentence: PocketDrivePresentation.sentence(store.space), onSettings: { model.showingSettings = true })
            VStack(alignment: .leading, spacing: 14) {
                if let trouble = store.trouble {
                    Text(trouble.line).font(K.sans(14)).foregroundStyle(K.fg).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16).surface(radius: 20, tint: K.amber)
                        .transition(.blurReplace)
                }
                Button { sheet = .browse } label: { Text("Open Drive").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable()
            }
            .padding(.horizontal, 20).padding(.top, 26)
            .blurFade(index: 3)
            if let recent = store.recent, !recent.isEmpty {
                heading("Changed lately").padding(.top, 34)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                            Button { sheet = .file(item) } label: { DriveTile(item: item, tint: DriveInk.at(index)).frame(width: 158) }
                                .pressable()
                                .contextMenu { Button("Share", systemImage: "link") { sheet = .share(item) } }
                                .blurFade(index: min(index, 6), base: 0.2)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden).scrollClipDisabled()
                .padding(.top, 12)
            }
            heading("Links you sent").padding(.top, 34)
            VStack(alignment: .leading, spacing: 0) {
                if let links = store.links {
                    if links.isEmpty {
                        Text("None yet. Open a folder in Drive, then press Share.").font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                                Button { sheet = .link(link) } label: { row(link, first: index == 0) }.buttonStyle(PressStyle())
                            }
                        }
                        .surface(radius: 22)
                    }
                } else if store.trouble == nil { Skeleton(height: 72, radius: 22) }
            }
            .padding(.horizontal, 20).padding(.top, 12)
            .blurFade(index: 5)
            Button("Disconnect Drive") { leaving = true }
                .font(K.sans(14, bold: true)).foregroundStyle(K.muted).frame(maxWidth: .infinity, minHeight: 48).padding(.top, 22)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(K.sans(17, bold: true)).tracking(-0.4).padding(.horizontal, 24).accessibilityAddTraits(.isHeader)
    }

    private func row(_ link: PocketDriveLink, first: Bool) -> some View {
        let open = link.isOpen(now: now)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(link.title).font(K.sans(16, bold: true)).foregroundStyle(open ? K.fg : K.muted).lineLimit(1)
                Text(PocketDrivePresentation.row(link, now: now)).font(K.sans(13)).foregroundStyle(K.muted).lineLimit(1).contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            if let new = link.fresh, new > 0 {
                Text("\(new)").font(K.sans(13, bold: true)).monospacedDigit().foregroundStyle(K.inverse).frame(minWidth: 26, minHeight: 26).background(K.fg, in: Capsule()).accessibilityHidden(true)
            }
            Image(systemName: open ? "chevron.right" : "lock.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(K.faint)
        }
        .padding(.horizontal, 16).frame(minHeight: 70).contentShape(Rectangle())
        .overlay(alignment: .top) { if !first { Rectangle().fill(K.border).frame(height: 1).padding(.leading, 16) } }
    }
}

/// The four colours of Zenith Files, one after another.
enum DriveInk {
    private static let all: [Color] = [
        K.dynamic(light: Color(red: 0.894, green: 0.341, blue: 0.180), dark: Color(red: 1, green: 0.478, blue: 0.322)),
        K.dynamic(light: Color(red: 0.141, green: 0.278, blue: 0.710), dark: Color(red: 0.451, green: 0.569, blue: 1)),
        K.dynamic(light: Color(red: 0.059, green: 0.482, blue: 0.373), dark: Color(red: 0.235, green: 0.780, blue: 0.604)),
        K.dynamic(light: Color(red: 0.478, green: 0.247, blue: 0.722), dark: Color(red: 0.714, green: 0.518, blue: 0.949)),
    ]
    static func at(_ index: Int) -> Color { all[index % all.count] }
}

/// What a file looks like: its own picture, or its kind as one big cropped shape.
struct DriveArt: View {
    let item: PocketDriveItem
    let tint: Color
    var big = false
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height), small = side < 80
            ZStack {
                K.card
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: big ? .fit : .fill)
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped().transition(.opacity)
                } else {
                    Image(systemName: PocketDrivePresentation.symbol(item)).font(.system(size: side * (small ? 0.42 : 0.66), weight: .semibold)).foregroundStyle(tint)
                        .position(x: geometry.size.width * (small ? 0.5 : 0.76), y: geometry.size.height * (small ? 0.5 : 0.78))
                }
            }
            .clipped()
        }
        .animation(Motion.quick, value: image)
        .task(id: item.id) { image = await DriveStore.shared.picture(item, big: big) }
        .accessibilityHidden(true)
    }
}

struct DriveTile: View {
    let item: PocketDriveItem
    let tint: Color
    var shape: Double = 1.12

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DriveArt(item: item, tint: tint).aspectRatio(shape, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(K.border, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text(PocketDrivePresentation.title(item)).font(K.sans(15, bold: true)).foregroundStyle(K.fg).lineLimit(1)
                Text(PocketDrivePresentation.meta(item)).font(K.sans(13)).foregroundStyle(K.muted).lineLimit(1)
            }
            .padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Scanning the code the Mac shows, once.
private struct DriveScan: View {
    @Environment(\.dismiss) private var dismiss
    @State private var found = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "Connect Drive") { dismiss() }
            Text(problem ?? "On your Mac, open Terminal in the zenith-drive folder and run node tools/pocket.mjs. Then point this at the code.")
                .font(K.sans(15)).foregroundStyle(problem == nil ? K.muted : K.fg).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4).padding(.bottom, 18).contentTransition(.opacity).animation(Motion.quick, value: problem)
            QRScanner { code in read(code) }
                .overlay { ScanFrame(found: found) }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.large]).presentationCornerRadius(32)
    }

    private func read(_ code: String) {
        guard !found else { return }
        guard let key = PocketDriveKey(code: code) else {
            Haptics.warning(); problem = "That's another code. The right one is on the page called Point Pocket at this."
            return
        }
        found = true
        Task {
            if let trouble = await DriveStore.shared.connect(key) { found = false; Haptics.failure(); problem = trouble == .refused ? "That code is an old one. Show a new one on your Mac." : trouble.line; return }
            Haptics.success()
            Task { await DriveStore.shared.load() }
            try? await Task.sleep(for: .milliseconds(500))
            dismiss()
        }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
