// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketKickoffTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func task(_ id: String, _ state: PocketClaude.Kickoff.State, ended: TimeInterval? = nil,
                      started: TimeInterval? = nil) -> PocketClaude.Kickoff {
        PocketClaude.Kickoff(id: id, projectID: "p1", project: "zenith", text: "Fix the tests", state: state,
                             createdAt: now.addingTimeInterval(-3600), startedAt: started.map { now.addingTimeInterval($0) },
                             endedAt: ended.map { now.addingTimeInterval($0) })
    }

    @Test func commandsRoundTrip() throws {
        let commands: [PocketCommand] = [
            .claudeStart(projectID: "abc", text: "Run the tests", queue: true, photoSlot: 2),
            .claudeStart(projectID: "abc", text: "Run the tests", queue: false, photoSlot: nil),
            .claudeStop(sessionID: "s-1"), .claudeCancelTask(id: "t-1"), .setOvernight(true),
        ]
        for command in commands {
            let back = try JSONDecoder().decode(PocketCommand.self, from: JSONEncoder().encode(command))
            #expect(back == command)
        }
    }

    @Test func olderStatesStillRead() throws {
        // A question and a Claude part from a Zenith before Kickoff.
        let question = #"{"id":"s@1","project":"zenith","tool":"Bash","detail":"git","askedAt":0}"#
        let decoded = try JSONDecoder().decode(PocketMacState.AgentQuestion.self, from: Data(question.utf8))
        #expect(decoded.answerable == nil && decoded.answerDeadline == nil)
        let claude = #"{"sessions":[],"away":false}"#
        let part = try JSONDecoder().decode(PocketClaude.self, from: Data(claude.utf8))
        #expect(part.projects == nil && part.kickoffs == nil && part.overnight == nil && part.canStop == nil)
    }

    @Test func kickoffNeedsSomethingWithinTheLimit() {
        #expect(!PocketPresentation.kickoffFits("   \n"))
        #expect(PocketPresentation.kickoffFits("Add a dark mode"))
        #expect(!PocketPresentation.kickoffFits(String(repeating: "a", count: PocketPresentation.kickoffLimit + 1)))
    }

    @Test func blockersSayWhatToTurnOn() {
        var claude = PocketClaude()
        #expect(PocketPresentation.kickoffBlocker(claude, reachable: false)?.contains("out of reach") == true)
        #expect(PocketPresentation.kickoffBlocker(claude, reachable: true)?.contains("Let the phone start") == true)
        claude.projects = []
        #expect(PocketPresentation.kickoffBlocker(claude, reachable: true)?.contains("lately") == true)
        claude.projects = [.init(id: "p1", name: "zenith", lastUsed: now)]
        #expect(PocketPresentation.kickoffBlocker(claude, reachable: true) == nil)
    }

    @Test func openTasksComeFirstThenTheLatestFinished() {
        var claude = PocketClaude()
        claude.kickoffs = [task("old", .done, ended: -7200), task("q", .queued), task("new", .failed, ended: -60),
                           task("run", .running, started: -300)]
        #expect(PocketPresentation.kickoffRows(claude).map(\.id) == ["q", "run", "new", "old"])
        #expect(PocketPresentation.kickoffRows(claude, limit: 2).map(\.id) == ["q", "run"])
    }

    @Test func linesSayWhereATaskIs() {
        #expect(PocketPresentation.kickoffLine(task("a", .running, started: -300), now: now) == "Claude is on it · 5m")
        #expect(PocketPresentation.kickoffLine(task("a", .done, ended: -240), now: now) == "Done · 4m ago")
        var waiting = task("a", .waitingForLimit)
        waiting.startsAt = now.addingTimeInterval(3600)
        #expect(PocketPresentation.kickoffLine(waiting, now: now).hasSuffix("when your limit renews"))
        #expect(PocketPresentation.kickoffLine(waiting, now: now).hasPrefix("Starts in"))
    }

    @Test func overnightAndSummary() {
        var claude = PocketClaude()
        claude.kickoffs = [task("q", .queued), task("d", .done, ended: -60), task("f", .failed, ended: -30)]
        #expect(PocketPresentation.overnightCaption(claude).hasPrefix("Keeps your Mac awake"))
        claude.overnight = true
        #expect(PocketPresentation.overnightCaption(claude) == "Overnight is on · 1 to go")
        #expect(PocketPresentation.kickoffSummary(claude, since: now.addingTimeInterval(-3600)) == "1 task done, 1 couldn't finish")
        #expect(PocketPresentation.kickoffSummary(claude, since: now) == nil)
    }

    @Test func questionsAnsweredOnlyWhenTheHookWaits() {
        var question = PocketMacState.AgentQuestion(id: "s@1", project: "zenith", tool: "Bash", detail: "git push", askedAt: now)
        #expect(PocketPresentation.answerBlocker(question, reachable: true, now: now)?.contains("on your Mac") == true)
        question.answerable = true
        question.answerDeadline = now.addingTimeInterval(60)
        #expect(PocketPresentation.answerBlocker(question, reachable: true, now: now) == nil)
        #expect(PocketPresentation.answerBlocker(question, reachable: false, now: now) != nil)
        #expect(PocketPresentation.answerBlocker(question, reachable: true, now: now.addingTimeInterval(61)) != nil)
        #expect(PocketPresentation.questionTitle(question) == "Run a command?")
        question.tool = "mcp__github__create_pr"
        #expect(PocketPresentation.questionTitle(question) == "Use a connected tool?")
    }
}
