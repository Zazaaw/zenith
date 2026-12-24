// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: asks OpenAI with the person's key, only when something was
/// tapped. Nothing here runs on a timer. Answers come back on the main queue.
enum ZenithGPT {
    typealias Done = (Result<String, Failure>) -> Void

    struct Failure: Error, Equatable {
        let line: String
        /// OpenAI's status, when it answered.
        var status: Int?
    }

    static var hasKey: Bool { key != nil }

    private static var key: String? { ZenithSecretStore.read(ZenithGPTDefaults.secret) }

    /// The model asked, or the default for a key saved before a model was chosen.
    static var model: String {
        let stored = UserDefaults.standard.string(forKey: ZenithGPTDefaults.model) ?? ""
        return stored.isEmpty ? ZenithGPTSupport.preferred[0] : stored
    }

    // MARK: Key

    /// Checks the key with OpenAI (it lists the models it may use), keeps it,
    /// and picks a model if none is chosen yet. `done` gets the chat models.
    static func save(key value: String, done: @escaping (Result<[String], Failure>) -> Void) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ZenithGPTSupport.isPlausibleKey(value) else {
            done(.failure(Failure(line: "That doesn't look like an OpenAI key (they start with sk-).")))
            return
        }
        models(key: value) { result in
            guard case .success(let models) = result else { done(result); return }
            guard ZenithSecretStore.save(value, as: ZenithGPTDefaults.secret) else {
                done(.failure(Failure(line: "Zenith couldn't keep the key on this Mac.")))
                return
            }
            let stored = UserDefaults.standard.string(forKey: ZenithGPTDefaults.model) ?? ""
            if stored.isEmpty || !models.contains(stored), let pick = ZenithGPTSupport.defaultModel(among: models) {
                UserDefaults.standard.set(pick, forKey: ZenithGPTDefaults.model)
            }
            done(.success(models))
        }
    }

    static func removeKey() {
        ZenithSecretStore.delete(ZenithGPTDefaults.secret)
    }

    /// The chat models the saved key may use.
    static func models(done: @escaping (Result<[String], Failure>) -> Void) {
        guard let key else { done(.failure(Failure(line: ZenithGPTSupport.noKey))); return }
        models(key: key, done: done)
    }

    private static func models(key: String, done: @escaping (Result<[String], Failure>) -> Void) {
        var request = URLRequest(url: ZenithGPTSupport.models, timeoutInterval: 20)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        send(request) { result in
            done(result.flatMap { data in
                let models = ZenithGPTSupport.chatModels(from: data)
                return models.isEmpty ? .failure(Failure(line: "This key can't use any chat model.")) : .success(models)
            })
        }
    }

    // MARK: Asking

    /// One question: instructions, text, and pictures; `model` instead of the chosen one.
    static func ask(instructions: String, text: String, jpegs: [Data] = [], detail: String = "low", model: String? = nil,
                    json: Bool = false, done: @escaping Done) {
        guard let key else { done(.failure(Failure(line: ZenithGPTSupport.noKey))); return }
        var request = URLRequest(url: ZenithGPTSupport.completions, timeoutInterval: ZenithGPTSupport.timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = ZenithGPTSupport.body(model: model ?? self.model, instructions: instructions, text: text,
                                                 jpegs: jpegs, detail: detail, json: json)
        send(request) { result in
            done(result.flatMap { data in
                ZenithGPTSupport.reply(from: data).map { .success($0) } ?? .failure(Failure(line: ZenithGPTSupport.empty))
            })
        }
    }

    private static func send(_ request: URLRequest, done: @escaping (Result<Data, Failure>) -> Void) {
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let result: Result<Data, Failure>
            if let status = (response as? HTTPURLResponse)?.statusCode {
                result = (200..<300).contains(status)
                    ? .success(data ?? Data())
                    : .failure(Failure(line: ZenithGPTSupport.failure(status: status, data: data ?? Data()), status: status))
            } else {
                result = .failure(Failure(line: ZenithGPTSupport.offline))
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }
}
