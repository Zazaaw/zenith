// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, GPT. The person's own OpenAI key
/// (checked with OpenAI, then kept by `ZenithSecretStore`), the model, and
/// the language answers come in. GPT is asked only when something is tapped.
struct PocketGPTSection: View {
    // Written straight to UserDefaults by the menus' buttons, which is what
    // ZenithGPT reads; the menus only mirror it.
    @State private var model = ZenithGPT.model
    @State private var language = ZenithGPTSupport.Language.current()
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
                ZenithRow("Model", info: "Small models answer faster and cost less.") {
                    Menu {
                        ForEach(choices, id: \.self) { name in
                            Button { choose(model: name) } label: {
                                if name == model { Label(name, systemImage: "checkmark") } else { Text(name) }
                            }
                        }
                    } label: {
                        Text(model)
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }
                ZenithRow("Answers in") {
                    Menu {
                        ForEach(ZenithGPTSupport.Language.allCases) { option in
                            Button { choose(language: option) } label: {
                                if option == language { Label(option.label, systemImage: "checkmark") } else { Text(option.label) }
                            }
                        }
                    } label: {
                        Text(language.label)
                    }
                    .menuStyle(.button)
                    .fixedSize()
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

    /// The key's models that stay, with the chosen one first seen even before the list arrives.
    private var choices: [String] {
        let models = models.filter { !ZenithGPTSupport.isRetiring($0) }
        return models.contains(model) ? models : [model] + models
    }

    private func choose(model name: String) {
        UserDefaults.standard.set(name, forKey: ZenithGPTDefaults.model)
        model = name
    }

    private func choose(language option: ZenithGPTSupport.Language) {
        UserDefaults.standard.set(option.rawValue, forKey: ZenithGPTDefaults.language)
        language = option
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
                model = ZenithGPT.model
            case .failure(let failure):
                problem = failure.line
            }
        }
    }

    private func loadModels() {
        hasKey = ZenithGPT.hasKey
        model = ZenithGPT.model
        language = ZenithGPTSupport.Language.current()
        guard hasKey, models.isEmpty else { return }
        ZenithGPT.models { result in
            if case .success(let list) = result { models = list }
        }
    }
}
