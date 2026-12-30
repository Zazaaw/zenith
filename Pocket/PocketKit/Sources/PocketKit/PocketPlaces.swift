// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// A place Pocket watches for. Kept on this iPhone only.
public struct PocketPlace: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case home, office, laundry, shop, other
        public var name: String {
            switch self { case .home: "Kos"; case .office: "Office"; case .laundry: "Laundry"; case .shop: "Shop"; case .other: "" }
        }
    }
    public var id: String
    public var name: String
    public var kind: Kind
    public var latitude: Double
    public var longitude: Double
    /// iOS notices smaller circles late or not at all.
    public var radius: Double
    public init(id: String = UUID().uuidString, name: String, kind: Kind = .other, latitude: Double, longitude: Double, radius: Double = 150) {
        self.id = id; self.name = name; self.kind = kind; self.latitude = latitude; self.longitude = longitude; self.radius = radius
    }
}

/// What to say, and at which crossing.
public struct PocketPlaceRule: Codable, Hashable, Sendable, Identifiable {
    public enum Crossing: String, Codable, CaseIterable, Sendable { case arrive, leave, pass }
    public var id: String
    /// Nil until the place it's about has been pinned.
    public var place: String?
    public var kind: PocketPlace.Kind
    public var when: Crossing
    public var text: String
    /// The word on its button.
    public var done: String
    /// Opens when the reminder is tapped.
    public var link: String?
    public var on: Bool
    /// Switches itself off once it's done.
    public var once: Bool
    /// Only speaks when rain is on its way.
    public var rain: Bool
    public var last: Date?
    public init(id: String = UUID().uuidString, place: String? = nil, kind: PocketPlace.Kind = .other, when: Crossing, text: String, done: String = "Done", link: String? = nil, on: Bool = true, once: Bool = false, rain: Bool = false) {
        self.id = id; self.place = place; self.kind = kind; self.when = when; self.text = text; self.done = done; self.link = link; self.on = on; self.once = once; self.rain = rain
    }
}

/// The places, the reminders, and when each place was last reached and left.
public struct PocketPlaces: Codable, Equatable, Sendable {
    public struct Pass: Codable, Equatable, Sendable {
        public var place: String
        public var leaving: Bool
        public var at: Date
    }
    public private(set) var places: [PocketPlace] = []
    public var rules: [PocketPlaceRule] = PocketPlaces.starters
    public private(set) var passes: [Pass] = []

    /// iOS watches 20 circles for one app.
    public static let most = 20
    public init() {}

    /// Four to begin with, switched off until their place is pinned.
    public static let starters: [PocketPlaceRule] = [
        .init(id: "ac", kind: .home, when: .leave, text: "Is the AC off?", done: "It's off", on: false),
        .init(id: "clock", kind: .office, when: .arrive, text: "Clock in at the office", on: false),
        .init(id: "rain", kind: .office, when: .leave, text: "Rain on the way home", on: false, rain: true),
        .init(id: "laundry", kind: .laundry, when: .pass, text: "Your laundry is ready", done: "I have it", on: false, once: true),
    ]

    public func place(_ id: String?) -> PocketPlace? { places.first { $0.id == id } }

    /// Pins a place. Reminders waiting for one of its kind get it.
    public mutating func pin(_ place: PocketPlace) {
        if let index = places.firstIndex(where: { $0.id == place.id }) { places[index] = place } else {
            guard places.count < Self.most else { return }
            places.append(place)
        }
        guard place.kind != .other else { return }
        for index in rules.indices where rules[index].place == nil && rules[index].kind == place.kind { rules[index].place = place.id }
    }

    /// Takes a place off the map. The starters wait for another one, the rest go with it.
    public mutating func unpin(_ id: String) {
        places.removeAll { $0.id == id }; passes.removeAll { $0.place == id }
        let starters = Set(Self.starters.map(\.id))
        rules.removeAll { $0.place == id && !starters.contains($0.id) }
        for index in rules.indices where rules[index].place == id { rules[index].place = nil; rules[index].on = false }
    }

