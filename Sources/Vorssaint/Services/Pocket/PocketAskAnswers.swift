// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Pocket Camera's questions about a picture, answered with the
/// Mac's OpenAI key (`ZenithGPT`). The phone asks only when tapped; the
/// picture goes to OpenAI and nowhere else, and isn't kept.
///
/// Framing (`.shot`) goes to `ZenithGPTSupport.framingModel` at high detail,
/// with a gridded copy to read the edges off; a key that can't use that
/// model falls back to the one chosen. Captions use the chosen model.
enum PocketAskAnswers {
    static func answer(_ ask: PocketAsk, done: @escaping (PocketFilesReply.Body) -> Void) {
        guard !ask.jpeg.isEmpty, ask.jpeg.count <= PocketAsk.maxBytes else {
            done(.failed("That picture is too big to ask about."))
            return
        }
        let looks = Array(ask.looks.prefix(60))
        let language = ZenithGPTSupport.Language.current()
        let framing = ask.kind == .shot
        let grid = framing ? PocketAskGrid.drawn(on: ask.jpeg) : nil
        let instructions = PocketAskFormat.instructions(ask.kind, looks: looks, language: language.name, grid: grid != nil)
        let text = framing ? "The viewfinder now." : "The photo."
        let jpegs = [ask.jpeg] + (grid.map { [$0] } ?? [])
        func asked(_ model: String?, fallback: Bool) {
            ZenithGPT.ask(instructions: instructions, text: text, jpegs: jpegs, detail: framing ? "high" : "low",
                          model: model, json: true) { result in
                switch result {
                case .success(let reply):
                    if let answer = PocketAskFormat.parse(reply, kind: ask.kind, looks: looks) {
                        done(.answer(answer))
                    } else {
                        done(.failed(ZenithGPTSupport.empty))
                    }
                case .failure(let failure):
                    // This key can't use the framing model: the chosen one, then.
                    if fallback, [403, 404].contains(failure.status), ZenithGPT.model != model {
                        asked(nil, fallback: false)
                    } else {
                        done(.failed(failure.line))
                    }
                }
            }
        }
        asked(framing ? ZenithGPTSupport.framingModel : nil, fallback: framing)
    }
}
