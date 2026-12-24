// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Zenith fork: Pocket Deck's keys, kept on this Mac in Application Support
/// (owner-only, like the rest of Zenith's own material). The editor changes
/// them; PocketDeckPart sends them to the phone. Main thread only.
final class PocketDeckStore: ObservableObject {
    static let shared = PocketDeckStore()
    /// Posted on the main thread after the deck changed.
    static let changed = Notification.Name("ZenithPocketDeckChanged")

    @Published private(set) var deck: PocketDeck

    private let url: URL?

    private init() {
        url = PrivateFileStore.containerURL?.appendingPathComponent("PocketDeck.json")
        if let url, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(PocketDeck.self, from: data) {
            deck = saved
        } else {
            // A file this build can't read is kept aside, never written over.
            if let url, FileManager.default.fileExists(atPath: url.path) {
                let aside = url.deletingLastPathComponent()
                    .appendingPathComponent("PocketDeck-unread-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: url, to: aside)
            }
            // Saved at once, so its ids (and the phone's copy) last.
            deck = PocketDeckSeed.deck
            save()
        }
    }

    func update(_ change: (inout PocketDeck) -> Void) {
        var next = deck
        change(&next)
        set(next)
    }

    func set(_ next: PocketDeck) {
        let next = next.withoutIcons
        guard next != deck else { return }
        deck = next
        save()
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func reset() { set(PocketDeckSeed.deck) }

    private func save() {
        guard let url, PrivateFileStore.createDirectory(at: url.deletingLastPathComponent()) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(deck) else { return }
        PrivateFileStore.write(data, to: url)
    }
}

/// Apps' icons, small, for the keys that show one: drawn once per app.
enum PocketDeckIcons {
    /// Points on the phone's largest key face, at 3x.
    static let pixels = 120
    private static var cache: [String: Data] = [:]

    /// The app with `bundleID` on this Mac, if any.
    static func appURL(_ bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func appName(_ bundleID: String) -> String? {
        guard let url = appURL(bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func image(_ bundleID: String) -> NSImage? {
        guard let url = appURL(bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// The icons for `bundleIDs`, as many as fit in `budget` bytes.
    static func icons(_ bundleIDs: Set<String>, budget: Int) -> [String: Data] {
        var out: [String: Data] = [:]
        var used = 0
        for id in bundleIDs.sorted() {
            guard let data = icon(id) else { continue }
            // Base64 in the box's JSON.
            let cost = data.count * 4 / 3 + id.count + 8
            guard used + cost <= budget else { break }
            used += cost
            out[id] = data
        }
        return out
    }

    static func icon(_ bundleID: String) -> Data? {
        if let cached = cache[bundleID] { return cached }
        guard let image = image(bundleID), let data = encode(image) else { return nil }
        cache[bundleID] = data
        return data
    }

    /// HEIC keeps the icon's transparency at a tenth of a PNG's size; PNG
    /// where HEIC can't be written.
    private static func encode(_ image: NSImage) -> Data? {
        let size = pixels
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = context.makeImage() else { return nil }
        for (type, options) in [(UTType.heic, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary),
                                (UTType.png, [:] as CFDictionary)] {
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, cgImage, options)
            if CGImageDestinationFinalize(destination), out.length > 0 { return out as Data }
        }
        return nil
    }
}
