// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// What lets this iPhone open Drive: the address of Zenith Files and its
/// key, both from the code the Mac shows. Google's own sign-in stays there.
public struct PocketDriveKey: Codable, Hashable, Sendable {
    public var host: String
    public var key: String

    /// `zenith-files://connect?host=…&key=…`. Only a plain host name and a
    /// long key made of URL-safe letters pass.
    public init?(code: String) {
        guard let parts = URLComponents(string: code), parts.scheme == "zenith-files", parts.host == "connect" else { return nil }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        let plain = Set("abcdefghijklmnopqrstuvwxyz0123456789.-"), safe = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard let host = value("host"), host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."), host.count <= 253, host.allSatisfy(plain.contains),
              let key = value("key"), (32...128).contains(key.count), key.allSatisfy(safe.contains) else { return nil }
        self.host = host; self.key = key
    }

    public func request(_ method: String = "GET", _ path: String, query: [String: String] = [:], body: Data? = nil) -> URLRequest? {
        var parts = URLComponents()
        parts.scheme = "https"; parts.host = host; parts.path = "/desk/" + path
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }
}

/// A file or folder in Drive.
public struct PocketDriveItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var folder: Bool
    /// The type in capitals: JPG, PDF, SHEET, FOLDER.
    public var kind: String
    public var size: Int64
    /// Whether there is a picture of it.
    public var look: Bool
    public var at: String?
    /// Width over height, for pictures and films.
    public var ratio: Double?

    public init(id: String, name: String, folder: Bool = false, kind: String, size: Int64 = 0, look: Bool = false, at: String? = nil, ratio: Double? = nil) {
        self.id = id; self.name = name; self.folder = folder; self.kind = kind; self.size = size; self.look = look; self.at = at; self.ratio = ratio
    }
    /// When it last changed.
    public var changed: Date? {
        at.flatMap { text in
            (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
        }
    }
}

public struct PocketDriveFolder: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var files: [PocketDriveItem]
    public init(id: String, name: String, files: [PocketDriveItem]) { self.id = id; self.name = name; self.files = files }
}

public struct PocketDriveSpace: Codable, Hashable, Sendable {
    /// 0 when the account has no limit.
    public var limit: Int64
    public var used: Int64
    public init(limit: Int64, used: Int64) { self.limit = limit; self.used = used }
}

/// A link that opens one folder, with what is inside it, or one file.
public struct PocketDriveLink: Codable, Hashable, Sendable, Identifiable {
    public enum Look: String, Codable, CaseIterable, Sendable { case grid, stack, list }

    public var id: String
    public var title: String
    public var root: String
    public var folder: Int
    public var view: Look
    /// Milliseconds since 1970, as the server keeps them.
    public var made: Int64
    public var until: Int64?
    public var shut: Int
    /// 1 when people are asked to pick and to mark what feels off.
    public var review: Int?
    /// How many they may pick; 0 or nothing for as many as they like.
    public var most: Int?
    /// How many people answered, and how many of those are new. Only the list of links says.
    public var answers: Int?
    public var fresh: Int?

    public init(id: String, title: String, root: String, folder: Int = 1, view: Look = .grid, made: Int64, until: Int64?, shut: Int = 0,
                review: Int? = nil, most: Int? = nil, answers: Int? = nil, fresh: Int? = nil) {
        self.id = id; self.title = title; self.root = root; self.folder = folder; self.view = view; self.made = made; self.until = until; self.shut = shut
        self.review = review; self.most = most; self.answers = answers; self.fresh = fresh
    }
    public var asks: Bool { review == 1 }
    public var closes: Date? { until.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    public func isOpen(now: Date) -> Bool { shut == 0 && (closes.map { $0 > now } ?? true) }
}

/// What one person sent back: the ones they picked, and spots that feel off.
public struct PocketDriveAnswer: Codable, Hashable, Sendable, Identifiable {
    public struct Pick: Codable, Hashable, Sendable {
        /// The file, and its name when they answered.
        public var f: String, n: String
        public init(f: String, n: String) { self.f = f; self.n = n }
    }
    public struct Note: Codable, Hashable, Sendable {
        /// Where on the picture, in percent from the top left.
        public var f: String, n: String, x: Double, y: Double, t: String
        public init(f: String, n: String, x: Double, y: Double, t: String) { self.f = f; self.n = n; self.x = x; self.y = y; self.t = t }
    }
    /// One picture with everything marked on it.
    public struct Marked: Hashable, Sendable, Identifiable {
        public var id: String, name: String, notes: [Note]
    }
    public var id: String
    public var by: String
    public var at: Int64
    public var seen: Int
    public var picks: [Pick]
    public var notes: [Note]
    public init(id: String, by: String, at: Int64, seen: Int = 0, picks: [Pick], notes: [Note]) {
        self.id = id; self.by = by; self.at = at; self.seen = seen; self.picks = picks; self.notes = notes
    }
    public var sent: Date { Date(timeIntervalSince1970: Double(at) / 1000) }
    /// Picture by picture, in the order they were marked.
    public var marked: [Marked] {
        var all: [Marked] = []
        for note in notes {
            if let index = all.firstIndex(where: { $0.id == note.f }) { all[index].notes.append(note) }
            else { all.append(.init(id: note.f, name: PocketDrivePresentation.title(.init(id: note.f, name: note.n, kind: "")), notes: [note])) }
        }
        return all
    }
}

/// How long a link stays open.
public enum PocketDriveLife: Hashable, Sendable {
    case days(Int), date(Date), always

