// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import PocketKit
import Security
import UIKit

/// What Celengan leaves for Pocket in the folder both apps share: its e-money
/// card and what is in each wallet. Only read, never sent anywhere.
@MainActor
@Observable
final class CelenganNotes {
    static let shared = CelenganNotes()

    private(set) var card: PocketEmoney?
    private(set) var held: PocketHeld?
    /// The card Celengan's e-money is, when Celengan has no number to tell by.
    var chosen: UUID? = UserDefaults.standard.string(forKey: "walletEmoneyCard").flatMap(UUID.init) {
        didSet { UserDefaults.standard.set(chosen?.uuidString, forKey: "walletEmoneyCard") }
    }

    func load() {
        if PocketDemo.isOn { card = PocketDemo.emoney; held = PocketDemo.held; return }
        let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: PocketEmoney.group)
        func data(_ name: String) -> Data? { folder.flatMap { try? Data(contentsOf: $0.appendingPathComponent(name)) } }
        card = data(PocketEmoney.file).flatMap(PocketEmoney.read)
        held = data(PocketHeld.file).flatMap { try? JSONDecoder().decode(PocketHeld.self, from: $0) }
    }
}

/// The Wallet's cards. Every file is sealed with a key the Keychain only
/// gives out after Face ID (or the passcode); the pictures and the key are
/// in memory while the Wallet is open and dropped when it locks.
@MainActor
@Observable
final class WalletStore {
    static let shared = WalletStore()

    enum Phase: Equatable {
        case empty, locked, checking, open
        /// `lost`: nothing can open these files again, so starting over is all that's left.
        case broken(String, lost: Bool)
    }
    enum Side: String, Sendable { case front, back }

    private(set) var phase: Phase = .empty
    private(set) var cards: [PocketWalletCard] = []
    private var faces: [String: UIImage] = [:]
    @ObservationIgnored private var key: SymmetricKey?

    private init() { lock() }

    func face(_ card: PocketWalletCard, _ side: Side) -> UIImage? { faces[WalletFiles.name(card.id, side)] }

    // MARK: Opening and locking

    func lock() {
        key = nil; faces = [:]; cards = []
        phase = PocketDemo.isOn || WalletFiles.hasCards || WalletFiles.hasInbox ? .locked : .empty
    }

    /// Face ID, then the cards. True once they are there.
    func unlock() async -> Bool {
        guard phase == .locked else { return phase == .open }
        phase = .checking
        if PocketDemo.isOn { cards = PocketDemo.wallet; phase = cards.isEmpty ? .empty : .open; return true }
        switch await WalletKey.get(create: !WalletFiles.hasCards) {
        case .cancelled: phase = .locked; return false
        case .failed(let why, let lost): phase = .broken(why, lost: lost); return false
        case .key(let key):
            let found = await Task.detached(priority: .userInitiated) { () -> WalletFiles.Contents? in
                guard let kept = WalletFiles.read(with: key) else { return nil }
                return WalletFiles.takeInbox(into: kept, with: key)
            }.value
            // Locked again (or left) while it was reading.
            guard phase == .checking else { return false }
            guard let found else { phase = .broken("The cards on this iPhone can't be read.", lost: true); return false }
            self.key = key; cards = found.cards; faces = found.faces
            phase = cards.isEmpty ? .empty : .open
            return true
        }
    }

    /// Adding the first card makes the key.
    private func readyToWrite() async -> Bool {
        if key != nil || PocketDemo.isOn { return true }
        guard phase == .empty, !WalletFiles.hasCards, case .key(let new) = await WalletKey.get(create: true) else { return false }
        key = new
        return true
    }

    // MARK: Changing it

    /// Adds a card in front of the last ones of its kind, or changes one. False when it couldn't be saved.
    func save(_ card: PocketWalletCard, front: CGImage?, back: CGImage?) async -> Bool {
        guard await readyToWrite() else { return false }
        var card = card, next = cards
        if back != nil { card.hasBack = true }
        if let index = next.firstIndex(where: { $0.id == card.id }) { next[index] = card } else {
            // Money, then ID, then the rest, as they are shown.
            let order = PocketWalletCard.Kind.allCases, rank = order.firstIndex(of: card.kind) ?? 0
            next.insert(card, at: next.firstIndex { (order.firstIndex(of: $0.kind) ?? 0) > rank } ?? next.count)
        }
        for (image, side) in [(front, Side.front), (back, .back)] {
            guard let image else { continue }
            let name = WalletFiles.name(card.id, side)
            if !PocketDemo.isOn {
                guard let key, let jpeg = CardScan.jpeg(image), WalletFiles.write(jpeg, name, with: key) else { return false }
            }
            faces[name] = UIImage(cgImage: image)
        }
        return commit(next)
    }

    func remove(_ card: PocketWalletCard) -> Bool {
        guard commit(cards.filter { $0.id != card.id }) else { return false }
        for side in [Side.front, .back] {
            let name = WalletFiles.name(card.id, side)
            faces[name] = nil
            if !PocketDemo.isOn { WalletFiles.delete(name) }
        }
        return true
    }

    /// One place up or down in the stack.
    func move(_ card: PocketWalletCard, by step: Int) {
        guard let from = cards.firstIndex(where: { $0.id == card.id }), cards.indices.contains(from + step) else { return }
        var next = cards
        next.swapAt(from, from + step)
        _ = commit(next)
    }

