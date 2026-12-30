// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Observation
import PocketKit
import UIKit

/// Pages put aside from the share sheet, looked up once: the title, a
/// picture, and how long they take to read.
@MainActor
@Observable
final class LaterStore {
    static let shared = LaterStore()

    private(set) var items: [PocketLater] = []
    @ObservationIgnored private var looking: Set<String> = []
    @ObservationIgnored private var pictures: [String: UIImage] = [:]

    private static var url: URL { URL.applicationSupportDirectory.appending(path: "later.json") }
    /// Read ones stay a week, crossed off.
    private static let kept: TimeInterval = 7 * 86_400

    private init() {
        if PocketDemo.isOn { items = PocketDemo.later(now: Date()); return }
        if let data = try? Data(contentsOf: Self.url) { items = (try? JSONDecoder().decode([PocketLater].self, from: data)) ?? [] }
    }

    /// Takes in what the share sheet left, and looks up what isn't yet.
    func look() {
        guard !PocketDemo.isOn else { return }
        for item in LaterInbox.empty() { put(item) }
        let old = items.filter { $0.done.map { Date().timeIntervalSince($0) > Self.kept } ?? false }
        old.forEach(remove)
        for item in items where !item.looked && item.done == nil { Task { await lookUp(item.id) } }
    }

    @discardableResult
    func add(_ url: URL) -> Bool {
        guard PocketLaterReader.isPage(url) else { return false }
        put(PocketLater(url: url.absoluteString, saved: Date()))
        look()
        return true
    }

    /// The same page again moves up instead of standing there twice.
    private func put(_ item: PocketLater) {
        if let at = items.firstIndex(where: { $0.url == item.url }) { items[at].saved = item.saved; items[at].done = nil } else { items.append(item) }
        save()
    }

    func toggle(_ item: PocketLater) {
        guard let at = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[at].done = items[at].done == nil ? Date() : nil
        save()
    }

    func remove(_ item: PocketLater) {
        items.removeAll { $0.id == item.id }
        pictures[item.id] = nil
        try? FileManager.default.removeItem(at: Self.file(item.id))
        save()
    }

    func picture(_ item: PocketLater) async -> UIImage? {
        if let picture = pictures[item.id] { return picture }
        if PocketDemo.isOn { return PocketDemo.laterPicture(item) }
        guard let picture = await UIImage(contentsOfFile: Self.file(item.id).path)?.byPreparingForDisplay() else { return nil }
        pictures[item.id] = picture
        return picture
    }

    private func save() {
        guard !PocketDemo.isOn, let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Looking a page up

    private static func file(_ id: String) -> URL { URL.applicationSupportDirectory.appending(path: "later-\(id).jpg") }

    private func lookUp(_ id: String) async {
        guard !looking.contains(id), let item = items.first(where: { $0.id == id }), let url = URL(string: item.url) else { return }
        looking.insert(id)
        defer { looking.remove(id) }
        guard let page = await Self.page(url) else { return }
        var picture: Data?
        if let image = page.image.flatMap(URL.init(string:)) { picture = await Self.shrunk(image) }
        guard let at = items.firstIndex(where: { $0.id == id }) else { return }
        if let picture { try? picture.write(to: Self.file(id), options: .atomic) }
        if let title = page.title { items[at].title = title }
        if let site = page.site { items[at].site = site }
        items[at].minutes = page.minutes
        items[at].image = picture == nil ? nil : page.image
        items[at].looked = true
        save()
    }

    /// The first two megabytes of a page are plenty.
    nonisolated private static func page(_ url: URL) async -> PocketLaterReader.Page? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (bytes, response) = try? await session.bytes(for: request), (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? false else { return nil }
        guard response.mimeType?.contains("html") ?? true else { return PocketLaterReader.Page() }
        var data = Data()
        do { for try await byte in bytes { data.append(byte); if data.count > 2_000_000 { break } } } catch { if data.count < 2000 { return nil } }
        return PocketLaterReader.read(String(decoding: data, as: UTF8.self), at: response.url ?? url)
    }

    nonisolated private static func shrunk(_ url: URL) async -> Data? {
        guard let (data, _) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 15)), data.count < 12_000_000, let image = UIImage(data: data), image.size.width > 80 else { return nil }
        let size = CGSize(width: 900, height: 900 * image.size.height / image.size.width)
        return await image.byPreparingThumbnail(ofSize: image.size.width > 900 ? size : image.size)?.jpegData(compressionQuality: 0.8)
    }

    /// No cookies: the page doesn't learn who put it aside.
    nonisolated private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()
}
