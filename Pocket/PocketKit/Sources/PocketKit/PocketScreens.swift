// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: Screens. What each screenshot is, from the words read off it on
// the iPhone. Nothing here ever leaves it.

/// One line of words, and where it is: thousandths of the picture, from the top left.
public struct PocketScreenLine: Codable, Hashable, Sendable {
    public var text: String
    public var x: Int, y: Int, w: Int, h: Int
    public init(_ text: String, x: Int = 0, y: Int = 0, w: Int = 0, h: Int = 0) { self.text = text; self.x = x; self.y = y; self.w = w; self.h = h }
}

public struct PocketScreen: Codable, Hashable, Sendable, Identifiable {
    /// In the order the page shows them.
    public enum Kind: String, Codable, CaseIterable, Sendable { case buy, pay, map, code, chat, web, other }
    public enum Act: Codable, Hashable, Sendable {
        case find(String), celengan(String), map(String), copy(String), password(String), remind(String, Date), open(String), mac
    }

    /// The photo library's name for it.
    public var id: String
    public var taken: Date
    public var lines: [PocketScreenLine]
    public var kind: Kind
    /// What it says, in one line.
    public var title: String
    public var act: Act
    /// A day it talks about.
    public var plan: Date?
    /// An error rather than something to keep, like a password.
    public var failed = false
    /// Kept while looking through: it won't come up again.
    public var kept = false

    public init(id: String, taken: Date, lines: [PocketScreenLine], calendar: Calendar = .current) {
        self.id = id; self.taken = taken; self.lines = lines
        let found = PocketScreensReader.read(lines, taken: taken, calendar: calendar)
        kind = found.kind; title = found.title; act = found.act; plan = found.plan; failed = found.failed
    }

    public var text: String { lines.map(\.text).joined(separator: "\n") }
}

public enum PocketScreensReader {
    struct Found { var kind: PocketScreen.Kind, title: String, act: PocketScreen.Act, plan: Date? = nil, failed = false }

