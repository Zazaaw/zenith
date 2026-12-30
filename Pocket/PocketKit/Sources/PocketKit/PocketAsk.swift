// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: questions Pocket puts to GPT through the Mac. The
// phone sends a small JPEG and what it wants; the Mac holds the OpenAI key,
// asks, and answers with plain fields. Nothing is asked unless the person
// taps: no frame leaves the phone on its own.

/// One question about a picture.
public struct PocketAsk: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The live frame: the best picture in it, which look, how bright.
        case shot
        /// A shot in the gallery: a name for the file and a line about it.
        case caption
        /// What was said in a meeting, as `text`, without a picture: its notes.
        case meeting
    }

    public var kind: Kind
    public var jpeg: Data
    /// The camera's looks by name, so a suggestion picks one it has.
    public var looks: [String]
    /// `.shot`: the viewfinder's shape (width / height); the JPEG is exactly what it shows.
    /// The answer's box is the view's shape already, so the Mac needn't read it.
    public var aspect: Double?
    /// `.meeting`: the words, each line with its second.
    public var text: String?

    public init(kind: Kind, jpeg: Data = Data(), looks: [String] = [], aspect: Double? = nil, text: String? = nil) {
        self.kind = kind; self.jpeg = jpeg; self.looks = looks; self.aspect = aspect; self.text = text
    }

    /// The picture stays under this: it rides inside a sealed relay message.
    public static let maxBytes = 140_000
    /// The long edge the phone scales a picture to before asking: enough for
    /// GPT to see the details a crop turns on.
    public static let pixels: CGFloat = 1024
}

/// What GPT said, in the fields the phone shows.
public struct PocketAnswer: Codable, Hashable, Sendable {
    /// `.shot`: one or two sentences on composition and light (older Macs).
    public var tip: String?
    /// `.shot`: what the picture is of, in a few words ("crescent moon").
    public var subject: String?
    /// `.shot`: one short instruction ("Isolate the moon above the horizon.").
    public var line: String?
    /// `.shot`: the best picture inside the view, normalized from the top left.
    public var crop: PocketBox?
    /// `.shot`: one of the asked looks, by name as the phone sent it.
    public var look: String?
    /// `.shot`: exposure compensation in stops, -2…2.
    public var exposure: Double?
    /// `.caption`: a few words, for the file name.
    public var title: String?
    /// `.caption`: one sentence about the photo.
    public var caption: String?
    /// `.meeting`: what it came down to.
    public var meeting: PocketMeetingNotes?

    public init(tip: String? = nil, subject: String? = nil, line: String? = nil, crop: PocketBox? = nil,
                look: String? = nil, exposure: Double? = nil, title: String? = nil, caption: String? = nil,
                meeting: PocketMeetingNotes? = nil) {
        self.tip = tip; self.subject = subject; self.line = line; self.crop = crop
        self.look = look; self.exposure = exposure; self.title = title; self.caption = caption
        self.meeting = meeting
    }

    public var isEmpty: Bool {
        tip == nil && subject == nil && line == nil && crop == nil && look == nil && exposure == nil
            && title == nil && caption == nil && meeting == nil
    }
}

// MARK: Prompts and replies

public enum PocketAskFormat {
    /// The instructions for one kind, answering in `language` (an English
    /// name such as "Indonesian"). `.shot` with `grid`: a second picture,
    /// the same with a numbered grid, to read the frame's edges off.
    public static func instructions(_ kind: PocketAsk.Kind, looks: [String], language: String,
                                    grid: Bool = false) -> String {
        switch kind {
        case .shot:
            let names = looks.isEmpty ? "(none)" : looks.map { "\"\($0)\"" }.joined(separator: ", ")
            let pictures = grid
                ? "The first image is exactly what an iPhone camera's viewfinder shows now. The second is the same picture " +
                  "with a grid: a line every 10 percent, numbered from 0 at the top left to 100 along the top and the left."
                : "The image is exactly what an iPhone camera's viewfinder shows now."
            return """
            You are a photographer framing a shot. \(pictures)
            Find the single strongest photograph inside this view, then reply with JSON only, keys in this order:
            {"think": string, "subject": string, "line": string, \
            "frame": {"left": number, "top": number, "right": number, "bottom": number}, "look": string, "exposure": number}
            think: two short sentences for yourself: what the strongest subject is, and where it should sit in the picture.
            subject: that subject in two to four lowercase words, like "crescent moon" or "red bicycle".
            line: one instruction to the photographer, at most ten words, like "Isolate the crescent moon above the horizon."
            frame: the edges of that picture in percent of the image, 0 to 100\(grid ? ", read off the grid" : ""). \
            It must keep the view's shape, so right minus left equals bottom minus top, between 35 and 100. \
            Use 0, 0, 100, 100 when the whole view is already the best picture.
            Compose it with care: one clear subject; on a third line or where two cross, or dead centre when the scene \
            is symmetrical; a horizon on the upper or lower third, never through the middle; room on the side a subject \
            faces or moves toward; heads, hands and feet whole, never cut at a joint; busy or bright distractions cut off \
            at the edges. A tighter picture that says one thing beats a wide one that says nothing.
            look: exactly one name from this list, the one that suits the scene: \(names). Empty string if the list is empty.
            exposure: exposure compensation in stops from -2 to 2, 0 when the exposure is fine.
            Write subject and line in \(language).
            """
        case .caption:
            return """
            You name and caption photos. Reply with JSON only, no prose: {"title": string, "caption": string}.
            title: two to five words that describe the photo, usable as a file name: no date, no quotes, no emoji.
            caption: one sentence of at most twenty words, warm and specific to what is in the photo, \
            no hashtags, no emoji.
            Write both in \(language).
            """
        case .meeting: return PocketMeetingFormat.instructions(language: language)
        }
    }