    private func commit(_ next: [PocketWalletCard]) -> Bool {
        if !PocketDemo.isOn { guard let key, WalletFiles.write(next, with: key) else { return false } }
        cards = next
        phase = next.isEmpty ? .empty : .open
        return true
    }

    /// Only when the key is gone for good: nothing can open these files any more.
    func startOver() {
        guard case .broken(_, true) = phase else { return }
        WalletFiles.deleteAll(); WalletKey.delete()
        lock()
    }
}

/// The key, in the Keychain of this iPhone only, behind Face ID.
enum WalletKey {
    enum Outcome: Sendable { case key(SymmetricKey), cancelled, failed(String, lost: Bool = false) }

    private static var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "id.satuvisual.zenith.pocket.wallet",
                                               kSecAttrAccount as String: "key"] }

    nonisolated static func get(create: Bool) async -> Outcome {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            return .failed("Set a passcode on this iPhone first. The Wallet opens with it, or with Face ID.")
        }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open your Wallet") else { return .cancelled }
        } catch { return .cancelled }
        var item: CFTypeRef?
        let ask: [String: Any] = [kSecReturnData as String: true, kSecUseAuthenticationContext as String: context]
        switch SecItemCopyMatching(query.merging(ask) { $1 } as CFDictionary, &item) {
        case errSecSuccess: return (item as? Data).map { .key(SymmetricKey(data: $0)) } ?? .failed("The Wallet's key can't be read.")
        case errSecItemNotFound: return create ? make() : .failed("The key to these cards isn't on this iPhone any more.", lost: true)
        case errSecUserCanceled, errSecAuthFailed: return .cancelled
        case let status: return .failed("The Wallet's key can't be read right now (\(status)).")
        }
    }

    private static func make() -> Outcome {
        let key = SymmetricKey(size: .bits256)
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil) else {
            return .failed("This iPhone can't keep the Wallet's key.")
        }
        let status = SecItemAdd(query.merging([kSecValueData as String: key.withUnsafeBytes { Data($0) }, kSecAttrAccessControl as String: access]) { $1 } as CFDictionary, nil)
        return status == errSecSuccess ? .key(key) : .failed("This iPhone can't keep the Wallet's key (\(status)).")
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// The sealed files: a list of the cards and one file for each picture.
/// Unreadable while the iPhone is locked, and left out of every backup.
enum WalletFiles {
    struct Contents: Sendable {
        var cards: [PocketWalletCard] = []
        var faces: [String: UIImage] = [:]
    }

    private static let list = "cards"
    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static var folder: URL { support.appendingPathComponent("Wallet") }
    private static var inbox: URL { support.appendingPathComponent(PocketWalletPack.folder) }

    static var hasCards: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(list).path) }
    static var hasInbox: Bool { FileManager.default.fileExists(atPath: inbox.appendingPathComponent(PocketWalletPack.file).path) }
    static func name(_ id: UUID, _ side: WalletStore.Side) -> String { id.uuidString + "." + side.rawValue }

    static func write(_ data: Data, _ name: String, with key: SymmetricKey) -> Bool {
        do {
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var url = folder, values = URLResourceValues()
                values.isExcludedFromBackup = true
                try url.setResourceValues(values)
            }
            try PocketWalletSeal.seal(data, as: name, with: key).write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
            return true
        } catch { return false }
    }

    static func write(_ cards: [PocketWalletCard], with key: SymmetricKey) -> Bool {
        (try? JSONEncoder().encode(cards)).map { write($0, list, with: key) } ?? false
    }

    private static func open(_ name: String, with key: SymmetricKey) -> Data? {
        (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? PocketWalletSeal.open($0, as: name, with: key) }
    }

    /// Nil when there are cards the key doesn't open.
    static func read(with key: SymmetricKey) -> Contents? {
        guard hasCards else { return Contents() }
        guard let data = open(list, with: key), let cards = try? JSONDecoder().decode([PocketWalletCard].self, from: data) else { return nil }
        var found = Contents(cards: cards)
        for card in cards {
            for side in [WalletStore.Side.front, .back] where side == .front ? card.drawn == nil : card.hasBack {
                let name = name(card.id, side)
                if let image = open(name, with: key).flatMap(UIImage.init(data:)) { found.faces[name] = image.preparingForDisplay() ?? image }
            }
        }
        return found
    }

    /// Cards prepared elsewhere (`PocketWalletPack`): sealed first, and only
    /// then is the open copy removed.
    static func takeInbox(into kept: Contents, with key: SymmetricKey) -> Contents {
        guard hasInbox, let data = try? Data(contentsOf: inbox.appendingPathComponent(PocketWalletPack.file)),
              let pack = try? JSONDecoder().decode(PocketWalletPack.self, from: data) else { return kept }
        var next = kept
        for entry in pack.entries where !next.cards.contains(where: { $0.id == entry.card.id }) {
            for (file, side) in [(entry.front, WalletStore.Side.front), (entry.back, .back)] {
                guard let file else { continue }
                let name = name(entry.card.id, side)
                guard let picture = try? Data(contentsOf: inbox.appendingPathComponent((file as NSString).lastPathComponent)),
                      let image = UIImage(data: picture), write(picture, name, with: key) else { return kept }
                next.faces[name] = image.preparingForDisplay() ?? image
            }
            next.cards.append(entry.card)
        }
        guard write(next.cards, with: key) else { return kept }
        try? FileManager.default.removeItem(at: inbox)
        return next
    }

    static func delete(_ name: String) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    static func deleteAll() { try? FileManager.default.removeItem(at: folder) }
}