    static func read(_ all: [PocketScreenLine], taken: Date, calendar: Calendar) -> Found {
        // The clock and the battery say nothing about it.
        let lines = all.filter { !($0.y + $0.h < 45 && $0.h > 0) && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let low = lines.map { $0.text.lowercased() }, whole = low.joined(separator: "\n")
        guard !lines.isEmpty else { return Found(kind: .other, title: "A picture without words", act: .mac) }
        func has(_ words: [String]) -> Bool { words.contains { whole.contains($0) } }

        if has(paid), let amount = amounts(lines).first {
            let whom = after(["ke", "penerima", "nama penerima", "tujuan", "kepada", "merchant", "to", "recipient", "transfer ke", "bayar ke", "nama tujuan"], lines)
            let title = whom.map { "\(amount) to \($0)" } ?? "\(amount) paid"
            return Found(kind: .pay, title: title, act: .celengan([whom, String(amount.dropFirst(2))].compactMap { $0 }.joined(separator: " ")))
        }
        if has(shop), let price = amounts(lines).first {
            let name = product(lines) ?? "Something"
            return Found(kind: .buy, title: "\(name) for \(price)", act: .find(name))
        }
        if let password = after(["password", "kata sandi", "sandi", "wi-fi password", "wifi password", "pass"], lines), has(["wi-fi", "wifi", "network", "jaringan", "ssid"]) {
            let name = after(["network", "jaringan", "nama", "ssid", "nama wi-fi", "nama jaringan"], lines)
            return Found(kind: .code, title: name.map { "The Wi-Fi at \($0)" } ?? "A Wi-Fi password", act: .password(password))
        }
        let signs = lines.count { line in codeSigns.contains { line.text.contains($0) } }
        let marked = lines.count { $0.text.contains("/") || $0.text.contains(":") }
        if let error = zip(low, lines).first(where: { pair in errors.contains { pair.0.contains($0) } })?.1.text, signs >= 1 || marked >= 3 {
            return Found(kind: .code, title: short(error), act: .copy(error), failed: true)
        }
        if signs >= 4 { return Found(kind: .code, title: short(biggest(lines)?.text ?? "Code"), act: .copy(lines.map(\.text).joined(separator: "\n"))) }

        let street = lines.firstIndex { isStreet($0.text) }
        if has(maps), street != nil || has(["google maps", "km", "directions", "petunjuk arah", "rute"]) {
            let name = street.flatMap { index in lines[..<index].last { $0.text.count > 2 && !isNumbers($0.text) }?.text } ?? biggest(lines)?.text
            let address = street.map { lines[$0].text }
            let title = [name, address.map { String($0.split(separator: ",").first ?? "") }].compactMap { $0 }.joined(separator: ", ")
            return Found(kind: .map, title: short(title), act: .map([name, address].compactMap { $0 }.joined(separator: ", ")))
        }
        let times = lines.count { $0.text.contains(#/(^|\s)([01]?\d|2[0-3])[.:][0-5]\d(\s?[AaPp][Mm])?\s*[✓✔/]*$/#) }
        if has(chats) || times >= 4 {
            let who = lines.first { $0.y < 160 && $0.text.count > 1 && !isNumbers($0.text) }?.text
            if let street { return Found(kind: .chat, title: short(lines[street].text), act: .map(lines[street].text)) }
            for line in lines {
                if let day = day(in: line.text, from: taken, calendar: calendar) { return Found(kind: .chat, title: short(line.text), act: .remind(line.text, day), plan: day) }
            }
            return Found(kind: .chat, title: who.map { "A chat with \(short($0))" } ?? "A chat", act: .copy(lines.map(\.text).joined(separator: "\n")))
        }
        // A browser names its page at the top or the bottom.
        if let host = lines.filter({ $0.y < 130 || $0.y > 850 }).compactMap({ address($0.text) }).first {
            return Found(kind: .web, title: short(biggest(lines.filter { $0.y >= 60 && address($0.text) == nil })?.text ?? host), act: .open("https://" + host))
        }
        return Found(kind: .other, title: short(biggest(lines)?.text ?? lines[0].text), act: .mac)
    }

    static let paid = ["transfer berhasil", "transaksi berhasil", "pembayaran berhasil", "berhasil dikirim", "bukti transfer", "bukti transaksi", "bukti pembayaran", "top up berhasil", "top-up berhasil",
                       "transfer successful", "transaction successful", "payment successful", "payment success", "transfer success", "m-transfer", "sent successfully"]
    static let shop = ["beli sekarang", "beli langsung", "+ keranjang", "tambah ke keranjang", "masukkan keranjang", "buy now", "add to cart", "add to bag", "gratis ongkir", "terjual", "chat penjual", "voucher toko"]
    static let maps = ["directions", "petunjuk arah", "rute", "google maps", "open until", "open 24 hours", "buka 24 jam", "buka sampai", "buka ⋅", "buka ·", "opens at", "closes at", "tutup pukul", "tutup ⋅", "tutup ·"]
    static let chats = ["ketik pesan", "type a message", "imessage", "text message", "last seen", "terakhir dilihat", "is typing", "mengetik", "messages and calls are end-to-end", "pesan dan panggilan"]
    static let errors = ["error", "fatal:", "exception", "traceback", "rejected", "failed", "command not found", "undefined is not", "permission denied", "panic:"]
    static let codeSigns = ["$ ", "=> ", "();", "{", "}", "</", "/>", "git ", "npm ", "func ", "const ", "import ", "return ", "==", "~/", "--", ".swift", ".ts", ".js", ".py"]

    /// "Rp38.000", biggest print first: the total rather than a fee.
    static func amounts(_ lines: [PocketScreenLine]) -> [String] {
        lines.compactMap { line -> (String, Int)? in
            guard let match = line.text.firstMatch(of: #/(?i)(?:rp|idr)\.?\s?(\d{1,3}(?:[.,]\d{3})+|\d{3,})/#) else { return nil }
            let digits = match.1.filter(\.isNumber)
            guard let value = Int(digits), value > 0 else { return nil }
            return ("Rp" + dots(value), line.h)
        }
        .enumerated().sorted { ($0.element.1, -$0.offset) > ($1.element.1, -$1.offset) }.map(\.element.0)
    }

    /// 38000 as "38.000".
    static func dots(_ value: Int) -> String {
        var text = "", digits = String(value)
        while digits.count > 3 { text = "." + digits.suffix(3) + text; digits.removeLast(3) }
        return digits + text
    }

    /// What stands next to a label, or below it.
    static func after(_ labels: [String], _ lines: [PocketScreenLine]) -> String? {
        for label in labels {
            for (index, line) in lines.enumerated() {
                let text = line.text.trimmingCharacters(in: .whitespaces), low = text.lowercased()
                if low == label || low == label + ":" {
                    let level = lines.first { $0 != line && $0.x > line.x && line.h > 0 && abs($0.y - line.y) < max(8, line.h) }
                    if let next = level ?? (index + 1 < lines.count ? lines[index + 1] : nil) { return clean(next.text) }
                }
                if low.hasPrefix(label + ": ") { return clean(String(text.dropFirst(label.count + 2))) }
            }
        }
        return nil
    }

    /// The first words long enough to name a thing, that aren't a price or a button.
    static func product(_ lines: [PocketScreenLine]) -> String? {
        let price = lines.firstIndex { !amounts([$0]).isEmpty } ?? 0
        let order = Array(lines[price...].dropFirst()) + lines[..<price].reversed()
        return order.first { line in
            let low = line.text.lowercased()
            return line.text.count >= 8 && line.text.contains(" ") && amounts([line]).isEmpty && !shop.contains { low.contains($0) } && !low.contains("%") && !low.hasPrefix("cari")
        }.map { short($0.text) }
    }

    static func biggest(_ lines: [PocketScreenLine]) -> PocketScreenLine? {
        lines.filter { $0.text.count > 2 && !isNumbers($0.text) }.enumerated().max { ($0.element.h, -$0.offset) < ($1.element.h, -$1.offset) }?.element
    }

    static func isNumbers(_ text: String) -> Bool { !text.contains(where: \.isLetter) }
    static func isStreet(_ text: String) -> Bool { text.contains(#/(?i)(^|[\s,])(jalan|jl\.?|jln\.?|gang|gg\.)\s+\p{L}/#) }

    /// "zenith.p441z.my.id" out of a browser's bar.
    static func address(_ text: String) -> String? {
        let low = text.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard let match = low.wholeMatch(of: #/(?:https?:\/\/)?((?:[a-z0-9-]+\.)+(?:com|id|net|org|io|dev|app|co|me|ai|tv|gov|edu|xyz|site|store|shop|page))(?:\/\S*)?/#) else { return nil }
        return String(match.1)
    }

    static func clean(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(60))
    }

    static func short(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 64 else { return text }
        let cut = text.prefix(64)
        return String(cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)])
    }

    /// The day a sentence means, said on `from`: "Tuesday at 10", "besok jam 9". Nine in the morning unless it says.
    static func day(in text: String, from: Date, calendar: Calendar) -> Date? {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != ":" }.map(String.init)
        let days = [["minggu", "sunday"], ["senin", "monday"], ["selasa", "tuesday"], ["rabu", "wednesday"], ["kamis", "thursday"], ["jumat", "friday"], ["sabtu", "saturday"]]
        var ahead: Int?
        if words.contains("besok") || words.contains("tomorrow") { ahead = 1 } else if words.contains("lusa") { ahead = 2 } else {
            for (index, names) in days.enumerated() {
                guard let at = words.firstIndex(where: names.contains) else { continue }
                // "minggu depan" is next week, "2 minggu" a while: no day in either.
                if names[0] == "minggu", (at + 1 < words.count && ["depan", "lalu", "ini"].contains(words[at + 1])) || (at > 0 && Int(words[at - 1]) != nil) { continue }
                let gap = (index + 1 - calendar.component(.weekday, from: from) + 7) % 7
                ahead = gap == 0 ? 7 : gap
                break
            }
        }
        guard let ahead, let day = calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: from)) else { return nil }
        var hour = 9, minute = 0
        if let match = text.lowercased().firstMatch(of: #/(?:jam|pukul|at)\s+(\d{1,2})(?:[.:](\d{2}))?\s*(pm|sore|malam)?/#), let said = Int(match.1), said < 24 {
            hour = said + (match.3 != nil && said < 12 ? 12 : 0); minute = match.2.flatMap { Int($0) } ?? 0
        }
        return calendar.date(bySettingHour: hour, minute: min(59, minute), second: 0, of: day)
    }
}

public enum PocketScreensPresentation {
    public static func name(_ kind: PocketScreen.Kind) -> String {
        switch kind { case .buy: "To buy"; case .pay: "Transfers"; case .map: "Places"; case .code: "Code"; case .chat: "Chats"; case .web: "Pages"; case .other: "The rest" }
    }