    /// Reads GPT's reply. Accepts the JSON object alone or wrapped in prose
    /// or a code fence; a look that isn't one of `looks` is dropped.
    public static func parse(_ reply: String, kind: PocketAsk.Kind, looks: [String]) -> PocketAnswer? {
        if kind == .meeting { return PocketMeetingFormat.parse(reply).map { PocketAnswer(meeting: $0) } }
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func text(_ key: String, limit: Int) -> String? {
            guard let value = object[key] as? String else { return nil }
            let line = value.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return nil }
            return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
        }
        var answer = PocketAnswer()
        switch kind {
        case .shot:
            answer.tip = text("tip", limit: 280)
            answer.subject = text("subject", limit: 40)
            answer.line = text("line", limit: 120)
            answer.crop = edges(object["frame"]) ?? box(object["crop"])
            answer.look = text("look", limit: 80).flatMap { match($0, in: looks) }
            if let number = (object["exposure"] as? NSNumber)?.doubleValue ?? (object["exposure"] as? String).flatMap(Double.init),
               number.isFinite {
                let stops = (min(max(number, -2), 2) * 3).rounded() / 3
                answer.exposure = abs(stops) < 0.01 ? 0 : stops
            }
        case .caption:
            answer.title = text("title", limit: 80).map(fileName).flatMap { $0.isEmpty ? nil : $0 }
            answer.caption = text("caption", limit: 200)
        case .meeting: break
        }
        return answer.isEmpty ? nil : answer
    }

    /// `[x, y, width, height]` (or an object with those keys) as fractions,
    /// kept inside the image; nil when it isn't four numbers or is tiny.
    static func box(_ value: Any?) -> PocketBox? {
        var numbers: [Double]
        if let list = value as? [Any] {
            numbers = list.compactMap { ($0 as? NSNumber)?.doubleValue }
        } else if let object = value as? [String: Any] {
            numbers = ["x", "y", "width", "height"].compactMap { (object[$0] as? NSNumber)?.doubleValue }
        } else {
            return nil
        }
        guard numbers.count == 4, numbers.allSatisfy(\.isFinite) else { return nil }
        // Some answers come in percent.
        if numbers.contains(where: { $0 > 1.5 }) { numbers = numbers.map { $0 / 100 } }
        let x = min(max(numbers[0], 0), 1), y = min(max(numbers[1], 0), 1)
        let width = min(max(numbers[2], 0), 1 - x), height = min(max(numbers[3], 0), 1 - y)
        guard width >= 0.1, height >= 0.1 else { return nil }
        return PocketBox(CGRect(x: x, y: y, width: width, height: height))
    }

    /// `{"left", "top", "right", "bottom"}` (or four numbers in that order)
    /// in percent, or in fractions when all four are 1 or less; kept inside
    /// the image, nil when it isn't four numbers or is tiny.
    static func edges(_ value: Any?) -> PocketBox? {
        func number(_ any: Any?) -> Double? {
            (any as? NSNumber)?.doubleValue ?? (any as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
        var numbers: [Double]
        if let object = value as? [String: Any] {
            numbers = ["left", "top", "right", "bottom"].compactMap { number(object[$0]) }
        } else if let list = value as? [Any] {
            numbers = list.compactMap(number)
        } else {
            return nil
        }
        guard numbers.count == 4, numbers.allSatisfy(\.isFinite) else { return nil }
        if numbers.contains(where: { $0 > 1 }) { numbers = numbers.map { $0 / 100 } }
        let clamped = numbers.map { min(max($0, 0), 1) }
        let left = min(clamped[0], clamped[2]), right = max(clamped[0], clamped[2])
        let top = min(clamped[1], clamped[3]), bottom = max(clamped[1], clamped[3])
        guard right - left >= 0.1, bottom - top >= 0.1 else { return nil }
        return PocketBox(CGRect(x: left, y: top, width: right - left, height: bottom - top))
    }

    /// A look's name as the phone has it: exact first, then ignoring case
    /// and accents, then one name holding the other.
    public static func match(_ name: String, in looks: [String]) -> String? {
        if looks.contains(name) { return name }
        func key(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespaces)
        }
        let wanted = key(name)
        guard !wanted.isEmpty else { return nil }
        if let same = looks.first(where: { key($0) == wanted }) { return same }
        return looks.first { key($0).contains(wanted) || wanted.contains(key($0)) }
    }

    /// A title made safe as a file name: no slashes, colons or quotes, one
    /// space between words, at most sixty characters.
    public static func fileName(_ title: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|`'\u{201C}\u{201D}\u{2018}\u{2019}").union(.newlines).union(.controlCharacters)
        let cleaned = String(String.UnicodeScalarView(title.unicodeScalars.map { banned.contains($0) ? " " : $0 }))
        let words = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-_ "))
        return words.count > 60 ? String(words.prefix(60)).trimmingCharacters(in: .whitespaces) : words
    }
}
