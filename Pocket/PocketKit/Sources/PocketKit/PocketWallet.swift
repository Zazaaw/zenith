// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

/// A card in the Wallet: a bank card, an ID, or anything else that size.
/// It lives sealed on this iPhone and nowhere else: not in the relay, not in
/// a backup, and never on the Mac.
public struct PocketWalletCard: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case money, id, other
        public var title: String {
            switch self {
            case .money: "Money"
            case .id: "ID"
            case .other: "Others"
            }
        }
    }

    /// What the number is, so copying it says the right thing.
    public enum Label: String, Codable, CaseIterable, Sendable {
        case account, phone, card, nik, license, employee, student, other
        public var title: String {
            switch self {
            case .account: "Account number"
            case .phone: "Phone number"
            case .card: "Card number"
            case .nik: "NIK"
            case .license: "License number"
            case .employee: "Employee number"
            case .student: "Student number"
            case .other: "Number"
            }
        }
        /// Inside a sentence or on a button: "account number", but "NIK".
        public var inline: String { self == .nik ? title : title.lowercased() }
    }

    public var id: UUID
    public var kind: Kind
    public var name: String
    /// A few words under the name: "Debit card".
    public var detail: String
    public var label: Label
    public var number: String
    public var holder: String
    /// "2028-10" or "2031-06-12"; nil when it doesn't run out.
    public var expires: String?
    /// Stands upright, as an employee card does.
    public var tall: Bool
    public var hasBack: Bool
    /// The metal Pocket draws for a card nobody can hold (an e-wallet); nil when it has a picture.
    public var drawn: Int?

    public init(id: UUID = UUID(), kind: Kind, name: String, detail: String = "", label: Label, number: String = "", holder: String = "",
                expires: String? = nil, tall: Bool = false, hasBack: Bool = false, drawn: Int? = nil) {
        self.id = id; self.kind = kind; self.name = name; self.detail = detail; self.label = label; self.number = number
        self.holder = holder; self.expires = expires; self.tall = tall; self.hasBack = hasBack; self.drawn = drawn
    }

    /// Shown to people as itself, so it gets full screen and a marked copy.
    public var isDocument: Bool { label == .nik || label == .license }
}

/// A folder of cards prepared elsewhere and copied into the app: the Wallet
/// takes it in at the next unlock and removes it.
public struct PocketWalletPack: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var card: PocketWalletCard
        public var front: String?
        public var back: String?
        public init(card: PocketWalletCard, front: String?, back: String?) { self.card = card; self.front = front; self.back = back }
    }
    public static let folder = "WalletInbox"
    public static let file = "pack.json"
    public var entries: [Entry]
    public init(entries: [Entry]) { self.entries = entries }
}

/// What Celengan says is in each wallet (`dompet.json`, in the folder both apps share).
public struct PocketHeld: Codable, Hashable, Sendable {
    public struct Wallet: Codable, Hashable, Sendable {
        public var name: String
        public var balance: Int
        public init(name: String, balance: Int) { self.name = name; self.balance = balance }
    }
    public static let file = "dompet.json"
    public var wallets: [Wallet]
    public var hidden: Bool
    public init(wallets: [Wallet], hidden: Bool) { self.wallets = wallets; self.hidden = hidden }
}

/// The Wallet's files are sealed one by one, each to its own name, so one
/// can't be passed off as another.
public enum PocketWalletSeal {
    public static func seal(_ data: Data, as name: String, with key: SymmetricKey) throws -> Data {
        guard let box = try AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined else { throw CocoaError(.coderInvalidValue) }
        return box
    }
    public static func open(_ data: Data, as name: String, with key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(name.utf8))
    }
}

public enum PocketWalletPresentation {
    public static func masked(_ number: String) -> String {
        number.count > 4 ? "•••• " + number.suffix(4) : number.isEmpty ? "" : "••••"
    }