    /// A day picked by hand counts to its very end.
    public func closes(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .days(let count): now.addingTimeInterval(Double(count) * 86_400)
        case .date(let day): calendar.dateInterval(of: .day, for: day)?.end.addingTimeInterval(-1) ?? day
        case .always: nil
        }
    }
}

/// What is sent to make a link or change one. Only the parts named change;
/// a link with no end is said out loud, as null.
public struct PocketDriveChange: Sendable {
    public var root: String?
    public var title: String?
    public var view: PocketDriveLink.Look?
    public var life: PocketDriveLife?
    public var shut: Bool?
    public var review: Bool?
    public var most: Int?
    public init(root: String? = nil, title: String? = nil, view: PocketDriveLink.Look? = nil, life: PocketDriveLife? = nil, shut: Bool? = nil,
                review: Bool? = nil, most: Int? = nil) {
        self.root = root; self.title = title; self.view = view; self.life = life; self.shut = shut; self.review = review; self.most = most
    }
    public func body(now: Date, calendar: Calendar = .current) -> Data? {
        var all: [String: Any] = [:]
        if let root { all["root"] = root }
        if let title { all["title"] = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }
        if let view { all["view"] = view.rawValue }
        if let shut { all["shut"] = shut }
        if let review { all["review"] = review }
        if let most { all["most"] = min(20, max(0, most)) }
        if let life { all["until"] = life.closes(from: now, calendar: calendar).map { Int64($0.timeIntervalSince1970 * 1000) as Any } ?? NSNull() }
        return try? JSONSerialization.data(withJSONObject: all, options: .sortedKeys)
    }
}

/// What a folder shows as one thing: a file, or the front and back of one card.
public struct PocketDriveCard: Hashable, Sendable, Identifiable {
    public var name: String
    public var front: PocketDriveItem
    public var back: PocketDriveItem?
    public var id: String { front.id }

