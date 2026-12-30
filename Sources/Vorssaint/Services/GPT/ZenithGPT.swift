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

    /// Models this key was turned down for, not asked again until Zenith restarts.
    private static var refused: Set<String> = []

    private static var order: [String] {
        let all = ZenithGPTSupport.order(chosen: UserDefaults.standard.string(forKey: ZenithGPTDefaults.model) ?? "")
        let left = all.filter { !refused.contains($0) }
        return left.isEmpty ? all : left
    }

    /// The model asked: the one chosen, or the default when none is or the
    /// chosen one is being turned off.
    static var model: String { order[0] }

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
            refused = []
            if stored.isEmpty || !models.contains(stored) || ZenithGPTSupport.isRetiring(stored), let pick = ZenithGPTSupport.defaultModel(among: models) {
                UserDefaults.standard.set(pick, forKey: ZenithGPTDefaults.model)
            }
            done(.success(models))
        }
    }

    static func removeKey() {
        ZenithSecretStore.delete(ZenithGPTDefaults.secret)
        refused = []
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

    /// One question: instructions, text, and pictures. A key that can't use
    /// the model is asked again with the next one. `long`: a whole meeting to read.
    static func ask(instructions: String, text: String, jpegs: [Data] = [], detail: String = "low",
                    json: Bool = false, long: Bool = false, done: @escaping Done) {
        ask(order, instructions: instructions, text: text, jpegs: jpegs, detail: detail, json: json, long: long, done: done)
    }

    private static func ask(_ models: [String], instructions: String, text: String, jpegs: [Data], detail: String,
                            json: Bool, long: Bool, done: @escaping Done) {
        guard let key else { done(.failure(Failure(line: ZenithGPTSupport.noKey))); return }
        var request = URLRequest(url: ZenithGPTSupport.completions, timeoutInterval: long ? ZenithGPTSupport.longTimeout : ZenithGPTSupport.timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = ZenithGPTSupport.body(model: models[0], instructions: instructions, text: text,
                                                 jpegs: jpegs, detail: detail, json: json, long: long)
        send(request) { result in
            if case .failure(let failure) = result, let status = failure.status, [403, 404].contains(status), models.count > 1 {
                refused.insert(models[0])
                ask(Array(models.dropFirst()), instructions: instructions, text: text, jpegs: jpegs, detail: detail,
                    json: json, long: long, done: done)
                return
            }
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