    public static func sentence(_ cards: [PocketWalletCard], filter: PocketWalletCard.Kind?, now: Date, calendar: Calendar = .current) -> PocketSentence {
        let count = filter.map { kind in cards.filter { $0.kind == kind }.count } ?? cards.count
        switch filter {
        case .money: return PocketSentence(lead: "", value: count == 1 ? "1 way" : "\(count) ways", after: " to pay.", rest: "Tap one to copy its number.", tone: .plain)
        case .id: return PocketSentence(lead: "", value: "Your ID,", after: "", rest: "without looking for it again.", tone: .plain)
        case .other: return PocketSentence(lead: "", value: "Everything else", after: "", rest: "in your wallet.", tone: .plain)
        case nil:
            let next = cards.compactMap { card in card.expires.flatMap { day($0, calendar) }.map { (card, $0) } }.min { $0.1 < $1.1 }
            var rest = "Kept on this iPhone only.", tone = PocketTone.plain
            if let (card, day) = next {
                let left = days(to: day, now, calendar)
                rest = left < 0 ? "\(card.name) has expired." : left <= 60 ? "\(card.name) \(expiry(card, now: now, calendar: calendar) ?? "")."
                    : "The next one \((expiry(card, now: now, calendar: calendar) ?? "").replacingOccurrences(of: "expires ", with: "expires in "))."
                if left <= 60 { tone = .attention }
            }
            return PocketSentence(lead: "", value: count == 1 ? "1 card." : "\(count) cards.", after: "", rest: rest, tone: tone)
        }
    }

