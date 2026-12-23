// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

// Pocket Files: the Mac's files on the phone, both ways. The phone asks
// (`PocketCommand.files`) and the Mac answers over the live channel
// (`PocketLive.files`, named by the command's id). A file itself never goes
// through a box: it is cut into pieces, each sealed with the pairing key
// (bound to its transfer, index and count), and carried through the relay's
// Storage bucket, where the receiver deletes every piece it has read.

// MARK: Requests (phone → Mac)

public enum PocketFilesRequest: Codable, Hashable, Sendable {
    /// Favorites, recent files and where received files go.
    case home
    /// A folder's contents, a page at a time.
    case list(path: String, page: Int)
    /// Files and folders whose name holds `query`, through Spotlight.
    case search(query: String)
    /// Small previews of these files (at most `PocketFiles.thumbnailBatch`).
    case thumbnails(paths: [String])
    /// Send this file (or folder, zipped) to the phone.
    case download(path: String)
    /// The phone is sending this file; save it in `folder` (nil: Downloads/Pocket).
    case deliver(PocketFileTransfer, folder: String?)
    /// Pin a folder to Favorites, or unpin it.
    case favorite(path: String, on: Bool)
    /// Stop a transfer either way and drop its pieces.
    case cancel(transfer: UUID)
    /// Pocket Camera: the Lightroom presets on the Mac, and where shots go.
    case looks
    /// Pocket Camera: put a question about a picture to GPT, with the Mac's key.
    case ask(PocketAsk)
}

// MARK: Replies (Mac → phone)

public struct PocketFileEntry: Codable, Hashable, Sendable, Identifiable {
    public var path: String
    public var name: String
    public var folder: Bool
    /// Bytes, for files.
    public var size: Int64?
    public var modified: Date?
    /// The uniform type identifier, for the icon.
    public var type: String?
    /// Whether the Mac can draw a preview of it (images, videos, PDFs …).
    public var previewable: Bool
    public var id: String { path }

    public init(path: String, name: String, folder: Bool, size: Int64? = nil, modified: Date? = nil,
                type: String? = nil, previewable: Bool = false) {
        self.path = path; self.name = name; self.folder = folder; self.size = size
        self.modified = modified; self.type = type; self.previewable = previewable
    }
}

public struct PocketFilesHome: Codable, Hashable, Sendable {
    public var favorites: [PocketFileEntry]
    public var recents: [PocketFileEntry]
    /// Where files from the phone land unless a folder is chosen.
    public var inbox: String
    /// The Mac user's home folder, so paths can read "~/…".
    public var home: String
    public init(favorites: [PocketFileEntry], recents: [PocketFileEntry], inbox: String, home: String) {
        self.favorites = favorites; self.recents = recents; self.inbox = inbox; self.home = home
    }
}

public struct PocketFolderListing: Codable, Hashable, Sendable {
    public var path: String
    public var name: String
    /// nil at the top of the disk.
    public var parent: String?
    public var entries: [PocketFileEntry]
    public var page: Int
    /// Every entry in the folder, across pages.
    public var total: Int
    public var favorite: Bool
    public init(path: String, name: String, parent: String?, entries: [PocketFileEntry], page: Int, total: Int,
                favorite: Bool) {
        self.path = path; self.name = name; self.parent = parent; self.entries = entries
        self.page = page; self.total = total; self.favorite = favorite
    }
    public var hasMore: Bool { (page + 1) * PocketFiles.pageSize < total }
}

public struct PocketFileThumbnail: Codable, Hashable, Sendable {
    public var path: String
    public var jpeg: Data
    public init(path: String, jpeg: Data) { self.path = path; self.jpeg = jpeg }
}

