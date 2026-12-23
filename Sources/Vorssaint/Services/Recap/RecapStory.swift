// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the day in words. Tapping Tell my day on the Today page sends
/// the recap's plain lines (the same text Copy as text gives, no project
/// names) to GPT with the person's key, and shows the few sentences it
/// writes instead of the cards. Asked only on that tap; kept for the day,
/// so tapping again flips back and forth without asking twice.
final class RecapStory: ObservableObject {
    static let shared = RecapStory()

    enum State: Equatable {
        case none, asking, told(String), failed(String)
    }

    @Published private(set) var state = State.none
    /// Whether the page shows the story instead of the cards.
    @Published private(set) var showing = false
    private var day: String?

    private init() {}

    /// The band's button: shows today's story, asking for it the first time.
    func toggle(now: Date = Date()) {
        if showing { showing = false; return }
        let today = RecapSchedule.dayKey(now)
        if day != today { state = .none }
        showing = true
        if case .told = state { return }
        tell(now: now)
    }

    /// Asks again, for a fresh take on the same day.
    func retell(now: Date = Date()) { tell(now: now) }

    func hide() { showing = false }

    private func tell(now: Date) {
        guard state != .asking else { return }
        guard ZenithGPT.hasKey else { state = .failed(ZenithGPTSupport.noKey); return }
        let today = RecapSchedule.dayKey(now)
        day = today
        state = .asking
        let instructions = ZenithGPTSupport.storyInstructions(language: .current())
        ZenithGPT.ask(instructions: instructions, text: RecapService.shared.summaryText(now: now)) { [weak self] result in
            guard let self, self.day == today else { return }
            switch result {
            case .success(let text): self.state = .told(text)
            case .failure(let failure): self.state = .failed(failure.line)
            }
        }
    }
}
