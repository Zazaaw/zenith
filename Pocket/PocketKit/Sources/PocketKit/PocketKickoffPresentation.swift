// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Claude from afar, on plain values: Kickoff's tasks and queue, answering
/// Claude Code's permission questions, and stopping a turn.
public extension PocketPresentation {
    /// The longest task Kickoff sends; the Mac checks it again.
    static let kickoffLimit = 4000
    /// Tasks waiting at once on the Mac's queue; the Mac checks it again.
    static let kickoffQueueLimit = 10

    /// Whether a task may be sent: something to do, within the limit.
    static func kickoffFits(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= kickoffLimit
    }

    /// Why Kickoff can't send now; nil when it can.
    static func kickoffBlocker(_ claude: PocketClaude?, reachable: Bool) -> String? {
        if !reachable { return "Your Mac is out of reach. Kickoff works again once Zenith is back." }
        guard let projects = claude?.projects else {
            return "Turn on \u{201C}Let the phone start Claude Code\u{201D} on your Mac: Settings, iPhone & Watch."
        }
        if projects.isEmpty { return "Claude Code hasn't worked in a folder on this Mac lately. Start it there once." }
        return nil
    }

    /// The tasks to show: open ones first in their order, then the latest finished.
    static func kickoffRows(_ claude: PocketClaude?, limit: Int = 6) -> [PocketClaude.Kickoff] {
        let all = claude?.kickoffs ?? []
        let open = all.filter(\.isOpen)
        let closed = all.filter { !$0.isOpen }.sorted { ($0.endedAt ?? $0.createdAt) > ($1.endedAt ?? $1.createdAt) }
        return Array((open + closed).prefix(limit))
    }

    static func kickoffTone(_ state: PocketClaude.Kickoff.State) -> PocketTone {
        switch state {
        case .queued, .waitingForLimit: return .attention
        case .starting: return .progress
        case .running: return .progress
        case .done: return .good
        case .failed: return .alert
        case .cancelled: return .quiet
        }
    }

    /// "Waiting its turn", "Starts at 03:10, when your limit renews", "Working · 4m".
    static func kickoffLine(_ task: PocketClaude.Kickoff, now: Date) -> String {
        switch task.state {
        case .queued: return task.note ?? "Waiting its turn"
        case .waitingForLimit:
            if let at = task.startsAt, at > now { return "Starts \(countdown(to: at, now: now)), when your limit renews" }
            return "Starts when your limit renews"
        case .starting: return "Starting on your Mac"
        case .running:
            guard let started = task.startedAt else { return "Claude is on it" }
            let minutes = max(0, Int(now.timeIntervalSince(started) / 60))
            return minutes < 1 ? "Claude is on it" : "Claude is on it · \(duration(minutes: minutes))"
        case .done: return "Done" + (task.endedAt.map { " · " + ago($0, now: now) } ?? "")
        case .failed: return task.note ?? "Couldn't start"
        case .cancelled: return task.note ?? "Cancelled"
        }
    }

    /// "Overnight is on · 3 to go".
    static func overnightCaption(_ claude: PocketClaude?) -> String {
        let left = (claude?.kickoffs ?? []).filter(\.isOpen).count
        guard claude?.overnight == true else {
            return "Keeps your Mac awake while the queue has work, and starts what's next when your limit renews."
        }
        return left == 0 ? "Overnight is on. Nothing left in the queue." : "Overnight is on · \(left) to go"
    }

    /// The morning's line: what the queue got through, for StandBy and the tab.
    static func kickoffSummary(_ claude: PocketClaude?, since: Date) -> String? {
        let finished = (claude?.kickoffs ?? []).filter { ($0.endedAt ?? .distantPast) >= since }
        guard !finished.isEmpty else { return nil }
        let done = finished.filter { $0.state == .done }.count
        let failed = finished.filter { $0.state == .failed }.count
        var parts: [String] = []
        if done > 0 { parts.append(done == 1 ? "1 task done" : "\(done) tasks done") }
        if failed > 0 { parts.append(failed == 1 ? "1 couldn't finish" : "\(failed) couldn't finish") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Why a permission question can't be answered here; nil when it can.
    static func answerBlocker(_ question: PocketMacState.AgentQuestion, reachable: Bool, now: Date) -> String? {
        if !reachable { return "Your Mac is out of reach. Answer it there." }
        guard question.answerable == true else {
            return "Answer this on your Mac. Turn on \u{201C}Let the phone answer Claude Code\u{201D} there to answer from here."
        }
        if let deadline = question.answerDeadline, deadline <= now { return "This question isn't waiting for the phone anymore." }
        return nil
    }

    /// "Run git push origin main?": what Claude wants, as a question.
    static func askTitle(_ question: PocketMacState.AgentQuestion) -> String {
        switch question.tool {
        case "Bash": return "Run a command?"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Change a file?"
        case "Read": return "Read a file?"
        case "WebFetch": return "Open a page?"
        case "WebSearch": return "Search the web?"
        default: return question.tool.hasPrefix("mcp__") ? "Use a connected tool?" : "Use \(question.tool)?"
        }
    }
}