/// One file on its way, either direction.
public struct PocketFileTransfer: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var size: Int64
    public var pieceSize: Int
    public var pieces: Int
    public var type: String?

    public init(id: UUID = UUID(), name: String, size: Int64, pieceSize: Int = PocketFiles.pieceSize, type: String? = nil) {
        self.id = id
        self.name = name
        self.size = size
        self.pieceSize = pieceSize
        self.pieces = PocketFiles.pieceCount(size: size, pieceSize: pieceSize)
        self.type = type
    }

    /// Where piece `index` lies in the file.
    public func range(of index: Int) -> Range<Int64> {
        let start = Int64(index) * Int64(pieceSize)
        return start..<min(size, start + Int64(pieceSize))
    }

    /// Sane enough to act on: a name, a size within the limit, pieces that cover it.
    public var isValid: Bool {
        !name.isEmpty && name.count <= 255 && size >= 0 && size <= PocketFiles.maxBytes
            && pieceSize > 0 && pieceSize <= PocketFiles.pieceSize
            && pieces == PocketFiles.pieceCount(size: size, pieceSize: pieceSize)
    }
}

public struct PocketFilesReply: Codable, Hashable, Sendable {
    public enum Body: Codable, Hashable, Sendable {
        case home(PocketFilesHome)
        case listing(PocketFolderListing)
        case results(query: String, [PocketFileEntry])
        case thumbnails([PocketFileThumbnail])
        /// A download is on its way: read its pieces as they arrive.
        case sending(PocketFileTransfer)
        /// A file from the phone was saved, under this name in this folder.
        case saved(transfer: UUID, name: String, folder: String)
        case favorited(path: String, on: Bool)
        case looks(PocketLookShelf)
        /// GPT's answer to `.ask`.
        case answer(PocketAnswer)
        /// The request failed, in a line the phone shows.
        case failed(String)
    }

    /// The command's id (`PocketLink.send` returns it).
    public var request: UUID
    public var body: Body
    public init(request: UUID, body: Body) { self.request = request; self.body = body }
}

// MARK: Rules

public enum PocketFiles {
    /// Pieces of 8 MB: under Storage's per-object limit once sealed, and
    /// small enough for a share extension's memory.
    public static let pieceSize = 8 << 20
    /// The largest file either side sends. The relay's free plan holds 1 GB
    /// and pieces are deleted as they are read, so this is a guard, not a fit.
    public static let maxBytes: Int64 = 4 << 30
    public static let pageSize = 200
    public static let thumbnailBatch = 12
    public static let thumbnailPixels = 160
    public static let searchLimit = 60
    public static let recentLimit = 30
    /// Pieces left behind (a phone that went away mid-transfer) are swept after this.
    public static let staleAfter: TimeInterval = 24 * 60 * 60
    /// The Storage bucket the relay's SQL makes.
    public static let bucket = "pocket-files"

    public static func pieceCount(size: Int64, pieceSize: Int) -> Int {
        guard size > 0, pieceSize > 0 else { return 1 }
        return Int((size + Int64(pieceSize) - 1) / Int64(pieceSize))
    }

    /// A name safe to save under: no folders, no leading dots, no control
    /// characters; "File" when nothing is left.
    public static func safeName(_ name: String) -> String {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == ":" || $0 == "\\" }).last.map(String.init) ?? ""
        let clean = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var trimmed = Substring(clean)
        while trimmed.first == "." { trimmed = trimmed.dropFirst() }
        let result = String(trimmed.prefix(200))
        return result.isEmpty ? "File" : result
    }

    /// `name`, or "name 2.ext", "name 3.ext" … the first that `exists` says is free.
    public static func available(_ name: String, exists: (String) -> Bool) -> String? {
        guard exists(name) else { return name }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        for n in 2...999 {
            let next = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !exists(next) { return next }
        }
        return nil
    }
}

extension PocketPairing {
    /// The pairing's folder in the Files bucket (64 hex characters, as the
    /// bucket's policies require).
    public var filesFolder: String { derive("files") }

    public func fileObject(_ transfer: UUID, piece: Int) -> String {
        "\(filesFolder)/\(transfer.uuidString.lowercased())-\(piece)"
    }
}

// MARK: Sealing pieces

/// Seals one piece as nonce ‖ ciphertext ‖ tag (raw bytes: Storage takes
/// binary), bound to its transfer, index and count so a piece can't be
/// swapped, reordered or replayed into another file.
public struct PocketPieceSealer: Sendable {
    private let key: SymmetricKey