    public static func count(_ number: Int, _ thing: String = "screenshot") -> String { "\(number) \(thing)\(number == 1 ? "" : "s")" }

    /// Why it can go, or nil while it may still matter.
    public static func old(_ screen: PocketScreen, now: Date) -> String? {
        guard !screen.kept else { return nil }
        let days = Int(now.timeIntervalSince(screen.taken) / 86_400)
        if let plan = screen.plan { return now.timeIntervalSince(plan) > 86_400 ? "That day has passed" : nil }
        switch screen.kind {
        case .pay: return days >= 42 ? "Paid \(ago(days))" : nil
        case .code: return screen.failed && days >= 30 ? "An error from \(ago(days))" : nil
        case .chat: return days >= 60 ? "A chat from \(ago(days))" : nil
        case .buy: return days >= 90 ? "Found \(ago(days))" : nil
        case .web, .other: return days >= 120 ? "From \(ago(days))" : nil
        case .map: return nil
        }
    }

    static func ago(_ days: Int) -> String {
        days < 60 ? "\(days / 7) weeks ago" : days < 365 ? "\(days / 30) months ago" : days < 730 ? "a year ago" : "\(days / 365) years ago"
    }

    public static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return "\(days) days ago"
        case 7..<14: return "1 week ago"
        case 14..<28: return "\(days / 7) weeks ago"
        default:
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_GB"); format.calendar = calendar; format.timeZone = calendar.timeZone
            format.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "d MMMM" : "d MMMM yyyy"
            return format.string(from: date)
        }
    }

    public static func hero(_ screens: [PocketScreen], total: Int, now: Date) -> (String, String) {
        guard total > 0 else { return ("No screenshots.", "The next one you take shows up here.") }
        let title = count(total) + "."
        // Still at it: what's old isn't known yet.
        if screens.count < total { return (title, screens.isEmpty ? "Reading what they say." : "Read \(screens.count) so far.") }
        let old = screens.count { self.old($0, now: now) != nil }
        return (title, old == 0 ? "All of them are worth keeping." : old == 1 ? "1 is done with." : "\(old) are done with.")
    }

    /// "7 old receipts, errors, and plans"
    public static func pile(_ screens: [PocketScreen]) -> String {
        // Chats that only spoke of a day are plans.
        let plans = screens.filter { $0.kind == .chat }.allSatisfy { $0.plan != nil }
        let names: [(PocketScreen.Kind, String, String)] = [(.pay, "receipt", "receipts"), (.code, "error", "errors"), (.chat, plans ? "plan" : "chat", plans ? "plans" : "chats"), (.buy, "find", "finds"), (.web, "page", "pages")]
        guard screens.count > 1 else { return "1 old " + (names.first { $0.0 == screens.first?.kind }?.1 ?? "screenshot") }
        let there = names.filter { name in screens.contains { $0.kind == name.0 } }.map(\.2) + (screens.contains { $0.kind == .other } ? ["others"] : [])
        guard there != ["others"] else { return "\(screens.count) old screenshots" }
        let list = there.count > 3 ? there.prefix(2) + ["more"] : there[...]
        return "\(screens.count) old " + (list.count == 1 ? list[0] : list.count == 2 ? list.joined(separator: " and ") : list.dropLast().joined(separator: ", ") + ", and " + (list.last ?? ""))
    }

    /// The boxes of a word in a screenshot. A line knows only its own place, so
    /// a word's comes from how far along it stands.
    public static func marks(_ word: String, in screen: PocketScreen) -> [PocketScreenLine] {
        let word = word.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return [] }
        return screen.lines.compactMap { line in
            guard let range = line.text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]), !line.text.isEmpty else { return nil }
            let from = Double(line.text.distance(from: line.text.startIndex, to: range.lowerBound)) / Double(line.text.count)
            let part = Double(line.text.distance(from: range.lowerBound, to: range.upperBound)) / Double(line.text.count)
            return PocketScreenLine(String(line.text[range]), x: line.x + Int(from * Double(line.w)), y: line.y, w: Int((part * Double(line.w)).rounded(.up)), h: line.h)
        }
    }

    /// The button's words and what is said once it's done.
    public static func action(_ act: PocketScreen.Act) -> (title: String, symbol: String, done: String?) {
        switch act {
        case .find: ("Find it online", "arrow.up.right", nil)
        case .celengan: ("Add to Celengan", "square.and.pencil", nil)
        case .map: ("Open in Maps", "mappin", nil)
        case .copy: ("Copy it", "doc.on.doc", "Copied")
        case .password: ("Copy password", "doc.on.doc", "Password copied")
        case .remind: ("Remind me", "clock", "In Reminders")
        case .open: ("Open the page", "arrow.up.right", nil)
        case .mac: ("Send to Mac", "laptopcomputer", nil)
        }
    }

    /// Where the button leads outside Pocket.
    public static func link(_ act: PocketScreen.Act) -> URL? {
        func url(_ base: String, _ name: String, _ value: String) -> URL? {
            var parts = URLComponents(string: base)
            parts?.queryItems = [URLQueryItem(name: name, value: value)]
            return parts?.url
        }
        switch act {
        case .find(let text): return url("https://www.google.com/search", "q", text)
        case .celengan(let text): return url("celengan://catat", "teks", text)
        case .map(let text): return url("https://maps.apple.com/", "q", text)
        case .open(let text): return URL(string: text)
        case .copy, .password, .remind, .mac: return nil
        }
    }

    public static func caption(_ screens: [PocketScreen], later: [PocketLater], now: Date) -> String {
        let old = screens.count { self.old($0, now: now) != nil }
        if old > 0 { return "\(old) can go" }
        let waiting = later.count { $0.done == nil }
        return waiting > 0 ? "\(waiting) to read" : screens.isEmpty ? "Your screenshots, sorted" : count(screens.count)
    }
}