    /// Saves a reminder, new or changed.
    public mutating func keep(_ rule: PocketPlaceRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule } else { rules.append(rule) }
    }

    /// What to say now that this edge was crossed. The phone's idea of a place
    /// wobbles, so the same reminder stays quiet for a while: a quarter of an
    /// hour on the way out, until tomorrow on the way in.
    public mutating func crossed(_ id: String, leaving: Bool, at now: Date, calendar: Calendar = .current) -> [PocketPlaceRule] {
        guard place(id) != nil else { return [] }
        if let last = passes.last(where: { $0.place == id }), last.leaving == leaving, now.timeIntervalSince(last.at) < 900 { return [] }
        passes.append(.init(place: id, leaving: leaving, at: now))
        passes.removeAll { now.timeIntervalSince($0.at) > 60 * 86_400 }
        var due: [PocketPlaceRule] = []
        for index in rules.indices where rules[index].on && rules[index].place == id && (rules[index].when == .leave) == leaving {
            if let last = rules[index].last, now.timeIntervalSince(last) < 900 || (!leaving && calendar.isDate(last, inSameDayAs: now)) { continue }
            rules[index].last = now
            due.append(rules[index])
        }
        return due
    }

    /// Done with a reminder: one that asks once goes quiet.
    public mutating func did(_ id: String) {
        guard let index = rules.firstIndex(where: { $0.id == id }), rules[index].once else { return }
        rules[index].on = false
    }

    /// The minute of the day this edge is usually crossed, once it has been three times.
    public func usual(_ id: String, leaving: Bool, calendar: Calendar = .current) -> Int? {
        let minutes = passes.filter { $0.place == id && $0.leaving == leaving }.suffix(15).map { calendar.component(.hour, from: $0.at) * 60 + calendar.component(.minute, from: $0.at) }.sorted()
        return minutes.count < 3 ? nil : minutes[minutes.count / 2]
    }

    // MARK: Trying a day

    /// A day from place to place: `at` runs from one stop to the next.
    public struct Day: Equatable, Sendable {
        public struct Moment: Equatable, Sendable { public var rule: PocketPlaceRule; public var at: Double; public var minute: Int? }
        public var stops: [PocketPlace] = []
        public var moments: [Moment] = []
        public var end: Double { Double(max(1, stops.count - 1)) + 0.2 }

        /// Where you'd be, on a gentle bend between two stops.
        public func position(_ at: Double) -> (latitude: Double, longitude: Double)? {
            guard let first = stops.first else { return nil }
            let leg = min(max(0, Int(at)), stops.count - 1)
            guard leg + 1 < stops.count else { return leg == 0 ? (first.latitude, first.longitude) : (stops[leg].latitude, stops[leg].longitude) }
            // It rests a moment at every stop.
            let raw = min(1, max(0, (at - Double(leg) - 0.1) / 0.8)), t = raw * raw * (3 - 2 * raw)
            return Self.bend(stops[leg], stops[leg + 1], t)
        }
        static func bend(_ a: PocketPlace, _ b: PocketPlace, _ t: Double) -> (latitude: Double, longitude: Double) {
            let dy = b.latitude - a.latitude, dx = b.longitude - a.longitude
            let cy = (a.latitude + b.latitude) / 2 + dx * 0.22, cx = (a.longitude + b.longitude) / 2 - dy * 0.22, u = 1 - t
            return (u * u * a.latitude + 2 * u * t * cy + t * t * b.latitude, u * u * a.longitude + 2 * u * t * cx + t * t * b.longitude)
        }
        /// The whole way, as points for a line.
        public var line: [(latitude: Double, longitude: Double)] {
            guard stops.count > 1 else { return [] }
            return (0..<stops.count - 1).flatMap { leg in (0...24).map { Self.bend(stops[leg], stops[leg + 1], Double($0) / 24) } }
        }
        /// The words beside the slider: the usual hour when it's known, else where you are.
        public func label(_ at: Double) -> String {
            if let near = moments.last(where: { $0.at <= at && at - $0.at < 0.3 }), let minute = near.minute { return PocketPlacesPresentation.hour(minute) }
            guard !stops.isEmpty else { return "" }
            let leg = min(max(0, Int(at)), stops.count - 1), part = at - Double(leg)
            if part <= 0.12 || leg + 1 >= stops.count { return stops[leg].name }
            return part >= 0.9 ? stops[leg + 1].name : "To \(stops[leg + 1].name)"
        }
    }

    public func day(calendar: Calendar = .current) -> Day {
        /// A plain working day, for the edges nobody has crossed yet.
        func guess(_ rule: PocketPlaceRule) -> Int {
            switch (rule.kind, rule.when) {
            case (.home, .leave): 480
            case (.office, .leave): 1050
            case (.office, _): 510
            case (.home, _): 1110
            default: 1080
            }
        }
        let known = rules.compactMap { rule -> (rule: PocketPlaceRule, place: PocketPlace, minute: Int?, order: Int)? in
            guard rule.on, let place = place(rule.place) else { return nil }
            var rule = rule; rule.kind = place.kind
            let usual = usual(place.id, leaving: rule.when == .leave, calendar: calendar)
            return (rule, place, usual, usual ?? guess(rule))
        }
        .enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
        var day = Day()
        // The day starts at home when home is pinned.
        if let home = places.first(where: { $0.kind == .home }), !known.isEmpty { day.stops = [home] }
        for item in known {
            if day.stops.last?.id != item.place.id { day.stops.append(item.place) }
            let stop = Double(day.stops.count - 1)
            day.moments.append(.init(rule: item.rule, at: item.rule.when == .leave ? stop + 0.16 : max(0.02, stop - 0.06), minute: item.minute))
        }
        // And ends there.
        if let home = day.stops.first, home.kind == .home, day.stops.count > 1, day.stops.last?.id != home.id { day.stops.append(home) }
        return day
    }
}