    public init(pairing: PocketPairing) { key = pairing.symmetricKey }
    public init(key: SymmetricKey) { self.key = key }

    private func aad(_ transfer: PocketFileTransfer, _ index: Int) -> Data {
        Data("zenith-pocket/v1/aad/file/\(transfer.id.uuidString.lowercased())/\(index)/\(transfer.pieces)/\(transfer.size)".utf8)
    }

    public func seal(_ piece: Data, of transfer: PocketFileTransfer, index: Int) throws -> Data {
        let box = try ChaChaPoly.seal(piece, using: key, authenticating: aad(transfer, index))
        return box.combined
    }

    public func open(_ sealed: Data, of transfer: PocketFileTransfer, index: Int) throws -> Data {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: key, authenticating: aad(transfer, index)) else {
            throw PocketSealError.cannotOpen
        }
        let expected = transfer.range(of: index)
        guard plain.count == Int(expected.upperBound - expected.lowerBound) else { throw PocketSealError.badPayload }
        return plain
    }
}

// MARK: Storage

/// The relay's Storage bucket over plain HTTPS, with the anon key.
public struct PocketFileStore: Sendable {
    public struct Object: Sendable, Equatable {
        public var name: String
        public var createdAt: Date?
    }

    public let relay: PocketRelayConfig
    private let session: URLSession

    public init(relay: PocketRelayConfig, session: URLSession = .shared) {
        self.relay = relay
        self.session = session
    }

    private func request(_ path: String, method: String) -> URLRequest {
        var r = URLRequest(url: relay.url.appendingPathComponent("storage/v1/\(path)"))
        r.httpMethod = method
        r.timeoutInterval = 120
        r.setValue(relay.anonKey, forHTTPHeaderField: "apikey")
        r.setValue("Bearer \(relay.anonKey)", forHTTPHeaderField: "Authorization")
        return r
    }

    public func put(_ object: String, _ data: Data) async throws {
        var r = request("object/\(PocketFiles.bucket)/\(object)", method: "POST")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        r.setValue("true", forHTTPHeaderField: "x-upsert")
        let (_, response) = try await session.upload(for: r, from: data)
        try Self.check(response)
    }

    /// nil while the piece isn't there (yet, or any more).
    public func get(_ object: String) async throws -> Data? {
        let r = request("object/authenticated/\(PocketFiles.bucket)/\(object)", method: "GET")
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Storage answers a missing object with 400 and a "not found" body.
        if code == 404 || code == 400 { return nil }
        guard (200..<300).contains(code) else { throw PocketRelayError.http(code) }
        return data
    }

    public func delete(_ objects: [String]) async throws {
        guard !objects.isEmpty else { return }
        var r = request("object/\(PocketFiles.bucket)", method: "DELETE")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["prefixes": objects])
        let (_, response) = try await session.data(for: r)
        try Self.check(response)
    }

    /// The objects in a folder (up to 1000), oldest first.
    public func list(_ folder: String) async throws -> [Object] {
        var r = request("object/list/\(PocketFiles.bucket)", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "prefix": folder, "limit": 1000, "offset": 0,
            "sortBy": ["column": "created_at", "order": "asc"],
        ] as [String: Any])
        let (data, response) = try await session.data(for: r)
        try Self.check(response)
        return try Self.parseList(data, folder: folder)
    }

    static func parseList(_ data: Data, folder: String) throws -> [Object] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw PocketRelayError.badResponse
        }
        return rows.compactMap { row in
            // A row without an id is a folder placeholder.
            guard let name = row["name"] as? String, row["id"] is String else { return nil }
            let created = (row["created_at"] as? String).flatMap(PocketBoxClient.parseTimestamp)
            return Object(name: "\(folder)/\(name)", createdAt: created)
        }
    }

    private static func check(_ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw PocketRelayError.http(code) }
    }
}

// MARK: Carrying a file

