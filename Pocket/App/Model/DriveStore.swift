// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import PocketKit
import Security
import UIKit

enum DriveTrouble: Error, Equatable {
    case offline, refused, signIn, gone, server

    var line: String {
        switch self {
        case .offline: "Zenith Files can't be reached. Check your connection, then try again."
        case .refused: "The key on this iPhone no longer works. Disconnect Drive, then scan the code again."
        case .signIn: "Google wants you to sign in again. Do it once on your Mac."
        case .gone: "It isn't in Drive anymore."
        case .server: "Drive didn't answer. Try again in a moment."
        }
    }
}

/// Drive, through Zenith Files: this iPhone holds only the key to that
/// server, in its Keychain. What is browsed stays in memory; a file opened
/// is kept in the temporary folder until Pocket starts again.
@MainActor
@Observable
final class DriveStore {
    static let shared = DriveStore()

    private(set) var key: PocketDriveKey?
    private(set) var space: PocketDriveSpace?
    private(set) var links: [PocketDriveLink]?
    private(set) var recent: [PocketDriveItem]?
    private(set) var trouble: DriveTrouble?
    private var site: String?
    @ObservationIgnored private let pictures = NSCache<NSString, UIImage>()
    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private init() {
        pictures.totalCostLimit = 60_000_000
        try? FileManager.default.removeItem(at: Self.folder)
        key = PocketDemo.isOn ? PocketDriveKey(code: "zenith-files://connect?host=demo.invalid&key=" + String(repeating: "demo", count: 10)) : DriveKeychain.load()
    }

    /// Answers nobody has read here yet.
    var freshAnswers: Int { (links ?? []).reduce(0) { $0 + ($1.fresh ?? 0) } }
    var openLinks: Int? { links.map { all in all.filter { $0.isOpen(now: Date()) }.count } }

    // MARK: Connecting

    /// Tries the scanned key before keeping it.
    func connect(_ new: PocketDriveKey) async -> DriveTrouble? {
        do {
            let hello: Hello = try await ask(new.request("GET", "hello"))
            guard DriveKeychain.save(new) else { return .server }
            key = new; site = hello.site
            return nil
        } catch { return Self.trouble(error) }
    }

    func disconnect() {
        DriveKeychain.delete()
        key = nil; space = nil; links = nil; recent = nil; site = nil; trouble = nil
        pictures.removeAllObjects()
        try? FileManager.default.removeItem(at: Self.folder)
    }

    // MARK: Reading

    private struct Hello: Decodable { var site: String }
    private struct Links: Decodable { var links: [PocketDriveLink] }
    private struct Files: Decodable { var files: [PocketDriveItem] }

    func load() async {
        guard let key else { return }
        if PocketDemo.isOn { space = PocketDemo.driveSpace; links = links ?? PocketDemo.driveLinks; recent = PocketDemo.driveFiles.filter { !$0.folder }; site = "https://files.example.com"; return }
        do {
            async let hello: Hello = ask(key.request("GET", "hello"))
            async let space: PocketDriveSpace = ask(key.request("GET", "quota"))
            async let links: Links = ask(key.request("GET", "links"))
            async let recent: Files = ask(key.request("GET", "recent"))
            // The links are the server's own: they show even when Google wants a new sign-in.
            site = try await hello.site; self.links = try await links.links
            self.space = try await space; self.recent = try await recent.files
            trouble = nil
        } catch { if !Task.isCancelled { trouble = Self.trouble(error) } }
    }

    func folder(_ id: String) async -> Result<PocketDriveFolder, DriveTrouble> {
        if PocketDemo.isOn { return .success(.init(id: id, name: "My Drive", files: id == "root" ? PocketDemo.driveFiles : PocketDemo.driveCards)) }
        return await result { try await self.ask(self.key?.request("GET", "drive", query: ["d": id])) }
    }

