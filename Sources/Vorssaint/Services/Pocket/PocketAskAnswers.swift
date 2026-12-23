// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Pocket Camera's questions about a picture, answered with the
/// Mac's OpenAI key (`ZenithGPT`). The phone asks only when tapped; the
/// picture goes to OpenAI and nowhere else, and isn't kept.
enum PocketAskAnswers {
    static func answer(_ ask: PocketAsk, done: @escaping (PocketFilesReply.Body) -> Void) {
        guard !ask.jpeg.isEmpty, ask.jpeg.count <= PocketAsk.maxBytes else {
            done(.failed("That picture is too big to ask about."))
            return
        }
        let looks = Array(ask.looks.prefix(60))
        let language = ZenithGPTSupport.Language.current()
        let instructions = PocketAskFormat.instructions(ask.kind, looks: looks, language: language.name, aspect: ask.aspect)
        let text = ask.kind == .shot ? "The viewfinder now." : "The photo."
        ZenithGPT.ask(instructions: instructions, text: text, jpeg: ask.jpeg, json: true) { result in
            switch result {
            case .success(let reply):
                if let answer = PocketAskFormat.parse(reply, kind: ask.kind, looks: looks) {
                    done(.answer(answer))
                } else {
                    done(.failed(ZenithGPTSupport.empty))
                }
            case .failure(let failure):
                done(.failed(failure.line))
            }
        }
    }
}
