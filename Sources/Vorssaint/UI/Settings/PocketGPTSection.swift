// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, GPT. The person's own OpenAI key
/// (checked with OpenAI, then kept by `ZenithSecretStore`), the model, and
/// the language answers come in. GPT is asked only when something is tapped.
struct PocketGPTSection: View {
    @AppStorage(ZenithGPTDefaults.model) private var model = ""
    @AppStorage(ZenithGPTDefaults.language) private var language = ZenithGPTSupport.Language.indonesian.rawValue
    @State private var hasKey = ZenithGPT.hasKey
    @State private var draft = ""
    @State private var checking = false
    @State private var problem: String?
    @State private var models: [String] = []

    private static let footer = "Your own OpenAI key, kept on this Mac only; the phone never holds it. "
        + "GPT is asked only when you tap: the sparkle in Pocket Camera, Caption in its gallery, and "
        + "Tell my day on the island's Today page. Pictures go to OpenAI small and aren't kept. "
        + "OpenAI bills the key's account."

    var body: some View {
        ZenithSection("GPT", footer: Self.footer) {
            if hasKey {
                ZenithRow("OpenAI key", essential: "Saved on this Mac", button: "Remove") {
                    ZenithGPT.removeKey()
                    hasKey = false
                    models = []
                    problem = nil
                }
                ZenithRow("Model", selection: $model, info: "Small models answer faster and cost less.") {
                    ForEach(choices, id: \.self) { Text($0).tag($0) }
                }
                ZenithRow("Answers in", selection: $language) {
                    ForEach(ZenithGPTSupport.Language.allCases) { Text($0.label).tag($0.rawValue) }
                }
            } else {
                keyRow
            }
            if checking {
                ZenithRowStatus(text: "Checking the key with OpenAI…", symbol: "hourglass", color: Color.secondary)
            } else if let problem {
                ZenithRowStatus(text: problem, symbol: "exclamationmark.triangle.fill", color: ZenithStatus.error)
            }
        }
        .onAppear(perform: loadModels)
    }

    /// The key's models, with the chosen one first seen even before the list arrives.
    private var choices: [String] {
        let current = model.isEmpty ? ZenithGPT.model : model
        return models.contains(current) ? models : [current] + models
    }

    private var keyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("OpenAI key").font(ZenithType.rowTitle)
            HStack(spacing: 8) {
                SecureField("sk-…", text: $draft, prompt: Text("sk-…"))
                    .textFieldStyle(.roundedBorder)
                    .font(ZenithType.mono(12))
                    .onSubmit(save)
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(checking || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.vertical, 8)
    }

    private func save() {
        guard !checking else { return }
        checking = true
        problem = nil
        ZenithGPT.save(key: draft) { result in
            checking = false
            switch result {
            case .success(let list):
                draft = ""
                hasKey = true
                models = list
                model = UserDefaults.standard.string(forKey: ZenithGPTDefaults.model) ?? model
            case .failure(let failure):
                problem = failure.line
            }
        }
    }

    private func loadModels() {
        hasKey = ZenithGPT.hasKey
        guard hasKey, models.isEmpty else { return }
        ZenithGPT.models { result in
            if case .success(let list) = result { models = list }
        }
    }
}