public enum PocketCarryError: Error, Equatable, Sendable {
    case cancelled
    /// A piece didn't come within the wait (the sender went away).
    case timedOut
    case unreadable
}

/// Sends and receives one file's pieces. The sender uploads in order; the
/// receiver reads each piece as soon as it is there, writes it out and
/// deletes it, so the bucket holds a piece or two at a time.
public struct PocketFileCarrier: Sendable {
    public let pairing: PocketPairing
    private let store: PocketFileStore
    private let sealer: PocketPieceSealer
    /// How long the receiver waits for one piece before giving up.
    public var pieceWait: TimeInterval = 180

    public init(pairing: PocketPairing, session: URLSession = .shared) {
        self.pairing = pairing
        store = PocketFileStore(relay: pairing.relay, session: session)
        sealer = PocketPieceSealer(pairing: pairing)
    }

    /// Uploads `file` as `transfer`; `progress` gets the bytes sent so far.
    public func send(_ file: URL, as transfer: PocketFileTransfer,
                     progress: @Sendable (Int64) -> Void = { _ in },
                     cancelled: @Sendable () -> Bool = { false }) async throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        for index in 0..<transfer.pieces {
            if cancelled() || Task.isCancelled { throw PocketCarryError.cancelled }
            let range = transfer.range(of: index)
            try handle.seek(toOffset: UInt64(range.lowerBound))
            let piece = try handle.read(upToCount: Int(range.upperBound - range.lowerBound)) ?? Data()
            guard piece.count == Int(range.upperBound - range.lowerBound) else { throw PocketCarryError.unreadable }
            let sealed = try sealer.seal(piece, of: transfer, index: index)
            try await retrying { try await store.put(pairing.fileObject(transfer.id, piece: index), sealed) }
            progress(range.upperBound)
        }
    }

    /// Downloads `transfer` into `file` (created or replaced), deleting each
    /// piece once written; `progress` gets the bytes received so far.
    public func receive(_ transfer: PocketFileTransfer, into file: URL,
                        progress: @Sendable (Int64) -> Void = { _ in },
                        cancelled: @Sendable () -> Bool = { false }) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        for index in 0..<transfer.pieces {
            let object = pairing.fileObject(transfer.id, piece: index)
            let started = Date()
            var delay: UInt64 = 300_000_000
            var sealed: Data?
            while sealed == nil {
                if cancelled() || Task.isCancelled { throw PocketCarryError.cancelled }
                sealed = try? await store.get(object)
                if sealed != nil { break }
                guard Date().timeIntervalSince(started) < pieceWait else { throw PocketCarryError.timedOut }
                try? await Task.sleep(nanoseconds: delay)
                delay = min(delay * 2, 2_000_000_000)
            }
            let piece = try sealer.open(sealed ?? Data(), of: transfer, index: index)
            try handle.write(contentsOf: piece)
            try? await store.delete([object])
            progress(transfer.range(of: index).upperBound)
        }
    }

    /// Deletes whatever of `transfer` is still in the bucket.
    public func discard(_ transfer: PocketFileTransfer) async {
        let objects = (0..<transfer.pieces).map { pairing.fileObject(transfer.id, piece: $0) }
        for start in stride(from: 0, to: objects.count, by: 100) {
            try? await store.delete(Array(objects[start..<min(start + 100, objects.count)]))
        }
    }

    /// Deletes pieces older than `PocketFiles.staleAfter` in this pairing's folder.
    @discardableResult
    public func sweep(now: Date = Date()) async -> Int {
        guard let objects = try? await store.list(pairing.filesFolder) else { return 0 }
        let stale = objects.filter { ($0.createdAt ?? now) < now.addingTimeInterval(-PocketFiles.staleAfter) }.map(\.name)
        guard !stale.isEmpty else { return 0 }
        try? await store.delete(stale)
        return stale.count
    }

    private func retrying(_ work: () async throws -> Void) async throws {
        var attempt = 0
        while true {
            do { return try await work() } catch {
                attempt += 1
                if attempt >= 3 || Task.isCancelled { throw error }
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
            }
        }
    }
}
