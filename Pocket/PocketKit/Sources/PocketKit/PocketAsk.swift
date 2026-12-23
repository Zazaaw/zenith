// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: questions Pocket Camera puts to GPT through the Mac. The
// phone sends a small JPEG and what it wants; the Mac holds the OpenAI key,
// asks, and answers with plain fields. Nothing is asked unless the person
// taps: no frame leaves the phone on its own.

/// One question about a picture.
public struct PocketAsk: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The live frame: how to shoot it, which look, how bright.
        case shot
        /// A shot in the gallery: a name for the file and a line about it.
        case caption
    }

    public var kind: Kind
    public var jpeg: Data
    /// The camera's looks by name, so a suggestion picks one it has.
    public var looks: [String]
    /// `.shot`: the viewfinder's shape (width / height); the JPEG is exactly what it shows.
    public var aspect: Double?

    public init(kind: Kind, jpeg: Data, looks: [String] = [], aspect: Double? = nil) {
        self.kind = kind; self.jpeg = jpeg; self.looks = looks; self.aspect = aspect
    }

    /// The picture stays under this: it rides inside a sealed relay message.
    public static let maxBytes = 140_000
    /// The long edge the phone scales a picture to before asking.
    public static let pixels: CGFloat = 768
}

/// What GPT said, in the fields the phone shows.
public struct PocketAnswer: Codable, Hashable, Sendable {
    /// `.shot`: one or two sentences on composition and light (older Macs).
    public var tip: String?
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

    public init(tip: String? = nil, crop: PocketBox? = nil, look: String? = nil, exposure: Double? = nil,
                title: String? = nil, caption: String? = nil) {
        self.tip = tip; self.crop = crop; self.look = look; self.exposure = exposure
        self.title = title; self.caption = caption
    }

    public var isEmpty: Bool {
        tip == nil && crop == nil && look == nil && exposure == nil && title == nil && caption == nil
    }
}

// MARK: Prompts and replies

public enum PocketAskFormat {
    /// The instructions for one kind, answering in `language` (an English
    /// name such as "Indonesian").
    public static func instructions(_ kind: PocketAsk.Kind, looks: [String], language: String,
                                    aspect: Double? = nil) -> String {
        switch kind {
        case .shot:
            let names = looks.isEmpty ? "(none)" : looks.map { "\"\($0)\"" }.joined(separator: ", ")
            let shape = aspect.map { String(format: "%.3f", $0) } ?? "the image's"
            return """
            You compose photographs. The image is exactly what an iPhone camera's viewfinder shows now, before the shot. \
            Reply with JSON only, no prose: {"crop": [x, y, width, height], "look": string, "exposure": number}.
            crop: the best picture inside this view, as fractions of the image from its top left corner (0 to 1). \
            The same shape as the image (width / height of the crop in pixels = \(shape)); width and height from 0.4 to 1. \
            Use the rule of thirds, headroom and lead room, clean edges, and leave out distractions at the borders. \
            Use [0, 0, 1, 1] when the whole view is already the best picture.
            look: exactly one name from this list, the one that suits the scene: \(names). Empty string if the list is empty.
            exposure: exposure compensation in stops from -2 to 2, 0 when the exposure is fine.
            """
        case .caption:
            return """
            You name and caption photos. Reply with JSON only, no prose: {"title": string, "caption": string}.
            title: two to five words that describe the photo, usable as a file name: no date, no quotes, no emoji.
            caption: one sentence of at most twenty words, warm and specific to what is in the photo, \
            no hashtags, no emoji.
            Write both in \(language).
            """
        }
    }

    /// Reads GPT's reply. Accepts the JSON object alone or wrapped in prose
    /// or a code fence; a look that isn't one of `looks` is dropped.
    public static func parse(_ reply: String, kind: PocketAsk.Kind, looks: [String]) -> PocketAnswer? {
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
            answer.crop = box(object["crop"])
            answer.look = text("look", limit: 80).flatMap { match($0, in: looks) }
            if let number = (object["exposure"] as? NSNumber)?.doubleValue ?? (object["exposure"] as? String).flatMap(Double.init),
               number.isFinite {
                let stops = (min(max(number, -2), 2) * 3).rounded() / 3
                answer.exposure = abs(stops) < 0.01 ? 0 : stops
            }
        case .caption:
            answer.title = text("title", limit: 80).map(fileName).flatMap { $0.isEmpty ? nil : $0 }
            answer.caption = text("caption", limit: 200)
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
