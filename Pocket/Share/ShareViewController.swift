// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Send to Mac" in the share sheet: whatever was shared (photos, videos,
/// files) goes to the Mac's Pocket inbox, Downloads/Pocket unless changed
/// in Zenith. It talks over plain HTTPS as the Watch does: the command
/// through the relay's broadcast, the file in sealed pieces through Storage.
final class ShareViewController: UIViewController {
    private let sender = ShareSender()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareView(sender: sender) { [weak self] in self?.close() })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        sender.start(providers)
    }

    private func close() {
        sender.stop()
        extensionContext?.completeRequest(returningItems: nil)
    }
}

@MainActor @Observable
final class ShareSender {
    struct Item: Identifiable {
        let id = UUID()
        var name: String
        var size: Int64 = 0
        var moved: Int64 = 0
        var state: State = .reading

        enum State: Equatable { case reading, sending, sent, failed(String) }
        var fraction: Double { size > 0 ? min(1, Double(moved) / Double(size)) : 0 }
    }

    private(set) var items: [Item] = []
    private(set) var macName: String?
    private(set) var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    var finished: Bool { !items.isEmpty && items.allSatisfy { $0.state == .sent || $0.failure != nil } }
    var allSent: Bool { !items.isEmpty && items.allSatisfy { $0.state == .sent } }

    func start(_ providers: [NSItemProvider]) {
        guard let pairing = PairingStore.load() else {
            problem = "Pair Pocket with your Mac first: open Pocket and scan the code Zenith shows."
            return
        }
        macName = pairing.macName
        items = providers.map { Item(name: $0.suggestedName ?? "File") }
        guard !items.isEmpty else {
            problem = "There's nothing here Pocket can send."
            return
        }
        let ids = items.map(\.id)
        task = Task {
            for (provider, id) in zip(providers, ids) {
                guard !Task.isCancelled else { return }
                await send(provider, id: id, pairing: pairing)
            }
        }
    }

    func stop() {
        task?.cancel()
    }

    private func send(_ provider: NSItemProvider, id: UUID, pairing: PocketPairing) async {
        guard let (file, name) = await Self.copy(provider) else {
            return update(id) { $0.state = .failed("Pocket couldn't read this.") }
        }
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init) ?? 0
        let transfer = PocketFileTransfer(name: PocketFiles.safeName(name), size: size)
        update(id) { $0.name = transfer.name; $0.size = size; $0.state = .sending }
        guard transfer.isValid else {
            return update(id) { $0.state = .failed("Too big for Pocket (4 GB at most).") }
        }
        do {
            try await PocketCourier(pairing: pairing, me: .phone).send(.command(.files(.deliver(transfer, folder: nil))))
        } catch {
            return update(id) { $0.state = .failed("Pocket couldn't reach your Mac.") }
        }
        let carrier = PocketFileCarrier(pairing: pairing)
        do {
            try await carrier.send(file, as: transfer, progress: { bytes in
                Task { @MainActor [weak self] in self?.update(id) { $0.moved = bytes } }
            })
            update(id) { $0.moved = size; $0.state = .sent }
        } catch {
            await carrier.discard(transfer)
            if Task.isCancelled { return }
            update(id) { $0.state = .failed("It stopped halfway. Try again.") }
        }
    }

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    /// A copy of what the provider holds, in a folder of its own (the
    /// provider's file lives only as long as its callback).
    private static func copy(_ provider: NSItemProvider) async -> (URL, String)? {
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        guard let type = types.first(where: { $0.conforms(to: .data) || $0.conforms(to: .package) }) ?? types.first else { return nil }
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
                guard let url else { return continuation.resume(returning: nil) }
                var name = suggested ?? url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "") : url.pathExtension
                if !ext.isEmpty, (name as NSString).pathExtension.lowercased() != ext.lowercased() { name += "." + ext }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let copy = folder.appendingPathComponent(PocketFiles.safeName(name))
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: copy)
                    continuation.resume(returning: (copy, name))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

private extension ShareSender.Item {
    var failure: String? {
        if case .failed(let line) = state { return line }
        return nil
    }
}

private struct ShareView: View {
    let sender: ShareSender
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(headline).font(K.sans(26, bold: true)).foregroundStyle(K.fg)
                        .contentTransition(.opacity)
                    if let problem = sender.problem {
                        Text(problem).font(K.sans(15)).foregroundStyle(K.muted)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(sender.items.enumerated()), id: \.element.id) { index, item in
                                row(item)
                                if index < sender.items.count - 1 {
                                    Rectangle().fill(K.border).frame(height: 1).padding(.leading, 48)
                                }
                            }
                        }
                        .background(K.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                        Text(sender.finished ? "In Downloads › Pocket on your Mac, unless you chose another folder in Zenith."
                                             : "Keep this open until it's sent.")
                            .font(K.sans(13)).foregroundStyle(K.faint)
                    }
                }
                .padding(20)
            }
            .background(K.bg)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(sender.finished || sender.problem != nil ? "Done" : "Cancel", action: close)
                        .font(K.sans(15, bold: true))
                }
            }
        }
        .tint(K.fg)
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: sender.finished)
        .onChange(of: sender.allSent) { _, sent in
            guard sent else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                close()
            }
        }
    }

    private var headline: String {
        let mac = sender.macName ?? "your Mac"
        if sender.problem != nil { return "Send to Mac" }
        if sender.allSent { return "On \(mac)." }
        return "Sending to \(mac)…"
    }

    private func row(_ item: ShareSender.Item) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol(item.state)).font(.system(size: 22)).foregroundStyle(tint(item.state))
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(K.sans(14, bold: true)).foregroundStyle(K.fg).lineLimit(1).truncationMode(.middle)
                if item.state == .sending { ProgressView(value: item.fraction).tint(K.blue) }
                Text(line(item)).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func symbol(_ state: ShareSender.Item.State) -> String {
        switch state {
        case .reading, .sending: return "arrow.up.circle.fill"
        case .sent: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        }
    }

    private func tint(_ state: ShareSender.Item.State) -> Color {
        switch state {
        case .reading, .sending: return K.blue
        case .sent: return K.emerald
        case .failed: return K.red
        }
    }

    private func line(_ item: ShareSender.Item) -> String {
        let size = ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
        switch item.state {
        case .reading: return "Getting it ready…"
        case .sending: return "\(ByteCountFormatter.string(fromByteCount: item.moved, countStyle: .file)) of \(size)"
        case .sent: return "\(size) · sent"
        case .failed(let why): return why
        }
    }
}