// MARK: Later

/// A page put aside from the share sheet.
public struct PocketLater: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var url: String
    public var title: String
    public var site: String
    /// How long it takes to read; nil when it isn't an article.
    public var minutes: Int?
    /// The picture's own address, and whether the page has been looked up.
    public var image: String?
    public var looked = false
    public var saved: Date
    public var done: Date?
    public init(id: String = UUID().uuidString, url: String, title: String? = nil, saved: Date) {
        self.id = id; self.url = url; self.saved = saved
        site = PocketLaterReader.site(url)
        self.title = title.flatMap { PocketLaterReader.tidy($0) } ?? site
    }
}

public enum PocketLaterReader {
    public struct Page: Equatable, Sendable {
        public var title: String?, site: String?, image: String?, minutes: Int?
        public init(title: String? = nil, site: String? = nil, image: String? = nil, minutes: Int? = nil) { self.title = title; self.site = site; self.image = image; self.minutes = minutes }
    }

    static func site(_ url: String) -> String { (URLComponents(string: url)?.host ?? url).replacing(#/^(www|m)\./#, with: "") }

    /// Out of a page's HTML: its title, its site, its picture, and how long it takes to read.
    public static func read(_ html: String, at url: URL) -> Page {
        var meta: [String: String] = [:]
        for match in html.matches(of: #/(?is)<meta\s[^>]*>/#) {
            let tag = String(match.0)
            guard let name = attribute("property", tag) ?? attribute("name", tag), let content = attribute("content", tag), meta[name.lowercased()] == nil else { continue }
            meta[name.lowercased()] = content
        }
        let title = (meta["og:title"] ?? meta["twitter:title"] ?? html.firstMatch(of: #/(?is)<title[^>]*>(.*?)<\/title>/#).map { String($0.1) }).flatMap(tidy)
        let image = (meta["og:image"] ?? meta["og:image:url"] ?? meta["twitter:image"]).flatMap { URL(string: unescape($0), relativeTo: url)?.absoluteURL }.flatMap { ["http", "https"].contains($0.scheme ?? "") ? $0.absoluteString : nil }
        return Page(title: title, site: meta["og:site_name"].flatMap(tidy), image: image, minutes: minutes(html))
    }

    /// 220 words a minute, from its paragraphs. Fewer than 150 words isn't an article.
    static func minutes(_ html: String) -> Int? {
        let bare = html.replacing(#/(?is)<(script|style|noscript|nav|footer|header|aside)\b.*?<\/\1>/#, with: " ")
        let words = bare.matches(of: #/(?is)<p\b[^>]*>(.*?)<\/p>/#).reduce(0) { total, match in
            total + String(match.1).replacing(#/<[^>]+>/#, with: " ").split(whereSeparator: \.isWhitespace).count
        }
        return words < 150 ? nil : max(1, Int((Double(words) / 220).rounded()))
    }

    private static func attribute(_ name: String, _ tag: String) -> String? {
        for quote in ["\"", "'"] {
            guard let start = tag.range(of: "\(name)=\(quote)", options: .caseInsensitive), let end = tag[start.upperBound...].range(of: quote) else { continue }
            let value = String(tag[start.upperBound..<end.lowerBound])
            return value.isEmpty ? nil : value
        }
        return nil
    }

    static func tidy(_ text: String) -> String? {
        let text = unescape(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(140))
    }

    static func unescape(_ text: String) -> String {
        var text = text
        for (code, sign) in [("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&#8217;", "’"), ("&#8211;", "-"), ("&ndash;", "-"), ("&mdash;", ", "), ("&amp;", "&")] { text = text.replacingOccurrences(of: code, with: sign) }
        return text
    }

    /// Only pages: http or https, with a host.
    public static func isPage(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !(url.host() ?? "").isEmpty }
}

public enum PocketLaterPresentation {
    /// Waiting ones, newest first; those read stay below for a while.
    public static func order(_ all: [PocketLater]) -> [PocketLater] {
        all.filter { $0.done == nil }.sorted { $0.saved > $1.saved } + all.filter { $0.done != nil }.sorted { $0.saved > $1.saved }
    }

    /// The one to start with: the shortest, or the newest when none is known.
    public static func first(_ all: [PocketLater]) -> PocketLater? {
        let open = order(all).filter { $0.done == nil }
        return open.filter { $0.minutes != nil }.min { ($0.minutes ?? 0) < ($1.minutes ?? 0) } ?? open.first
    }

    public static func hero(_ all: [PocketLater]) -> (String, String) {
        let open = all.filter { $0.done == nil }
        if all.isEmpty { return ("Nothing saved yet.", "Links you put aside wait here.") }
        if open.isEmpty { return ("All read.", "Nothing is waiting for you.") }
        let rest = open.count { $0.minutes != nil } > 1 ? "Start with the shortest?" : open.count == 1 ? "It's been waiting for you." : "Start with one?"
        return ("\(open.count) thing\(open.count == 1 ? "" : "s") saved for later.", rest)
    }

    /// "Satu Visual, 3 minutes"
    public static func detail(_ item: PocketLater) -> String {
        item.site + (item.minutes.map { ", \($0) minute\($0 == 1 ? "" : "s")" } ?? "")
    }
}
