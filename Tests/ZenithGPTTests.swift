// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the OpenAI key's pure part. Which models count as chat and
/// which is picked, the request body for reasoning and plain models, reading
/// a reply, and failures in one line. No network.
enum ZenithGPTTests {
    static func run(_ suite: TestSuite) {
        suite.run("gpt: keys") {
            suite.expect(ZenithGPTSupport.isPlausibleKey("sk-proj-" + String(repeating: "a1_", count: 10)), "a project key")
            suite.expect(!ZenithGPTSupport.isPlausibleKey("sk-short"), "too short")
            suite.expect(!ZenithGPTSupport.isPlausibleKey("pk-" + String(repeating: "a", count: 30)), "wrong prefix")
            suite.expect(!ZenithGPTSupport.isPlausibleKey("sk-" + String(repeating: "a", count: 20) + " b"), "a space")
        }
        suite.run("gpt: models") {
            let json = #"{"data": [{"id": "gpt-4o-mini"}, {"id": "gpt-4o-mini-tts"}, {"id": "o3"}, {"id": "text-embedding-3-small"}, {"id": "gpt-5-mini"}, {"id": "gpt-image-1"}, {"id": "dall-e-3"}]}"#
            let models = ZenithGPTSupport.chatModels(from: Data(json.utf8))
            suite.expect(models == ["gpt-4o-mini", "gpt-5-mini", "o3"], "chat models only, sorted: \(models)")
            suite.expect(ZenithGPTSupport.defaultModel(among: models) == "gpt-5-mini", "the preferred one")
            suite.expect(ZenithGPTSupport.defaultModel(among: ["o3"]) == "o3", "else the first")
            suite.expect(ZenithGPTSupport.defaultModel(among: []) == nil, "none")
            suite.expect(ZenithGPTSupport.chatModels(from: Data("nope".utf8)).isEmpty, "not JSON")
        }
        suite.run("gpt: request body") {
            func object(_ data: Data) -> [String: Any] {
                (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            }
            let reasoning = object(ZenithGPTSupport.body(model: "gpt-5-mini", instructions: "i", text: "t",
                                                         jpeg: Data([0xFF, 0xD8]), json: true))
            suite.expect(reasoning["reasoning_effort"] as? String == "low", "an effort for GPT-5")
            suite.expect(reasoning["temperature"] == nil, "no temperature")
            suite.expect((reasoning["response_format"] as? [String: Any])?["type"] as? String == "json_object", "JSON asked")
            let messages = reasoning["messages"] as? [[String: Any]] ?? []
            let content = messages.last?["content"] as? [[String: Any]] ?? []
            let url = (content.last?["image_url"] as? [String: Any])?["url"] as? String ?? ""
            suite.expect(url == "data:image/jpeg;base64,/9g=", "the picture inline: \(url)")
            let plain = object(ZenithGPTSupport.body(model: "gpt-4o-mini", instructions: "i", text: "t", jpeg: nil, json: false))
            suite.expect(plain["reasoning_effort"] == nil, "no effort for 4o")
            suite.expect(plain["response_format"] == nil, "plain text")
            suite.expect((plain["messages"] as? [[String: Any]])?.last.flatMap { $0["content"] as? [[String: Any]] }?.count == 1,
                         "text only")
            suite.expect(!ZenithGPTSupport.isReasoning("gpt-5-chat-latest"), "the chat snapshot isn't reasoning")
            suite.expect(ZenithGPTSupport.isReasoning("o4-mini"), "o series")
        }
        suite.run("gpt: replies and failures") {
            let reply = #"{"choices": [{"message": {"role": "assistant", "content": "  Hello  "}}]}"#
            suite.expect(ZenithGPTSupport.reply(from: Data(reply.utf8)) == "Hello", "the text, trimmed")
            suite.expect(ZenithGPTSupport.reply(from: Data(#"{"choices": []}"#.utf8)) == nil, "no choice")
            let quota = #"{"error": {"message": "You exceeded your current quota."}}"#
            suite.expect(ZenithGPTSupport.failure(status: 429, data: Data(quota.utf8)).contains("credit"), "out of credit")
            suite.expect(ZenithGPTSupport.failure(status: 429, data: Data()).contains("busy"), "rate limited")
            suite.expect(ZenithGPTSupport.failure(status: 401, data: Data()).contains("key"), "a bad key")
            let odd = #"{"error": {"message": "Odd thing."}}"#
            suite.expect(ZenithGPTSupport.failure(status: 400, data: Data(odd.utf8)) == "Odd thing.", "OpenAI's own line")
            suite.expect(ZenithGPTSupport.storyInstructions(language: .indonesian).contains("Indonesian"), "the language")
        }
    }
}