    /// "Debit card, expires October 2028".
    public static func under(_ card: PocketWalletCard, now: Date, calendar: Calendar = .current) -> String {
        [card.detail, expiry(card, now: now, calendar: calendar) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ").capitalizedFirst
    }

    static func expiry(_ card: PocketWalletCard, now: Date, calendar: Calendar) -> String? {
        guard let text = card.expires, let day = day(text, calendar) else { return nil }
        let left = days(to: day, now, calendar)
        if left < 0 { return "expired" }
        if left <= 60 { return left == 0 ? "expires today" : left == 1 ? "expires tomorrow" : "expires in \(left) days" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMMM yyyy"
        return "expires " + formatter.string(from: day)
    }

    /// The last day it's good for: a month without a day means all of it.
    static func day(_ text: String, _ calendar: Calendar) -> Date? {
        let part = text.split(separator: "-").compactMap { Int($0) }
        guard part.count >= 2, (1...12).contains(part[1]) else { return nil }
        if part.count > 2 { return calendar.date(from: DateComponents(year: part[0], month: part[1], day: part[2])) }
        return calendar.date(from: DateComponents(year: part[0], month: part[1] + 1, day: 0))
    }

    private static func days(to day: Date, _ now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
    }

    /// The bank account Celengan keeps for this card, matched by the bank's name.
    public static func held(_ card: PocketWalletCard, in held: PocketHeld?) -> String? {
        guard card.kind == .money, card.label == .account, let held else { return nil }
        let name = card.name.lowercased()
        guard let wallet = held.wallets.first(where: { !$0.name.isEmpty && name.contains($0.name.lowercased()) }) else { return nil }
        return PocketEmoneyPresentation.rupiah(wallet.balance, hidden: held.hidden)
    }

    /// Whether this is the e-money card Celengan keeps: the same number, or,
    /// when Celengan wasn't given one, the card that was chosen or the only
    /// one that says it's e-money. Between two it doesn't guess.
    public static func isEmoney(_ card: PocketWalletCard, among cards: [PocketWalletCard], note: PocketEmoney?, chosen: UUID? = nil) -> Bool {
        guard let note else { return false }
        if !note.number.isEmpty { return card.number.filter(\.isNumber) == note.number }
        if let chosen, cards.contains(where: { $0.id == chosen }) { return card.id == chosen }
        return emoney(cards).map(\.id) == [card.id]
    }

    /// Whether this card can be chosen as the one Celengan keeps.
    public static func couldBeEmoney(_ card: PocketWalletCard, among cards: [PocketWalletCard], note: PocketEmoney?, chosen: UUID? = nil) -> Bool {
        guard let note, note.number.isEmpty, !isEmoney(card, among: cards, note: note, chosen: chosen) else { return false }
        return emoney(cards).contains { $0.id == card.id }
    }

    private static func emoney(_ cards: [PocketWalletCard]) -> [PocketWalletCard] {
        cards.filter { $0.label == .card && PocketWalletReader.saysEmoney($0.name + " " + $0.detail) }
    }

    /// The services on a drawn card, from "Dana, GoPay and ShopeePay".
    public static func services(_ detail: String) -> [String] {
        detail.replacingOccurrences(of: " and ", with: ", ").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// What is written across a copy: "Only for: Kos rental, 29 Dec 2026".
    public static func mark(_ purpose: String, on date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM yyyy"
        return "Only for: \(purpose.trimmingCharacters(in: .whitespacesAndNewlines)), \(formatter.string(from: date))"
    }
}

/// Guesses what a card is from the words read off its picture. It only fills
/// in the form: the person checks it.
public enum PocketWalletReader {
    public struct Line: Sendable {
        public var text: String
        /// In the picture, 0 to 1 from the top left.
        public var x, y, width, height: Double
        public init(_ text: String, x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
            self.text = text; self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    static func saysEmoney(_ text: String) -> Bool {
        text.range(of: #"\be-?\s?money\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func guess(_ lines: [Line], tall: Bool) -> PocketWalletCard {
        let all = lines.map(\.text).joined(separator: "\n"), low = all.lowercased()
        func has(_ words: String...) -> Bool { words.contains { low.contains($0) } }
        if has("surat izin mengemudi", "driving license") {
            let kind = lines.map { $0.text.trimmingCharacters(in: .whitespaces) }.first { $0.range(of: #"^(A|B1|B2|C|C1|D)$"#, options: .regularExpression) != nil }
            return PocketWalletCard(kind: .id, name: kind.map { "SIM \($0)" } ?? "SIM", detail: "Driving license", label: .license,
                                    number: long(lines, 12...16) ?? "", expires: lastDate(all), tall: tall)
        }
        if has("nik") && has("provinsi", "kewarganegaraan", "tempat/tgl", "berlaku hingga") {
            return PocketWalletCard(kind: .id, name: "KTP", detail: "Valid for life", label: .nik, number: long(lines, 16...16) ?? "", tall: tall)
        }
        if saysEmoney(all), !has("debit") {
            return PocketWalletCard(kind: .money, name: "E-money", label: .card, number: long(lines, 16...16) ?? "", tall: tall)
        }
        let banks = [("btn", "BTN"), ("bca", "BCA"), ("mandiri", "Mandiri"), ("bri", "BRI"), ("bni", "BNI"), ("cimb", "CIMB Niaga"), ("jago", "Jago"), ("jenius", "Jenius")]
        if let bank = banks.first(where: { low.range(of: "\\b\($0.0)\\b", options: .regularExpression) != nil }) {
            // The long number on it is the card's, not the account's: that one is typed in.
            return PocketWalletCard(kind: .money, name: bank.1, detail: "Debit card", label: .account, expires: monthYear(all), tall: tall)
        }
        if has("universitas", "mahasiswa", "student") { return PocketWalletCard(kind: .id, name: "Student card", label: .student, tall: tall) }
        return PocketWalletCard(kind: tall ? .id : .other, name: "", label: tall ? .employee : .card, number: long(lines, 16...16) ?? "", tall: tall)
    }

    /// Letters the reader takes for digits, put right. Only for a line that is mostly digits already.
    static func digits(_ text: String) -> String {
        let swaps: [Character: Character] = ["O": "0", "o": "0", "D": "0", "l": "1", "I": "1", "i": "1", "|": "1", "b": "6", "S": "5", "B": "8", "?": "7", "Z": "2"]
        let tail = text.split(separator: ":").last.map(String.init) ?? text, solid = tail.filter { !$0.isWhitespace && $0 != "-" && $0 != "." }
        guard solid.filter(\.isNumber).count * 4 >= solid.count * 3 else { return "" }
        return String(solid.compactMap { $0.isNumber ? $0 : swaps[$0] })
    }

    private static func long(_ lines: [Line], _ count: ClosedRange<Int>) -> String? { lines.lazy.map { digits($0.text) }.first { count.contains($0.count) } }

    private static func monthYear(_ text: String) -> String? {
        guard let match = text.firstMatch(of: #/(?:^|[^\d\/])(0[1-9]|1[0-2])\/(\d{2})(?![\d\/])/#) else { return nil }
        return "20\(match.2)-\(match.1)"
    }

    private static func lastDate(_ text: String) -> String? {
        text.matches(of: #/(\d{2})-(\d{2})-(20\d{2})/#).map { "\($0.3)-\($0.2)-\($0.1)" }.max()
    }

    /// Where the card's own number stands in its picture, to cover it on a
    /// copy. Close is enough: the reader may miss a digit or two.
    public static func place(of number: String, in lines: [Line]) -> Line? {
        let wanted = Array(number.filter(\.isNumber))
        guard wanted.count >= 8 else { return nil }
        let best = lines.map { line in (line, distance(Array(digits(line.text)), wanted)) }.min { $0.1 < $1.1 }
        guard let best, best.1 <= max(2, wanted.count / 4) else { return nil }
        return best.0
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                corner = above
            }
        }
        return row[b.count]
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
