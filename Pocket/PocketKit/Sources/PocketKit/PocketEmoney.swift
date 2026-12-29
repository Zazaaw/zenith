// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// The e-money card as Celengan leaves it in the folder both apps share
/// (`kartu.json`). Celengan keeps the record; Pocket only reads it, and
/// nothing of it ever leaves the phone.
public struct PocketEmoney: Codable, Hashable, Sendable {
    public struct Top: Codable, Hashable, Sendable {
        public var from: String
        public var amount: Int
        public var date: Date
        public var cash: Bool
        public init(from: String, amount: Int, date: Date, cash: Bool) {
            self.from = from; self.amount = amount; self.date = date; self.cash = cash
        }
    }

    public var number: String
    public var balance: Int
    public var checked: Date?
    public var tops: [Top]
    /// Celengan hides its amounts.
    public var hidden: Bool

    public init(number: String, balance: Int, checked: Date?, tops: [Top], hidden: Bool) {
        self.number = number; self.balance = balance; self.checked = checked; self.tops = tops; self.hidden = hidden
    }

    public static let group = "group.id.satuvisual.celengan"
    public static let file = "kartu.json"

    public static func read(_ data: Data) -> PocketEmoney? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PocketEmoney.self, from: data)
    }
}

/// What the E-money page says.
public enum PocketEmoneyPresentation {
    /// "Rp42.000".
    public static func rupiah(_ amount: Int, hidden: Bool = false) -> String {
        if hidden { return "Rp••••" }
        var digits = Array(String(abs(amount))), out: [Character] = []
        while digits.count > 3 { out = ["."] + digits.suffix(3) + out; digits.removeLast(3) }
        return (amount < 0 ? "-Rp" : "Rp") + String(digits + out)
    }

    /// The number in fours, for the back of the card.
    public static func groups(_ number: String) -> [String] {
        let digits = Array(number)
        return stride(from: 0, to: digits.count, by: 4).map { String(digits[$0..<min($0 + 4, digits.count)]) }
    }

    public static func tail(_ number: String) -> String? { number.count >= 4 ? String(number.suffix(4)) : nil }

    public static func sentence(_ card: PocketEmoney?, now: Date, calendar: Calendar = .current) -> PocketSentence {
        guard let card else {
            return PocketSentence(lead: "", value: "No card", after: " here yet.", rest: "Celengan keeps it. Set it up there and it shows here.", tone: .plain)
        }
        return PocketSentence(lead: "", value: rupiah(card.balance, hidden: card.hidden), after: " left on the card.",
                              rest: said(card, now: now, calendar: calendar), tone: .plain)
    }

    /// The latest thing that happened: a top up, or somebody looking.
    static func said(_ card: PocketEmoney, now: Date, calendar: Calendar) -> String {
        let top = card.tops.map(\.date).max()
        if let top, top > card.checked ?? .distantPast { return "Topped up \(when(top, now: now, calendar: calendar))." }
        return card.checked.map { "Checked \(when($0, now: now, calendar: calendar))." } ?? ""
    }

    public static func source(_ top: PocketEmoney.Top) -> String { "From " + (top.cash ? "cash" : top.from) }

    /// Inside a sentence: just now, this morning, yesterday, 26 Dec.
    public static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 {
            if now.timeIntervalSince(date) < 600 { return "just now" }
            let hour = calendar.component(.hour, from: date)
            return hour < 11 ? "this morning" : hour < 15 ? "earlier today" : hour < 19 ? "this afternoon" : "this evening"
        }
        if days == 1 { return "yesterday" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
    }

    public static func caption(_ card: PocketEmoney?) -> String {
        card.map { rupiah($0.balance, hidden: $0.hidden) + " left" } ?? "set up in Celengan"
    }
}
