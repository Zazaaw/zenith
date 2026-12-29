// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// What the Live Activity shows, on plain values: Claude Code's turn, or the
/// Mac's timer. The card redraws by itself only where iOS lets it (a clock
/// counting); everything else is as of the last update, so it knows when it
/// has gone quiet and says so instead of pretending.
public struct PocketCard: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case claude, timer }
    public enum Face: String, Codable, Sendable {
        case working, stopping, asks, finished, stopped
        case running, paused, over
        /// The Mac hasn't been heard for a while.
        case quiet
    }

    public var face: Face
    /// "Claude in swift", "Timer on your Mac".
    public var who: String
    /// "Working", "Needs you", the timer's label.
    public var status: String
    public var title: String
    public var detail: String?
    /// Counts up from here (a turn).
    public var since: Date?
    /// Counts down to here (the timer), out of `total` seconds.
    public var endsAt: Date?
    public var left: TimeInterval?
    public var total: TimeInterval?
    /// What Allow and Deny answer; nil when only the Mac can.
    public var questionID: String?
    /// The Mac lets the phone stop this turn.
    public var canStop = false
    public var heardAt: Date

    init(face: Face, who: String, status: String, title: String, heardAt: Date) {
        self.face = face; self.who = who; self.status = status; self.title = title; self.heardAt = heardAt
    }

    public var tone: PocketTone {
        switch face {
        case .working, .stopping: return .progress
        case .asks: return .attention
        case .finished, .running, .over: return .good
        case .stopped, .paused, .quiet: return .quiet
        }
    }

    /// A card says it lost touch after this long without the Mac.
    public static let quietAfter: TimeInterval = PocketPresentation.offlineAfter

    /// When iOS should redraw it as stale.
    public var staleAt: Date? {
        switch face {
        case .working, .stopping, .asks: return heardAt.addingTimeInterval(Self.quietAfter)
        case .running: return endsAt?.addingTimeInterval(1)
        default: return nil
        }
    }

    // MARK: Claude

    /// The session to follow from the Lock Screen: the one that asks, else
    /// the one that works.
    public static func session(_ state: PocketMacState) -> PocketClaude.Session? {
        let sessions = state.claude?.sessions ?? []
        return sessions.first { question($0, state) != nil } ?? sessions.first { $0.state == .working }
    }

    static func question(_ session: PocketClaude.Session, _ state: PocketMacState) -> PocketMacState.AgentQuestion? {
        state.questions.first { $0.id.hasPrefix(session.id + "@") }
    }

    /// One turn of a session, so a Stop asked for here is remembered for it.
    public static func turn(_ session: PocketClaude.Session) -> String {
        "\(session.id) \(Int(session.turnStartedAt?.timeIntervalSince1970 ?? 0))"
    }

    /// nil once the session is gone: the card ends.
    public static func claude(_ state: PocketMacState, sessionID: String, stopped: String?, heardAt: Date, hides: Bool) -> PocketCard? {
        guard let session = state.claude?.sessions.first(where: { $0.id == sessionID }) else { return nil }
        let who = hides ? "Claude" : "Claude in \(session.project)"
        let asked = stopped == turn(session)
        if let question = question(session, state) {
            var card = PocketCard(face: .asks, who: who, status: "Needs you", title: hides ? "It has a question" : ask(question), heardAt: heardAt)
            card.detail = hides ? nil : question.detail.isEmpty ? question.tool : question.detail
            card.questionID = question.answerable == true ? question.id : nil
            return card
        }
        if session.state == .working || session.state == .asking {
            var card = PocketCard(face: asked ? .stopping : .working, who: who, status: asked ? "Stopping" : "Working",
                                  title: asked ? "Stops at its next step" : hides ? "On its turn" : capital(PocketPresentation.claudeActivity(session.steps.last)),
                                  heardAt: heardAt)
            card.since = session.turnStartedAt
            card.canStop = state.claude?.canStop == true && !asked
            if !hides { card.detail = before(session.steps) }
            return card
        }
        let files = session.filesChanged == 0 ? "no files changed"
            : PocketRecapPresentation.count(session.filesChanged, "file changed", "files changed")
        var card = PocketCard(face: asked ? .stopped : .finished, who: who, status: asked ? "Stopped" : "Finished",
                              title: "You stopped this turn", heardAt: heardAt)
        if !asked {
            card.title = "Done"
            if let started = session.turnStartedAt, let ended = session.waitingSince {
                card.title += " in " + PocketAlerts.minutes(ended.timeIntervalSince(started))
            }
        }
        card.detail = hides ? nil : files
        return card
    }

    /// "after build.sh, Read": what the turn did just before.
    static func before(_ steps: [PocketClaude.Step]) -> String? {
        var names: [String] = []
        for step in steps.dropLast().reversed() {
            let name = step.target.flatMap { $0.isEmpty ? nil : $0 } ?? step.tool
            if !names.contains(name) { names.append(name) }
            if names.count == 2 { break }
        }
        return names.isEmpty ? nil : "after " + names.joined(separator: ", ")
    }

    static func ask(_ question: PocketMacState.AgentQuestion) -> String {
        switch question.tool {
        case "Bash": return "Run this command?"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Change this file?"
        case "Read": return "Read this file?"
        case "WebFetch": return "Open this page?"
        case "AskUserQuestion": return "Claude has a question"
        default: return "Use \(question.tool)?"
        }
    }

    // MARK: The timer

    /// nil once no timer runs. `total` is the longest it was seen, since the
    /// Mac tells what is left, not how long it was set for.
    public static func timer(_ state: PocketMacState, total: TimeInterval?, heardAt: Date, now: Date) -> PocketCard? {
        guard let timer = state.tools?.timer else { return nil }
        var card = PocketCard(face: .over, who: "Timer on your Mac", status: "Done", title: timer.label, heardAt: heardAt)
        guard timer.paused || timer.endsAt != nil else { return card }
        let left = max(0, timer.paused ? timer.remaining ?? 0 : timer.endsAt?.timeIntervalSince(now) ?? 0)
        card.left = left
        card.total = max(total ?? 0, left, 1)
        card.status = timer.label
        if timer.paused {
            card.face = .paused
            card.title = "Paused"
        } else if left > 0 {
            card.face = .running
            card.title = "Time left"
            card.endsAt = timer.endsAt
        } else {
            card.title = "Time's up"
            card.status = "Done"
        }
        return card
    }

    // MARK: Stale

    /// The card when iOS marks it stale: the timer ran out, or the Mac went quiet.
    public func stale(timeZone: TimeZone = .current) -> PocketCard {
        var card = self
        switch face {
        case .running:
            card.face = .over
            card.title = "Time's up"
            card.status = "Done"
            card.endsAt = nil
        case .working, .stopping, .asks:
            card.face = .quiet
            card.status = "Not live"
            card.title = face == .asks ? "Was waiting for you" : "Was " + title.prefix(1).lowercased() + title.dropFirst()
            if face == .stopping || title == "On its turn" { card.title = "Was working" }
            card.detail = "last heard at " + PocketWidgetPresentation.clock(heardAt, timeZone: timeZone)
            card.since = nil
            card.questionID = nil
        default: break
        }
        return card
    }

    static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