    private static func side(_ item: PocketDriveItem) -> (base: String, front: Bool)? {
        guard !item.folder, item.look else { return nil }
        let title = PocketDrivePresentation.title(item)
        guard let found = title.firstMatch(of: #/^(.*?)[\s_\-]+(depan|front|belakang|back)$/#.ignoresCase()) else { return nil }
        return (String(found.1), ["depan", "front"].contains(found.2.lowercased()))
    }

    /// Files named "… depan" and "… belakang" (or front and back) become one
    /// card, where the first of them was. The page people open does the same.
    public static func all(_ items: [PocketDriveItem]) -> [PocketDriveCard] {
        var fronts: [String: PocketDriveItem] = [:], backs: [String: PocketDriveItem] = [:]
        func key(_ base: String, _ item: PocketDriveItem) -> String { base.lowercased() + "/" + item.kind }
        for item in items {
            guard let side = side(item) else { continue }
            let key = key(side.base, item)
            if side.front { if fronts[key] == nil { fronts[key] = item } } else if backs[key] == nil { backs[key] = item }
        }
        var cards: [PocketDriveCard] = [], placed: Set<String> = []
        for item in items {
            if let side = side(item) {
                let key = key(side.base, item)
                if let front = fronts[key], let back = backs[key], item == front || item == back {
                    guard placed.insert(key).inserted, let base = Self.side(front)?.base else { continue }
                    cards.append(.init(name: base == base.lowercased() ? base.capitalized : base, front: front, back: back))
                    continue
                }
            }
            cards.append(.init(name: PocketDrivePresentation.title(item), front: item))
        }
        return cards
    }

    /// One shape for them all: the middle one of the pictures, kept within reason.
    public static func shape(_ cards: [PocketDriveCard]) -> Double? {
        let all = cards.compactMap { $0.front.look && !$0.front.folder ? $0.front.ratio : nil }.filter { $0 > 0 }.sorted()
        return all.isEmpty ? nil : min(1.5, max(0.6, all[all.count / 2]))
    }
}

public enum PocketDrivePresentation {
    /// What's in a folder, in words.
    public static func inside(_ cards: [PocketDriveCard]) -> String {
        func many(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }
        let folders = cards.filter(\.front.folder).count, pairs = cards.filter { $0.back != nil }.count, rest = cards.count - folders - pairs
        let parts = [folders > 0 ? many(folders, "folder") : nil, pairs > 0 ? many(pairs, "card") + " with a front and back" : nil,
                     rest > 0 ? many(rest, pairs > 0 ? "more file" : "file") : nil].compactMap { $0 }
        return parts.isEmpty ? "Nothing in it yet" : parts.joined(separator: " and ")
    }
    /// Room counted as Google counts it (1 TB = 1024 GB), so both say the same.
    static func room(_ bytes: Int64) -> String {
        let giga = Double(max(0, bytes)) / 1_073_741_824
        return giga >= 1000 ? String(format: "%.1f TB", giga / 1024) : giga >= 10 ? String(format: "%.0f GB", giga) : String(format: "%.1f GB", giga)
    }
    public static func sentence(_ space: PocketDriveSpace?) -> PocketSentence {
        guard let space else { return PocketSentence(lead: "Your ", value: "Drive", after: ".", rest: "Counting what's in it.", tone: .plain) }
        guard space.limit > 0 else { return PocketSentence(lead: "", value: room(space.used), after: " in Drive.", rest: "", tone: .plain) }
        let left = space.limit - space.used
        return PocketSentence(lead: "", value: room(left) + " free", after: ".", rest: "\(room(space.used)) of your Google Drive is in use.",
                              tone: Double(left) < Double(space.limit) * 0.05 ? .attention : .plain)
    }
    public static func size(_ bytes: Int64) -> String {
        switch bytes {
        case ..<1: ""
        case ..<1_000_000: "\(max(1, Int((Double(bytes) / 1000).rounded()))) KB"
        case ..<10_000_000: String(format: "%.1f MB", Double(bytes) / 1_000_000)
        case ..<1_000_000_000: String(format: "%.0f MB", Double(bytes) / 1_000_000)
        default: String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
        }
    }
    public static func meta(_ item: PocketDriveItem) -> String {
        item.folder ? "Folder" : [item.kind, size(item.size)].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    /// The name without its ending; the type is said beside it.
    public static func title(_ item: PocketDriveItem) -> String {
        guard !item.folder, let dot = item.name.lastIndex(of: "."), dot != item.name.startIndex,
              (1...8).contains(item.name.distance(from: dot, to: item.name.endIndex) - 1), !item.name[dot...].contains(" ") else { return item.name }
        return String(item.name[..<dot])
    }
    public static func symbol(_ item: PocketDriveItem) -> String {
        if item.folder { return "folder.fill" }
        switch item.kind {
        case "MP4", "MOV", "MKV", "WEBM", "AVI": return "film.fill"
        case "PDF": return "doc.richtext.fill"
        case "ZIP", "RAR", "7Z": return "doc.zipper"
        case "MP3", "WAV", "M4A", "FLAC": return "waveform"
        case "DOC", "DOCX", "TXT", "MD": return "doc.text.fill"
        case "SHEET", "XLS", "XLSX", "CSV": return "tablecells.fill"
        case "SLIDES", "PPT", "PPTX": return "rectangle.on.rectangle.fill"
        default: return item.look ? "photo.fill" : "doc.fill"
        }
    }
    public static func line(_ link: PocketDriveLink, now: Date, calendar: Calendar = .current) -> String {
        if link.shut != 0 { return "Closed" }
        guard let end = link.closes else { return "Open, no end date" }
        if end <= now { return "Closed by itself" }
        let hours = Int(end.timeIntervalSince(now) / 3600)
        if hours < 1 { return "Closes within the hour" }
        if hours < 24 { return hours == 1 ? "Closes in 1 hour" : "Closes in \(hours) hours" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: end)).day ?? 0
        return days == 1 ? "Closes tomorrow" : "Closes in \(days) days"
    }
    /// The row of a link: answers first, since that's what one looks for.
    public static func row(_ link: PocketDriveLink, now: Date, calendar: Calendar = .current) -> String {
        let end = line(link, now: now, calendar: calendar)
        guard link.asks || (link.answers ?? 0) > 0 else { return end }
        let all = link.answers ?? 0, new = link.fresh ?? 0
        let said = new > 0 ? "\(new) new answer\(new == 1 ? "" : "s")" : all == 0 ? "No answer yet" : "\(all) answer\(all == 1 ? "" : "s")"
        return said + ". " + end
    }
    /// "Dita picked 2 of 3."
    public static func said(_ answer: PocketDriveAnswer, most: Int?) -> String {
        let who = answer.by.isEmpty ? "Someone" : answer.by, count = answer.picks.count
        guard count > 0 else { return who + " left \(answer.notes.count) note\(answer.notes.count == 1 ? "" : "s")." }
        if let most, most > 1 { return who + " picked \(count) of \(max(most, count))." }
        return who + (count == 1 ? " picked one." : " picked \(count).")
    }
    public static func caption(linked: Bool, open: Int?, fresh: Int = 0) -> String {
        guard linked else { return "connect it once" }
        if fresh > 0 { return fresh == 1 ? "1 new answer" : "\(fresh) new answers" }
        guard let open else { return "all of Google Drive" }
        return open == 0 ? "nothing shared" : open == 1 ? "1 link open" : "\(open) links open"
    }
}
