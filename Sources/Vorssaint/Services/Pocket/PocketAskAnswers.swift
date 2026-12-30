// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Pocket Camera's questions about a picture, answered with the
/// Mac's OpenAI key (`ZenithGPT`). The phone asks only when tapped; the
/// picture goes to OpenAI and nowhere else, and isn't kept.
///
/// Framing (`.shot`) goes at high detail, with a gridded copy to read the
/// edges off; captions go small.
enum PocketAskAnswers {
    static func answer(_ ask: PocketAsk, done: @escaping (PocketFilesReply.Body) -> Void) {
        if ask.kind == .meeting { meeting(ask, done: done); return }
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
        ZenithGPT.ask(instructions: instructions, text: text, jpegs: jpegs, detail: framing ? "high" : "low", json: true) { result in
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

    /// A meeting's words, without its sound: nothing of them is kept here.
    private static func meeting(_ ask: PocketAsk, done: @escaping (PocketFilesReply.Body) -> Void) {
        guard let text = ask.text, !text.isEmpty, text.utf8.count <= PocketMeetingFormat.maxBytes + 1000 else {
            done(.failed("That meeting is too long to read at once."))
            return
        }
        let language = ZenithGPTSupport.Language.current()
        ZenithGPT.ask(instructions: PocketMeetingFormat.instructions(language: language.name), text: text, json: true, long: true) { result in
            switch result {
            // An answer with nothing in it: the meeting had nothing to note.
            case .success(let reply): done(.answer(PocketAskFormat.parse(reply, kind: .meeting, looks: []) ?? PocketAnswer(meeting: PocketMeetingNotes())))
            case .failure(let failure): done(.failed(failure.line))
            }
        }
    }
}
