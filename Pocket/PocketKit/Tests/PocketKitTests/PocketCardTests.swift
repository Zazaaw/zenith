// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

struct PocketCardTests {
    let now = Date(timeIntervalSince1970: 1_798_510_000)

    private func state(_ session: PocketClaude.Session, questions: [PocketMacState.AgentQuestion] = []) -> PocketMacState {
        var state = PocketMacState(macName: "Mac", questions: questions)
        state.claude = PocketClaude(sessions: [session])
        return state
    }

    private func working() -> PocketClaude.Session {
        .init(id: "s", project: "swift", state: .working, turnStartedAt: now.addingTimeInterval(-724), steps: [
            .init(id: "1", tool: "Read", phase: .done, startedAt: now),
            .init(id: "2", tool: "Bash", target: "build.sh", phase: .done, startedAt: now),
            .init(id: "3", tool: "Bash", target: "python3", phase: .running, startedAt: now),
        ])
    }

    @Test func aTurnFromStartToFinish() throws {
        var session = working()
        var card = try #require(PocketCard.claude(state(session), sessionID: "s", stopped: nil, heardAt: now, hides: false))
        #expect(card.face == .working)
        #expect(card.who == "Claude in swift")
        #expect(card.title == "Running python3")
        #expect(card.detail == "after build.sh, Read")
        #expect(card.since == session.turnStartedAt)
        // What the phone keeps of a state says the same.
        #expect(PocketCard.claude(PocketWidgetPresentation.trimmed(state(session)), sessionID: "s", stopped: nil, heardAt: now, hides: false) == card)
        #expect(!card.canStop)
        var stoppable = state(session)
        stoppable.claude?.canStop = true
        #expect(PocketCard.claude(stoppable, sessionID: "s", stopped: nil, heardAt: now, hides: false)?.canStop == true)

        let question = PocketMacState.AgentQuestion(id: "s@1", project: "swift", tool: "Bash", detail: "./build.sh --test", askedAt: now, answerable: true)
        card = try #require(PocketCard.claude(state(session, questions: [question]), sessionID: "s", stopped: nil, heardAt: now, hides: false))
        #expect(card.face == .asks)
        #expect(card.title == "Run this command?")
        #expect(card.questionID == "s@1")

        session.state = .waiting
        session.waitingSince = now
        session.filesChanged = 4
        card = try #require(PocketCard.claude(state(session), sessionID: "s", stopped: nil, heardAt: now, hides: false))
        #expect(card.title == "Done in 12 minutes")
        #expect(card.detail == "4 files changed")
        #expect(PocketCard.claude(state(session), sessionID: "gone", stopped: nil, heardAt: now, hides: false) == nil)
    }

    @Test func stoppingBelongsToItsTurn() throws {
        var session = working()
        let turn = PocketCard.turn(session)
        #expect(PocketCard.claude(state(session), sessionID: "s", stopped: turn, heardAt: now, hides: false)?.face == .stopping)
        session.state = .waiting
        #expect(PocketCard.claude(state(session), sessionID: "s", stopped: turn, heardAt: now, hides: false)?.face == .stopped)
        session.turnStartedAt = now
        session.state = .working
        #expect(PocketCard.claude(state(session), sessionID: "s", stopped: turn, heardAt: now, hides: false)?.face == .working)
    }

    @Test func hiddenDetailsNameNothing() throws {
        let question = PocketMacState.AgentQuestion(id: "s@1", project: "swift", tool: "Bash", detail: "secret", askedAt: now, answerable: true)
        for state in [state(working()), state(working(), questions: [question])] {
            let card = try #require(PocketCard.claude(state, sessionID: "s", stopped: nil, heardAt: now, hides: true))
            for text in [card.who, card.title, card.detail ?? "", card.stale().title] {
                #expect(!text.contains("swift") && !text.contains("secret") && !text.contains("python3"))
            }
        }
    }

    @Test func aQuietMacIsSaidAndLosesItsAnswer() throws {
        let card = try #require(PocketCard.claude(state(working()), sessionID: "s", stopped: nil, heardAt: now, hides: false))
        let stale = card.stale(timeZone: TimeZone(identifier: "UTC")!)
        #expect(stale.face == .quiet)
        #expect(stale.title == "Was running python3")
        #expect(stale.detail?.hasPrefix("last heard at ") == true)
        #expect(stale.since == nil)
    }

    @Test func theTimerKeepsItsWhole() throws {
        var state = PocketMacState(macName: "Mac")
        #expect(PocketCard.timer(state, total: nil, heardAt: now, now: now) == nil)
        state.tools = PocketTools(timer: .init(label: "Focus", endsAt: now.addingTimeInterval(1452)))
        let running = try #require(PocketCard.timer(state, total: 1500, heardAt: now, now: now))
        #expect(running.face == .running)
        #expect(running.total == 1500)
        #expect(running.status == "Focus")
        #expect(running.stale().face == .over)
        state.tools = PocketTools(timer: .init(label: "Focus", remaining: 600, paused: true))
        let paused = try #require(PocketCard.timer(state, total: running.total, heardAt: now, now: now))
        #expect(paused.face == .paused)
        #expect(paused.left == 600)
        #expect(paused.staleAt == nil)
        state.tools = PocketTools(timer: .init(label: "Focus done"))
        #expect(PocketCard.timer(state, total: 1500, heardAt: now, now: now)?.title == "Focus done")
    }
}