    func find(_ words: String) async -> Result<[PocketDriveItem], DriveTrouble> {
        if PocketDemo.isOn { return .success(PocketDemo.driveFiles.filter { $0.name.localizedCaseInsensitiveContains(words) }) }
        return await result { let found: Files = try await self.ask(self.key?.request("GET", "drive", query: ["q": words])); return found.files }
    }

    func picture(_ item: PocketDriveItem, big: Bool = false) async -> UIImage? {
        guard item.look, !item.folder else { return nil }
        if PocketDemo.isOn { return PocketDemo.drivePicture(item) }
        let name = (item.id + (big ? "+" : "")) as NSString
        if let kept = pictures.object(forKey: name) { return kept }
        guard let request = key?.request("GET", "look/" + item.id, query: [big ? "big" : "card": "1"]),
              let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        pictures.setObject(image, forKey: name, cost: Int(image.size.width * image.size.height * 4))
        return image
    }

    // MARK: Opening a file

    private static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Drive", isDirectory: true) }

    /// Brings a file down, or gives the one already here.
    func fetch(_ item: PocketDriveItem, progress: @escaping @MainActor (Double) -> Void) async -> Result<URL, DriveTrouble> {
        let home = Self.folder.appendingPathComponent(item.id, isDirectory: true)
        if let kept = try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).first { return .success(kept) }
        guard var request = key?.request("GET", "file/" + item.id), !PocketDemo.isOn else { return .failure(.server) }
        request.timeoutInterval = 120
        return await result { [session] in
            let watch = DownloadWatch { part in Task { @MainActor in progress(part) } }
            let (file, response) = try await session.download(for: request, delegate: watch)
            try Self.check(response)
            // The server names it; only the last part of that name is ever used.
            let name = (response.suggestedFilename.map { ($0 as NSString).lastPathComponent } ?? item.name).replacingOccurrences(of: "/", with: "_")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let place = home.appendingPathComponent(name.isEmpty || name.hasPrefix(".") ? "file" + name : name)
            try FileManager.default.moveItem(at: file, to: place)
            return place
        }
    }

    // MARK: Links

    func address(_ link: PocketDriveLink) -> URL? { site.flatMap { URL(string: "\($0)/s/\(link.id)") } }

    func share(_ item: PocketDriveItem, title: String, view: PocketDriveLink.Look, life: PocketDriveLife, review: Bool, most: Int) async -> Result<PocketDriveLink, DriveTrouble> {
        let now = Date(), change = PocketDriveChange(root: item.id, title: title, view: view, life: life, review: review, most: most)
        if PocketDemo.isOn {
            let link = PocketDriveLink(id: "demo\(links?.count ?? 0)", title: title, root: item.id, view: view, made: 0, until: life.closes(from: now).map { Int64($0.timeIntervalSince1970 * 1000) }, review: review ? 1 : 0, most: most)
            links = [link] + (links ?? []); return .success(link)
        }
        let made: Result<PocketDriveLink, DriveTrouble> = await result {
            if self.site == nil { let hello: Hello = try await self.ask(self.key?.request("GET", "hello")); self.site = hello.site }
            return try await self.ask(self.key?.request("POST", "links", body: change.body(now: now)))
        }
        if case .success(let link) = made { links = [link] + (links ?? []) }
        return made
    }

    func change(_ link: PocketDriveLink, _ change: PocketDriveChange) async -> DriveTrouble? {
        let changed: Result<PocketDriveLink, DriveTrouble>
        if PocketDemo.isOn {
            var next = link
            if let shut = change.shut { next.shut = shut ? 1 : 0 }
            if let view = change.view { next.view = view }
            if let review = change.review { next.review = review ? 1 : 0 }
            if let most = change.most { next.most = most }
            if let life = change.life { next.until = life.closes(from: Date()).map { Int64($0.timeIntervalSince1970 * 1000) } }
            changed = .success(next)
        } else {
            changed = await result { try await self.ask(self.key?.request("PATCH", "links/" + link.id, body: change.body(now: Date()))) }
        }
        switch changed {
        case .success(var next):
            // Only the list counts the answers.
            next.answers = next.answers ?? links?.first { $0.id == next.id }?.answers
            next.fresh = next.fresh ?? links?.first { $0.id == next.id }?.fresh
            if let index = links?.firstIndex(where: { $0.id == next.id }) { links?[index] = next }; return nil
        case .failure(let why): return why
        }
    }

    func remove(_ link: PocketDriveLink) async -> DriveTrouble? {
        struct Gone: Decodable, Sendable { var id: String }
        if !PocketDemo.isOn {
            let gone: Result<Gone, DriveTrouble> = await result { try await self.ask(self.key?.request("DELETE", "links/" + link.id)) }
            if case .failure(let why) = gone { return why }
        }
        links?.removeAll { $0.id == link.id }
        return nil
    }

    // MARK: Answers

    /// What people sent back, newest first. What is read here stops being new.
    func answers(_ link: PocketDriveLink) async -> Result<[PocketDriveAnswer], DriveTrouble> {
        struct Answers: Decodable, Sendable { var reviews: [PocketDriveAnswer] }
        struct Read: Decodable, Sendable { var id: String }
        if PocketDemo.isOn { return .success(PocketDemo.driveAnswers) }
        let all: Result<Answers, DriveTrouble> = await result { try await self.ask(self.key?.request("GET", "reviews/" + link.id)) }
        guard case .success(let box) = all else { if case .failure(let why) = all { return .failure(why) }; return .success([]) }
        if let last = box.reviews.map(\.at).max(), box.reviews.contains(where: { $0.seen == 0 }) {
            let read: Result<Read, DriveTrouble> = await result { try await self.ask(self.key?.request("PATCH", "reviews/" + link.id, body: Data("{\"seen\":\(last)}".utf8))) }
            if case .success = read, let index = links?.firstIndex(where: { $0.id == link.id }) { links?[index].fresh = 0; links?[index].answers = box.reviews.count }
        }
        return .success(box.reviews)
    }

    // MARK: Asking

    private func ask<Answer: Decodable & Sendable>(_ request: URLRequest?) async throws -> Answer {
        guard let request else { throw DriveTrouble.refused }
        let (data, response) = try await session.data(for: request)
        try Self.check(response)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw DriveTrouble.server }
        return answer
    }

    private nonisolated static func check(_ response: URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200...299: return
        case 401: throw DriveTrouble.refused
        case 404: throw DriveTrouble.gone
        case 503: throw DriveTrouble.signIn
        default: throw DriveTrouble.server
        }
    }

    private static func trouble(_ error: any Error) -> DriveTrouble { error as? DriveTrouble ?? (error is URLError ? .offline : .server) }

    private func result<Value: Sendable>(_ work: () async throws -> Value) async -> Result<Value, DriveTrouble> {
        do { return .success(try await work()) } catch { return .failure(Self.trouble(error)) }
    }
}

/// How far a download has come.
private final class DownloadWatch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let tell: @Sendable (Double) -> Void
    /// Set once, before the task runs.
    private var watch: NSKeyValueObservation?
    init(_ tell: @escaping @Sendable (Double) -> Void) { self.tell = tell }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.progress.observe(\.fractionCompleted) { [tell] progress, _ in tell(progress.fractionCompleted) }
    }
}

/// The key, on this iPhone only and only while it's unlocked.
private enum DriveKeychain {
    private static var place: [String: Any] { [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "id.satuvisual.zenith.pocket.drive",
                                               kSecAttrAccount as String: "key"] }

    static func load() -> PocketDriveKey? {
        var item: CFTypeRef?
        let ask = place.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(ask as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(PocketDriveKey.self, from: data)
    }
    static func save(_ key: PocketDriveKey) -> Bool {
        guard let data = try? JSONEncoder().encode(key) else { return false }
        delete()
        return SecItemAdd(place.merging([kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    static func delete() { SecItemDelete(place as CFDictionary) }
}
