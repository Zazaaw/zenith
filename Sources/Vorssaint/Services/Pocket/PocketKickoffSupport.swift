// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Kickoff on plain values. The phone sends a task and a
/// project; the Mac starts Claude Code there in the background
/// (`claude --bg`), one after another when queued, waiting for the 5-hour
/// limit to renew when it is used up. The folders are the ones Claude Code
/// worked in lately (`~/.claude/projects`); their paths never leave the Mac.
enum PocketKickoffRules {
    /// The folders offered, newest first.
    static let maxProjects = 12
    /// A folder Claude Code hasn't worked in for this long isn't offered.
    static let projectAge: TimeInterval = 45 * 86_400
    /// What a transcript's start is read for its folder.
    static let headBytes = 64 * 1024
    /// Finished tasks kept for the phone, and for how long.
    static let keptFinished = 12
    static let finishedLifetime: TimeInterval = 2 * 86_400
    /// The task as the phone sees it again.
    static let shownText = 280
    /// The 5-hour window counts as used up from here.
    static let limitPercent = 98
    /// How long `claude --bg` may take to say it started.
    static let launchTimeout: TimeInterval = 45
    /// A started session that never shows in `claude agents` failed.
    static let appearTimeout: TimeInterval = 90
    /// How often running tasks are looked at.
    static let pollEvery: TimeInterval = 10

    /// A folder Kickoff may start in.
    struct Folder: Equatable {
        /// `~/.claude/projects`' name for it: the id the phone sends back.
        let id: String
        let path: String
        let lastUsed: Date
        var name: String { (path as NSString).lastPathComponent }
    }

    /// One task, with what only the Mac keeps: the folder's path, and the
    /// id `claude --bg` gave it.
    struct Record: Codable, Equatable {
        var task: PocketClaude.Kickoff
        var path: String
        var launchID: String?
        /// The task in full until it starts (`task.text` is shortened).
        var prompt: String?
        /// Whether `claude agents` saw it at work (an idle one after that is done).
        var seenBusy = false
    }

    // MARK: Projects

