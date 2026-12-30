// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the person's own OpenAI key, for the few things that ask GPT
/// when tapped (Pocket Camera's shot tips and captions, the day in words on
/// the Today page). The key stays on this Mac in `ZenithSecretStore`; the
/// phone never holds it. This file is the pure part: which models, what the
/// request says, how a reply or a failure reads.
enum ZenithGPTDefaults {
    /// The secret's name in `ZenithSecretStore`.
    static let secret = "openai-key"
    static let model = "zenithGPTModel"       // String, the chat model; unset = chosen when the key is saved
    static let language = "zenithGPTLanguage" // ZenithGPTSupport.Language raw value; unset = Indonesian
}

enum ZenithGPTSupport {
    static let completions = URL(string: "https://api.openai.com/v1/chat/completions")!
    static let models = URL(string: "https://api.openai.com/v1/models")!
    static let timeout: TimeInterval = 40
    /// A whole meeting to read, and more to say about it.
    static let longTimeout: TimeInterval = 100

    /// The language answers come in.
    enum Language: String, CaseIterable, Identifiable {
        case indonesian, english
        var id: String { rawValue }
        /// Its English name, for the instructions.
        var name: String { self == .indonesian ? "Indonesian" : "English" }
        /// Its own name, for the menu.
        var label: String { self == .indonesian ? "Bahasa Indonesia" : "English" }

        static func current(_ defaults: UserDefaults = .standard) -> Language {
            defaults.string(forKey: ZenithGPTDefaults.language).flatMap(Language.init) ?? .indonesian
        }
    }

    // MARK: Key

    /// OpenAI's keys start `sk-` and are one run of letters, digits, `-` and `_`.
    static func isPlausibleKey(_ key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), key.count >= 20, key.count <= 300 else { return false }
        return key.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
    }

    // MARK: Models

    /// Most to least wanted: the cheapest that sees pictures well enough first.
    static let preferred = ["gpt-6-luna", "gpt-6.1-terra", "gpt-5-mini"]

    /// OpenAI turns gpt-4o, gpt-4.1 and their minis off on 14 January 2027.
    static func isRetiring(_ id: String) -> Bool { id.lowercased().hasPrefix("gpt-4") }

    /// The models to try, in order: the one chosen, then the preferred ones a
    /// key may use instead. A retiring choice comes last, for a key that has
    /// nothing newer.
    static func order(chosen: String) -> [String] {
        let rest = preferred.filter { $0 != chosen }
        if chosen.isEmpty { return rest }
        return isRetiring(chosen) ? rest + [chosen] : [chosen] + rest
    }

    /// Models that answer chat with text: GPT and the o series, not audio,
    /// speech, images, embeddings, search or moderation.
    static func isChatModel(_ id: String) -> Bool {
        let id = id.lowercased()
        guard id.hasPrefix("gpt-") || id.range(of: #"^o\d"#, options: .regularExpression) != nil else { return false }
        let other = ["audio", "realtime", "tts", "transcribe", "image", "search", "embedding", "moderation",
                     "instruct", "codex", "computer-use", "deep-research", "dall-e", "whisper"]
        return !other.contains { id.contains($0) }
    }

    /// The chat models in a `/v1/models` reply, by name.
    static func chatModels(from data: Data) -> [String] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = object["data"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["id"] as? String }.filter(isChatModel).sorted()
    }

    /// The first preferred model the key can use, else the first chat model
    /// that stays, else any.
    static func defaultModel(among models: [String]) -> String? {
        preferred.first(where: models.contains) ?? models.first { !isRetiring($0) } ?? models.first
    }

    /// Reasoning models (GPT-5 and later, the o series) take an effort and
    /// refuse a temperature; the chat snapshots aren't among them.
    static func isReasoning(_ model: String) -> Bool {
        let model = model.lowercased()
        guard !model.contains("chat") else { return false }
        return model.range(of: #"^(o\d|gpt-([5-9]|\d\d))"#, options: .regularExpression) != nil
    }

    // MARK: Request

    /// A Chat Completions body: the instructions, then the text and the
    /// pictures, at `detail` ("low" or "high"). `json` asks for one object.
    static func body(model: String, instructions: String, text: String, jpegs: [Data] = [], detail: String = "low",
                     json: Bool, long: Bool = false) -> Data {
        var content: [[String: Any]] = [["type": "text", "text": text]]
        for jpeg in jpegs {
            content.append(["type": "image_url",
                            "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString(), "detail": detail]])
        }
        var body: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": instructions], ["role": "user", "content": content]],
            "max_completion_tokens": isReasoning(model) ? (long ? 9000 : 4000) : (long ? 2400 : 600),
        ]
        if isReasoning(model) { body["reasoning_effort"] = "low" }
        if json { body["response_format"] = ["type": "json_object"] }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    /// The first choice's text.
    static func reply(from data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Failures

    static let noKey = "Add your OpenAI key in Zenith → iPhone & Watch → GPT first."
    static let offline = "Your Mac couldn't reach OpenAI. Check its connection."
    static let empty = "GPT answered with nothing usable. Try again."

    /// One line for a failed request, from OpenAI's status and message.
    static func failure(status: Int, data: Data) -> String {
        let message = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
            .flatMap { $0["error"] as? [String: Any] }
            .flatMap { $0["message"] as? String }
        switch status {
        case 401: return "OpenAI turned the key down. Check it in Zenith → iPhone & Watch → GPT."
        case 403: return "This key can't use that model. Pick another in Zenith → iPhone & Watch → GPT."
        case 404: return "That model isn't there any more. Pick another in Zenith → iPhone & Watch → GPT."
        case 429:
            if message?.localizedCaseInsensitiveContains("quota") == true {
                return "The OpenAI account is out of credit."
            }
            return "OpenAI is busy right now. Try again in a moment."
        case 500...599: return "OpenAI had a problem. Try again in a moment."
        default:
            guard let message, !message.isEmpty else { return "OpenAI said no (\(status))." }
            return message.count > 160 ? String(message.prefix(159)) + "…" : message
        }
    }

    // MARK: The day in words

    /// For the Today page: the recap's lines become a short paragraph.
    static func storyInstructions(language: Language) -> String {
        """
        You turn someone's day, given as a few lines of numbers from their Mac (coding time, deploys, \
        commits, photos, exports, AI agent turns), into a short note to them. Three sentences at most, \
        warm and plain, second person, specific to the numbers given. Never invent activities or numbers \
        that aren't there. No greeting, no sign-off, no emoji, no lists. Write in \(language.name).
        """
    }
}