public enum PocketPlacesPresentation {
    public static func hour(_ minute: Int) -> String { String(format: "%02d.%02d", minute / 60, minute % 60) }

    public static func hero(_ places: PocketPlaces, allowed: Bool) -> (bold: String, rest: String) {
        if places.places.isEmpty { return ("Reminded at the right place.", "It asks when you pass by, not at a set hour.") }
        if !allowed { return ("It can't see where you are.", "Set Location to Always, so it works while Pocket is closed.") }
        if !places.rules.contains(where: { $0.on && $0.place != nil }) { return ("Nothing to remind you of.", "Switch one on below, or add your own.") }
        return ("Reminded at the right place.", "It asks when you pass by, not at a set hour.")
    }

    public static func when(_ rule: PocketPlaceRule, in places: PocketPlaces) -> String {
        let name = places.place(rule.place)?.name ?? rule.kind.name
        // A common noun reads better small; a name keeps its capitals.
        let common = PocketPlace.Kind.allCases.contains { $0 != .other && $0.name == name }
        let place = common ? "the " + name.lowercased() : name
        return switch rule.when { case .arrive: "When I get to \(place)"; case .leave: "When I leave \(place)"; case .pass: "When I pass \(place)" }
    }

    public static func caption(_ places: PocketPlaces) -> String {
        let on = places.rules.count { $0.on && $0.place != nil }
        if places.places.isEmpty { return "No places yet" }
        return on == 0 ? "Nothing switched on" : on == 1 ? "1 reminder" : "\(on) reminders"
    }

    // MARK: Rain

    /// Two hours of rain chances from Open-Meteo, turned into words. Nil: it stays dry.
    public static func rain(_ data: Data, now: Date) -> String? {
        struct Answer: Decodable { struct Hourly: Decodable { var time: [Double]; var precipitation_probability: [Double?]; var precipitation: [Double?] }; var hourly: Hourly }
        guard let hourly = (try? JSONDecoder().decode(Answer.self, from: data))?.hourly else { return nil }
        let hours = zip(hourly.time, zip(hourly.precipitation_probability, hourly.precipitation)).filter { $0.0 + 3600 > now.timeIntervalSince1970 }.sorted { $0.0 < $1.0 }
        func wet(_ hour: (Double, (Double?, Double?))) -> Bool { (hour.1.0 ?? 0) >= 50 && (hour.1.1 ?? 0) >= 0.2 }
        guard let start = hours.prefix(2).firstIndex(where: wet) else { return nil }
        let dry = hours[start...].first { !wet($0) }
        func clock(_ at: Double) -> String { let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: at)); return hour((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) }
        guard let dry else { return "It doesn't stop for hours." }
        return hours[start].0 <= now.timeIntervalSince1970 ? "Until about \(clock(dry.0))." : "From \(clock(hours[start].0)) to about \(clock(dry.0))."
    }

    /// Only roughly where: one decimal is a square of about 11 km.
    public static func rainAddress(latitude: Double, longitude: Double) -> URL? {
        URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.1f&longitude=%.1f&hourly=precipitation_probability,precipitation&timeformat=unixtime&forecast_days=2", latitude, longitude))
    }

    /// What was typed as a link, if it is one.
    public static func link(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), url.scheme == "https" || url.scheme == "http" || !text.lowercased().hasPrefix("http"), let host = url.host(), host.contains(".") || url.scheme?.hasPrefix("http") == false else { return nil }
        return full
    }
}
