// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import PocketKit
import UIKit

/// Pocket Deck on the phone: pressing a key, and its apps' icons. The keys
/// themselves come from the Mac (`PocketModel.deck`).
extension PocketModel {
    /// Whether the Mac has Deck on (it names its deck's hash).
    var deckOn: Bool { state?.deckHash != nil }

    /// A key pressed. Folders open in the view; Claude opens its tab; every
    /// other key goes to the Mac by its id only.
    func press(_ key: PocketDeckKey) {
        switch key.action {
        case .folder:
            Haptics.select()
        case .claude:
            Haptics.tap()
            tab = .claude
        case .unsupported:
            Haptics.warning()
            show("That key needs a newer Pocket.", ok: false)
        default:
            Haptics.tap()
            send(.deck(key: key.id))
        }
    }

    /// A soundboard folder opened or left here: the Mac puts its sounds on
    /// the microphone (BlackHole) while it's open. Said once per change.
    func setSoundboard(_ open: Bool) {
        guard open != soundboardOpen, !PocketDemo.isOn else { return }
        soundboardOpen = open
        if open, !deckOn { return }
        send(.soundboard(open: open))
    }

    /// An app's icon from the deck, decoded once.
    func deckIcon(_ bundleID: String) -> UIImage? {
        guard let data = deck?.icons[bundleID] else { return nil }
        return DeckIcons.image(bundleID, data)
    }
}

enum DeckIcons {
    // NSCache is safe to use from any thread.
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()

    static func image(_ bundleID: String, _ data: Data) -> UIImage? {
        let name = "\(bundleID)#\(data.count)" as NSString
        if let image = cache.object(forKey: name) { return image }
        guard let image = UIImage(data: data, scale: 3) else { return nil }
        cache.setObject(image, forKey: name)
        return image
    }
}

/// The deck on disk, so the page shows at once and it's downloaded again
/// only when the Mac's hash says it changed.
enum DeckCache {
    private static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pocket-deck.json")
    }

    static func load() -> PocketDeckBox? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PocketDeckBox.self, from: data)
    }

    static func save(_ box: PocketDeckBox) {
        guard let data = try? JSONEncoder().encode(box) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
