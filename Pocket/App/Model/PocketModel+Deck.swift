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
    func press(_ key: PocketDeckKey, gesture: PocketDeckGesture = .tap) {
        switch key.action(for: gesture) {
        case .folder:
            Haptics.select()
        case .claude:
            Haptics.tap()
            tab = .claude
        case .unsupported:
            Haptics.warning()
            show("That key needs a newer Pocket.", ok: false)
        default:
            if gesture == .hold { Haptics.success() } else { Haptics.tap() }
            send(gesture == .tap ? .deck(key: key.id) : .deckGesture(key: key.id, gesture: gesture))
        }
    }

    /// A dial turned `steps` (negative: left); the view gathers a turn's
    /// steps and sends them a few times a second, under the Mac's limit.
    func turn(_ key: PocketDeckKey, steps: Int) {
        guard steps != 0 else { return }
        send(.deckDial(key: key.id, steps: max(-PocketDeckDial.maxSteps, min(PocketDeckDial.maxSteps, steps))))
    }

    /// The keys the deck shows at its top: the front app's profile, unless
    /// the person chose the main deck.
    func deckTop(_ deck: PocketDeck, main: Bool) -> (keys: [PocketDeckKey], profile: PocketDeckProfile?) {
        guard !main, let profile = deck.profile(for: state?.frontApp) else { return (deck.keys, nil) }
        return (profile.keys, profile)
    }

    /// A soundboard folder opened or left here: the Mac puts its sounds on
    /// the microphone (BlackHole) while it's open. Said once per change.
    func setSoundboard(_ open: Bool) {
        guard open != soundboardOpen, !PocketDemo.isOn else { return }
        soundboardOpen = open
        if open, !deckOn { return }
        // Not sent (no connection): the state's check says it again later.
        _ = send(.soundboard(open: open))
    }

    /// An app's icon from the deck, decoded once.
    func deckIcon(_ bundleID: String) -> UIImage? {
        guard let data = deck?.icons[bundleID] else { return nil }
        return DeckIcons.image(bundleID, data)
    }

    /// A key's picture from the deck's picture boxes, decoded once.
    func deckPicture(_ name: String) -> UIImage? {
        guard let data = deckPictures[name] else { return nil }
        return DeckIcons.image("picture:" + name, data)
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

/// The deck's picture boxes on disk, one file each, so a box is downloaded
/// again only when the deck names a new hash for it.
enum DeckPictureCache {
    struct Held: Codable, Sendable {
        let hash: String
        let pictures: [String: Data]
    }

    private static func url(_ index: Int) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pocket-deck-pictures-\(index).json")
    }

    static func load(count: Int) -> [Int: Held] {
        var out: [Int: Held] = [:]
        for index in 0..<min(count, PocketDeckPictures.maxBoxes) {
            guard let data = try? Data(contentsOf: url(index)),
                  let held = try? JSONDecoder().decode(Held.self, from: data) else { continue }
            out[index] = held
        }
        return out
    }

    static func save(_ held: Held, index: Int) {
        guard let data = try? JSONEncoder().encode(held) else { return }
        try? data.write(to: url(index), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func merged(_ boxes: [Int: Held]) -> [String: Data] {
        boxes.keys.sorted().reduce(into: [:]) { out, index in
            out.merge(boxes[index]?.pictures ?? [:]) { first, _ in first }
        }
    }

    /// Box files from `index` on.
    static func drop(from index: Int) {
        for each in index..<PocketDeckPictures.maxBoxes { try? FileManager.default.removeItem(at: url(each)) }
    }

    static func clear() { drop(from: 0) }
}
