// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Kickoff's rules: the folders offered, what `claude` says,
/// the queue and the limit, and when a task counts as done.
enum PocketKickoffTests {
    typealias Rules = PocketKickoffRules

    static func run(_ suite: TestSuite) {
        transcripts(suite)
        claude(suite)
        queue(suite)
        progress(suite)
    }

    private static func transcripts(_ suite: TestSuite) {
        let line = #"{"type":"user","cwd":"/Users/me/Developer/zen \"ith\"","sessionId":"x"}"#
        suite.expect(Rules.cwd(inTranscriptHead: "{\"type\":\"summary\"}\n" + line) == #"/Users/me/Developer/zen "ith""#,
                     "a transcript's folder is its first cwd, unescaped")
        suite.expect(Rules.cwd(inTranscriptHead: #"{"cwd":"relative/path"}"#) == nil, "a relative folder is never offered")
        suite.expect(Rules.cwd(inTranscriptHead: #"{"type":"user"}"#) == nil, "no cwd, no folder")

        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("zenith-kickoff-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let work = root.appendingPathComponent("work", isDirectory: true)
        let projects = root.appendingPathComponent("projects", isDirectory: true)
        func project(_ name: String, cwd: String, age: TimeInterval) {
            let folder = projects.appendingPathComponent(name, isDirectory: true)
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("s.jsonl")
            try? Data(#"{"cwd":"\#(cwd)"}"#.utf8).write(to: file)
            try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        for name in ["alpha", "beta"] { try? manager.createDirectory(at: work.appendingPathComponent(name), withIntermediateDirectories: true) }
        project("-work-alpha", cwd: work.appendingPathComponent("alpha").path, age: 3600)
        project("-work-beta", cwd: work.appendingPathComponent("beta").path, age: 60)
        project("-work-gone", cwd: work.appendingPathComponent("gone").path, age: 60)
        project("-work-old", cwd: work.appendingPathComponent("alpha").path, age: Rules.projectAge + 3600)
        project("-work-alpha-again", cwd: work.appendingPathComponent("alpha").path, age: 7200)
        let found = Rules.folders(root: projects)
        suite.expect(found.map(\.name) == ["beta", "alpha"] && found.first?.id == "-work-beta",
                     "folders come newest first, once each, only those that exist and were used lately")
    }

    private static func claude(_ suite: TestSuite) {
        suite.expect(Rules.launchID("\u{1B}[2mbackgrounded · 9697ec85\u{1B}[0m\n") == "9697ec85", "the launch id is read past colours")
        suite.expect(Rules.launchID("Error: not logged in") == nil, "an error has no launch id")
        suite.expect(Rules.argument("--dangerously-skip-permissions") == " --dangerously-skip-permissions"
                     && Rules.argument("fix the build") == "fix the build",
                     "a task is never read as one of Claude Code's options")
        let env = Rules.environment(["PATH": "/usr/bin:/bin"], home: "/Users/me")
        suite.expect(env["PATH"]?.hasPrefix("/usr/bin:/bin:") == true && env["PATH"]?.contains("/opt/homebrew/bin") == true
                     && env["HOME"] == "/Users/me", "Claude Code finds its tools from an app opened in the Dock")
        suite.expect(Rules.binary(home: "/Users/me", exists: { $0 == "/Users/me/.local/bin/claude" }) == "/Users/me/.local/bin/claude"
                     && Rules.binary(home: "/Users/me", exists: { _ in false }) == nil, "Claude Code is looked for where it installs")
        let json = #"[{"pid":1,"kind":"background","id":"9697ec85","sessionId":"abc","status":"busy","cwd":"/x","extra":true},{"pid":2,"kind":"interactive","status":"idle"}]"#
        let agents = Rules.agents(Data(json.utf8))
        suite.expect(agents.count == 2 && agents.first?.id == "9697ec85" && agents.first?.sessionId == "abc" && agents.last?.id == nil,
                     "claude agents' rows are read, fields it adds ignored")
        suite.expect(Rules.agents(Data("not json".utf8)).isEmpty, "output that isn't the list reads as none")
    }

    private static func task(_ id: String, _ state: PocketClaude.Kickoff.State, at offset: TimeInterval, now: Date) -> Rules.Record {
        Rules.Record(task: .init(id: id, projectID: "p", project: "zenith", text: "t", state: state,
                                 createdAt: now.addingTimeInterval(offset)), path: "/x")
    }

    private static func queue(_ suite: TestSuite) {
        let now = Date()
        let resets = now.addingTimeInterval(3600)
        let full = PocketClaude.Usage(windowPercent: 99, windowResetsAt: resets)
        let fine = PocketClaude.Usage(windowPercent: 40, windowResetsAt: resets)
        let waiting = [task("b", .queued, at: -10, now: now), task("a", .queued, at: -20, now: now)]
        suite.expect(Rules.next(waiting, usage: fine, now: now) == .start("a"), "the oldest task waiting starts first")
        suite.expect(Rules.next(waiting + [task("r", .running, at: -30, now: now)], usage: fine, now: now) == .none,
                     "one task at a time")
        suite.expect(Rules.next(waiting, usage: full, now: now) == .waitForLimit("a", until: resets),
                     "a used-up limit holds the queue until it renews")
        suite.expect(Rules.next(waiting, usage: PocketClaude.Usage(windowPercent: 99, windowResetsAt: now.addingTimeInterval(-5)), now: now)
                     == .start("a"), "a limit past its renewal holds nothing")
        suite.expect(Rules.next([task("d", .done, at: -5, now: now)], usage: nil, now: now) == .none, "nothing waiting, nothing starts")

        let folders = [Rules.Folder(id: "p", path: "/x", lastUsed: now)]
        func refusal(_ text: String = "fix it", project: String = "p", queue: Bool = true, photo: Int? = nil, allowed: Bool = true,
                     records: [Rules.Record] = [], usage: PocketClaude.Usage? = nil, binary: String? = "/bin/claude") -> String? {
            Rules.refusal(text: text, projectID: project, queue: queue, photoSlot: photo, allowed: allowed, folders: folders,
                          records: records, usage: usage, binary: binary, now: now)
        }
        suite.expect(refusal() == nil, "a task for a known folder is taken")
        suite.expect(refusal(allowed: false) == Rules.kickoffOff, "off on the Mac, nothing starts")
        suite.expect(refusal("   ") == Rules.nothingToDo && refusal(String(repeating: "x", count: 4001)) == Rules.tooLong,
                     "a task says something, within the limit")
        suite.expect(refusal(project: "/etc") == Rules.unknownProject, "only a folder from the list, never a path from the phone")
        suite.expect(refusal(photo: 1) == Rules.noPhotos, "a photo isn't taken yet")
        suite.expect(refusal(binary: nil) == Rules.noClaude, "without Claude Code installed, it says so")
        let many = (0..<PocketPresentation.kickoffQueueLimit).map { task("q\($0)", .queued, at: Double(-$0), now: now) }
        suite.expect(refusal(records: many) == Rules.queueFull, "the queue holds ten")
        suite.expect(refusal(queue: false, usage: full)?.contains("Queue it") == true && refusal(queue: true, usage: full) == nil,
                     "with the limit used up a task can still be queued, not started")

        let old = Rules.Record(task: .init(id: "o", projectID: "p", project: "z", text: "t", state: .done, createdAt: now.addingTimeInterval(-9 * 86_400),
                                           endedAt: now.addingTimeInterval(-3 * 86_400)), path: "/x")
        let kept = Rules.pruned([old, task("q", .queued, at: -1, now: now)], now: now)
        suite.expect(kept.map(\.task.id) == ["q"], "finished tasks go after two days; waiting ones stay")
        suite.expect(Rules.shown(String(repeating: "a", count: 400)).count == Rules.shownText, "the phone sees a task shortened")
    }

    private static func progress(_ suite: TestSuite) {
        let now = Date()
        var running = task("r", .running, at: -120, now: now)
        running.task.startedAt = now.addingTimeInterval(-100)
        running.launchID = "9697ec85"
        let busy = Rules.Agent(id: "9697ec85", sessionId: "abc", kind: "background", status: "busy", cwd: "/x")
        let seen = Rules.progress(running, agent: busy, hookFinished: nil, hookWorking: false, now: now)
        suite.expect(seen.task.state == .running && seen.seenBusy && seen.task.sessionID == "abc",
                     "a busy session is followed, and its session id kept")
        var idle = busy; idle.status = "idle"
        suite.expect(Rules.progress(seen, agent: idle, hookFinished: nil, hookWorking: false, now: now).task.state == .done,
                     "idle after work is done")
        let ended = Rules.progress(running, agent: busy, hookFinished: now.addingTimeInterval(-5), hookWorking: false, now: now)
        suite.expect(ended.task.state == .done && ended.task.endedAt == now.addingTimeInterval(-5),
                     "a turn the hooks saw end after the start is done, even held in Away mode")
        suite.expect(Rules.progress(running, agent: busy, hookFinished: now.addingTimeInterval(-500), hookWorking: false, now: now)
                     .task.state == .running, "a turn that ended before the task started doesn't count")
        let gone = Rules.progress(seen, agent: nil, hookFinished: nil, hookWorking: false, now: now)
        suite.expect(gone.task.state == .failed && gone.task.note == Rules.sessionGone, "a session gone before its turn ended failed")
        var fresh = running; fresh.task.startedAt = now.addingTimeInterval(-10)
        suite.expect(Rules.progress(fresh, agent: nil, hookFinished: nil, hookWorking: false, now: now).task.state == .running,
                     "a session just started has a moment to show up")
    }
}
