// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, Files. The switch; while it is on,
/// whether Zenith has Full Disk Access, the favorite folders the phone opens
/// on, where files from the phone are saved, and hidden files.
/// PocketFilesPart does the rest.
struct PocketFilesSection: View {
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(PocketFilesDefaults.enabled) private var enabled = false
    @AppStorage(PocketFilesDefaults.showHidden) private var showHidden = false
    @AppStorage(PocketFilesDefaults.inbox) private var inbox = ""
    @State private var favorites = PocketFilesSettings.favorites()

    private let text = ZenithStrings.pocketFiles(.enUS)
    private var home: String { NSHomeDirectory() }

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketFiles, footer: text.footer) {
            ZenithRow(text.enable, isOn: $enabled, info: text.enableCaption)
            if enabled {
                if !permissions.fullDiskAccess {
                    ZenithRowStatus(text: text.fullDiskAccess, symbol: "exclamationmark.triangle.fill", color: ZenithStatus.warning)
                    ZenithRow(text.fullDiskAccessTitle, button: text.openFullDiskAccess) {
                        permissions.openFullDiskAccessSettings()
                    }
                }
                ZenithRow(text.favorites, info: text.favoritesCaption, button: text.addFolder) { addFavorite() }
                ForEach(favorites, id: \.self) { path in
                    ZenithRow(PocketFilesText.abbreviated(path, home: home), button: text.remove) {
                        PocketFilesSettings.setFavorite(path, on: false)
                    }
                }
                ZenithRow(text.inbox, info: text.inboxCaption,
                          essential: PocketFilesText.abbreviated(PocketFilesSettings.inbox(), home: home)) {
                    HStack(spacing: 8) {
                        Button(text.show) { showInbox() }
                        Button(text.choose) { chooseInbox() }
                    }
                }
                ZenithRow(text.showHidden, isOn: $showHidden, info: text.showHiddenCaption)
            }
        }
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            let next = PocketFilesSettings.favorites()
            if next != favorites { favorites = next }
        }
    }

    private func pick(_ prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return nil }
        return panel.url?.path
    }

    private func addFavorite() {
        guard let path = pick(text.addFolder) else { return }
        PocketFilesSettings.setFavorite(path, on: true)
    }

    private func chooseInbox() {
        guard let path = pick(text.choose) else { return }
        inbox = path
    }

    private func showInbox() {
        let path = PocketFilesSettings.inbox()
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
    }
}
