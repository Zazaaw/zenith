// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine
import CoreImage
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

/// The keys' own pictures (a meme on a Soundboard key …), in Zenith's
/// `DeckPictures` folder by name: square HEIC, small enough that a deck's
/// worth travels in a few boxes (`PocketDeckPictures`).
enum PocketDeckPictureStore {
    /// Pixels a side: a Soundboard pad's face at 3x, near enough.
    static let pixels = 160
    private static var cache: [String: Data] = [:]

    static var folder: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("DeckPictures", isDirectory: true)
    }

    /// The pictures named, those this Mac has.
    static func pictures(_ names: Set<String>) -> [String: Data] {
        var out: [String: Data] = [:]
        for name in names { if let data = data(name) { out[name] = data } }
        return out
    }

    static func data(_ name: String) -> Data? {
        guard PocketDeckPictureRules.isName(name), let folder else { return nil }
        if let cached = cache[name] { return cached }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".heic")) else { return nil }
        cache[name] = data
        return data
    }

    static func image(_ name: String) -> NSImage? {
        data(name).flatMap(NSImage.init(data:))
    }

    /// An image file as a key's picture: the whole of it on a blurred fill of
    /// itself, so a meme's caption stays. Its name, or nil when it can't be read.
    static func importImage(_ source: URL) -> String? {
        guard let folder, PrivateFileStore.createDirectory(at: folder),
              let image = NSImage(contentsOf: source), let data = encode(image) else { return nil }
        let name = PocketDeckPictureRules.name(for: data)
        let target = folder.appendingPathComponent(name + ".heic")
        if !FileManager.default.fileExists(atPath: target.path) {
            guard (try? data.write(to: target, options: .atomic)) != nil else { return nil }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        cache[name] = data
        return name
    }

    private static func encode(_ image: NSImage) -> Data? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = CGFloat(pixels)
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = CGFloat(source.width), height = CGFloat(source.height)
        guard width > 0, height > 0 else { return nil }
        // The fill: the picture stretched over the square, blurred.
        if let blurred = blurred(source) {
            context.draw(blurred, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        // Nearly square fills it; anything longer fits whole.
        let fill = max(width, height) / min(width, height) < 1.25
        let scale = fill ? max(side / width, side / height) : min(side / width, side / height)
        let drawn = CGSize(width: width * scale, height: height * scale)
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2,
                                        width: drawn.width, height: drawn.height))
        guard let picture = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.55] as CFDictionary)
        guard CGImageDestinationFinalize(destination), out.length > 0, out.length <= PocketDeckPictures.maxPictureBytes else { return nil }
        return out as Data
    }

    private static func blurred(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(max(image.width, image.height) / 14, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }
}