    static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
    }

    /// The folder a transcript ran in: its first `"cwd":"…"`.
    static func cwd(inTranscriptHead text: String) -> String? {
        guard let range = text.range(of: #""cwd"\s*:\s*"((?:[^"\\]|\\.)*)""#, options: .regularExpression) else { return nil }
        let field = String(text[range])
        guard let start = field.range(of: ":")?.upperBound else { return nil }
        let quoted = field[start...].trimmingCharacters(in: .whitespaces)
        guard let data = quoted.data(using: .utf8),
              let path = try? JSONDecoder().decode(String.self, from: data),
              path.hasPrefix("/"), !path.contains("\0") else { return nil }
        return path
    }

    /// The folders Claude Code worked in lately: each project's newest
    /// transcript names its folder, which must still exist.
    static func folders(root: URL = projectsRoot, now: Date = Date(), manager: FileManager = .default) -> [Folder] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        guard let projects = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles]) else { return [] }
        var found: [Folder] = []
        for project in projects where (try? project.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            guard let files = try? manager.contentsOfDirectory(at: project, includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles]) else { continue }
            let transcripts = files.filter { $0.pathExtension == "jsonl" }.compactMap { url -> (URL, Date)? in
                guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
                return (url, date)
            }
            guard let newest = transcripts.max(by: { $0.1 < $1.1 }), now.timeIntervalSince(newest.1) < projectAge else { continue }
            guard let handle = try? FileHandle(forReadingFrom: newest.0) else { continue }
            let head = (try? handle.read(upToCount: headBytes)) ?? Data()
            try? handle.close()
            var isFolder: ObjCBool = false
            guard let path = cwd(inTranscriptHead: String(decoding: head, as: UTF8.self)),
                  manager.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            found.append(Folder(id: project.lastPathComponent, path: path, lastUsed: newest.1))
        }
        // One entry per folder (a project renamed on disk may appear twice).
        var seen = Set<String>()
        return found.sorted { $0.lastUsed > $1.lastUsed }.filter { seen.insert($0.path).inserted }.prefix(maxProjects).map { $0 }
    }

    // MARK: Claude Code

    /// Where Claude Code's command is, the first that exists.
    static func binary(home: String = NSHomeDirectory(), exists: (String) -> Bool = FileManager.default.isExecutableFile) -> String? {
        ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", home + "/.local/bin/claude",
         home + "/.claude/local/claude", home + "/.npm-global/bin/claude", home + "/.bun/bin/claude"].first(where: exists)
    }

    /// The environment Claude Code starts with: Zenith's, with the usual
    /// command folders on PATH (an app launched from the Dock has few).
    static func environment(_ base: [String: String], home: String = NSHomeDirectory()) -> [String: String] {
        var env = base
        let usual = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", home + "/.local/bin",
                     "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var path = (base["PATH"] ?? "").split(separator: ":").map(String.init)
        for folder in usual where !path.contains(folder) { path.append(folder) }
        env["PATH"] = path.joined(separator: ":")
        env["HOME"] = env["HOME"] ?? home
        return env
    }

    /// The prompt as Claude Code's argument: never read as an option.
    static func argument(_ text: String) -> String {
        text.hasPrefix("-") ? " " + text : text
    }

    /// The id in `claude --bg`'s "backgrounded · 1a2b3c4d".
    static func launchID(_ output: String) -> String? {
        let plain = output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        guard let range = plain.range(of: #"backgrounded\s*[·:\-]\s*([A-Za-z0-9_-]{4,64})"#, options: .regularExpression) else { return nil }
        let match = plain[range]
        return match.split(whereSeparator: { " ·:-\t".contains($0) }).last.map(String.init)
    }

    /// One row of `claude agents --json --all`.
    struct Agent: Decodable, Equatable {
        var id: String?
        var sessionId: String?
        var kind: String?
        var status: String?
        var cwd: String?
    }

    static func agents(_ data: Data) -> [Agent] {
        (try? JSONDecoder().decode([Agent].self, from: data)) ?? []
    }

    // MARK: The queue

    enum Step: Equatable {
        case none
        case start(String)
        case waitForLimit(String, until: Date)
    }

    /// Whether the 5-hour window is used up now; when it renews.
    static func limitReached(_ usage: PocketClaude.Usage?, now: Date) -> Date? {
        guard let usage, let percent = usage.windowPercent, percent >= limitPercent,
              let resets = usage.windowResetsAt, resets > now else { return nil }
        return resets
    }

    /// What the queue does next: nothing while a task runs, else start the
    /// oldest one waiting, or wait for the limit.
    static func next(_ records: [Record], usage: PocketClaude.Usage?, now: Date) -> Step {
        if records.contains(where: { [.starting, .running].contains($0.task.state) }) { return .none }
        guard let first = records.filter({ [.queued, .waitingForLimit].contains($0.task.state) })
            .min(by: { $0.task.createdAt < $1.task.createdAt }) else { return .none }
        if let resets = limitReached(usage, now: now) { return .waitForLimit(first.task.id, until: resets) }
        return .start(first.task.id)
    }

    /// Why a task from the phone isn't taken; nil when it is.
    static func refusal(text: String, projectID: String, queue: Bool, photoSlot: Int?, allowed: Bool,
                        folders: [Folder], records: [Record], usage: PocketClaude.Usage?, binary: String?, now: Date) -> String? {
        guard allowed else { return kickoffOff }
        guard photoSlot == nil else { return noPhotos }
        guard PocketPresentation.kickoffFits(text) else { return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nothingToDo : tooLong }
        guard folders.contains(where: { $0.id == projectID }) else { return unknownProject }
        guard binary != nil else { return noClaude }
        if queue {
            guard records.filter(\.task.isOpen).count < PocketPresentation.kickoffQueueLimit else { return queueFull }
        } else if let resets = limitReached(usage, now: now) {
            return limitUsed(until: resets)
        }
        return nil
    }

    /// A running task's state from `claude agents` and the hooks' sessions:
    /// done once its turn ended after it started, failed when its session
    /// is gone without that.
    static func progress(_ record: Record, agent: Agent?, hookFinished: Date?, hookWorking: Bool, now: Date) -> Record {
        var next = record
        guard record.task.state == .running, let started = record.task.startedAt else { return next }
        if let session = agent?.sessionId, next.task.sessionID == nil { next.task.sessionID = session }
        if agent?.status == "busy" || agent?.status == "waiting" || hookWorking { next.seenBusy = true }
        if let finished = hookFinished, finished > started, !hookWorking {
            next.task.state = .done; next.task.endedAt = finished
        } else if let agent, agent.status == "idle", next.seenBusy || now.timeIntervalSince(started) > 30 {
            next.task.state = .done; next.task.endedAt = now
        } else if agent == nil, next.seenBusy || now.timeIntervalSince(started) > appearTimeout {
            next.task.state = .failed; next.task.endedAt = now; next.task.note = sessionGone
        }
        return next
    }

    /// Finished tasks past their time, and more than `keptFinished`, go.
    static func pruned(_ records: [Record], now: Date) -> [Record] {
        let open = records.filter(\.task.isOpen)
        let closed = records.filter { !$0.task.isOpen && now.timeIntervalSince($0.task.endedAt ?? $0.task.createdAt) < finishedLifetime }
            .sorted { ($0.task.endedAt ?? $0.task.createdAt) > ($1.task.endedAt ?? $1.task.createdAt) }
        return open + closed.prefix(keptFinished)
    }

    /// The task as the phone sees it again: shortened.
    static func shown(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count <= shownText ? trimmed : String(trimmed.prefix(shownText - 1)) + "…"
    }

    // MARK: Words

    static let kickoffOff = "Starting Claude Code from the phone is off on this Mac."
    static let noPhotos = "This Zenith can't take a photo with a task yet."
    static let nothingToDo = "Write what Claude should do."
    static let tooLong = "That task is too long. Keep it under 4,000 characters."
    static let unknownProject = "That folder isn't on this Mac's list anymore."
    static let noClaude = "Claude Code isn't installed where Zenith can find it."
    static let queueFull = "The queue is full. Let a task finish first."
    static let sessionGone = "Claude Code's session ended before the task did."
    static let notStarted = "Claude Code didn't start."
    static let cancelled = "Taken off the queue."
    static let stopped = "Stopped from the phone."
    static let unknownTask = "That task isn't on this Mac anymore."
    static let alreadyOver = "That task is already over."
    static let waitsForLimit = "Waits for your 5-hour limit to renew."

    static func limitUsed(until: Date) -> String {
        "Your 5-hour limit is used up until \(until.formatted(date: .omitted, time: .shortened)). Queue it instead."
    }

    static func started(_ project: String) -> String { "Claude is on it in \(project)." }
    static func queued(_ project: String, ahead: Int) -> String {
        ahead == 0 ? "Queued for \(project). It starts next." : "Queued for \(project), after \(ahead == 1 ? "1 task" : "\(ahead) tasks")."
    }
    static func overnight(_ on: Bool) -> String {
        on ? "Overnight is on: your Mac stays awake while the queue has work." : "Overnight is off."
    }
}
