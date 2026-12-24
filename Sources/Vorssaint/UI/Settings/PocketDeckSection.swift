// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, Deck. The switch, the editor's
/// window and starting over. PocketDeckPart does the rest.
struct PocketDeckSection: View {
    @AppStorage(PocketDefaults.deckEnabled) private var enabled = true
    @ObservedObject private var store = PocketDeckStore.shared
    @State private var confirmingReset = false

    private let text = ZenithStrings.pocketDeck(.enUS)

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketDeck, footer: text.footer) {
            ZenithRow(text.enable, isOn: $enabled, info: text.enableCaption)
            if enabled {
                ZenithRow(text.edit, info: text.editCaption, essential: count, button: text.open) {
                    PocketDeckEditorWindow.show()
                }
                if PocketAudioDevices.blackHole() != nil {
                    ZenithRow(text.soundboard, info: text.soundboardReady) {
                        ZenithRowStatus(text: "BlackHole 2ch", symbol: "checkmark.circle.fill", color: ZenithStatus.success)
                    }
                } else {
                    ZenithRowStatus(text: PocketAudioDevices.blackHoleInstalled ? text.soundboardNotLoaded : text.soundboardMissing, symbol: "exclamationmark.triangle.fill", color: ZenithStatus.warning)
                }
                ZenithRow(text.reset, info: text.resetCaption, button: text.reset) { confirmingReset = true }
            }
        }
        .confirmationDialog(text.reset, isPresented: $confirmingReset) {
            Button(text.reset, role: .destructive) { store.reset() }
        } message: {
            Text(text.resetCaption)
        }
    }

    private var count: String {
        let keys = store.deck.allKeys.filter { if case .folder = $0.action { false } else { true } }.count
        return keys == 1 ? "1 key" : "\(keys) keys"
    }
}
