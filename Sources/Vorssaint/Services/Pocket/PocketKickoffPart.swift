// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Combine
import Foundation
import IOKit.pwr_mgt

/// Zenith fork: Kickoff, Claude Code started from the phone.
///
/// With `PocketDefaults.allowKickoff` on (off by default) and Claude Code
/// shared, the phone sees the folders Claude Code worked in lately and may
/// send a task for one: started at once, or queued to run one after another.
/// A task starts as `claude --bg "<task>"` in its folder, as the person would
/// type it, with the person's own permission mode: Claude Code still asks
/// before it acts (and the phone may answer, see `PocketClaudePart`). The
/// queue waits while the 5-hour limit is used up and starts again when it
/// renews. Overnight keeps the Mac from idling to sleep while the queue has
/// work. The tasks live in Zenith's folder, so a restart keeps the queue.
/// Used on the main thread.
final class PocketKickoffPart: PocketPart {
    typealias Rules = PocketKickoffRules

    /// Overnight lasts while Zenith runs, like Away mode.
    private static var overnight = false

    private var context: PocketPartContext?
    private var records: [Rules.Record] = []
    private var folders: [Rules.Folder] = []
    private var foldersReadAt: Date?
    private var readingFolders = false
    private var usage: PocketClaude.Usage?
    private var observers: [PocketClaudeDefaultsObserver] = []
    private var sinks = Set<AnyCancellable>()
    private var poll: Timer?
    private var polling = false
    private var limitTimer: Timer?
    private var awake = IOPMAssertionID(0)
    private let io = DispatchQueue(label: "id.satuvisual.zenith.pocket.kickoff", qos: .utility)

    private static var storeURL: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("PocketKickoff.json")
    }

    func start(_ context: PocketPartContext) {
        self.context = context
        records = Self.load()
        // A launch cut short by a restart never said whether it started.
        for index in records.indices where records[index].task.state == .starting {
            records[index].task.state = .failed
            records[index].task.endedAt = Date()
            records[index].task.note = Rules.notStarted
        }
        for key in [PocketDefaults.allowKickoff, PocketDefaults.shareAgents] {
            observers.append(PocketClaudeDefaultsObserver(key: key) { [weak self] in
                DispatchQueue.main.async { self?.allowedChanged() }
            })
        }
        AgentUsageService.shared.$snapshot
            .sink { [weak self] snapshot in self?.usageChanged(snapshot) }.store(in: &sinks)
        ClaudeHooksService.shared.$sessions.dropFirst()
            .sink { [weak self] _ in self?.track() }.store(in: &sinks)
        allowedChanged()
    }

    func stop() {
        observers = []
        sinks.removeAll()
        poll?.invalidate(); poll = nil
        limitTimer?.invalidate(); limitTimer = nil
        holdAwake(false)
        save()
        context = nil
    }

    func setWatching(_ watching: Bool) {
        if watching { readFolders() }
    }

    func fill(_ state: inout PocketMacState) {
        guard Self.allowed, state.claude != nil else { return }
        state.claude?.projects = folders.map { PocketClaude.Project(id: $0.id, name: $0.name, lastUsed: $0.lastUsed) }
        state.claude?.kickoffs = Rules.pruned(records, now: Date()).map(\.task)
        state.claude?.overnight = Self.overnight
    }

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        switch command {
        case .claudeStart(let projectID, let text, let queue, let photoSlot):
            kickoff(projectID: projectID, text: text, queue: queue, photoSlot: photoSlot, id: id)
        case .claudeCancelTask(let task):
            cancel(task, id: id)
        case .setOvernight(let on):
            Self.overnight = on
            holdAwake(on && hasWork)
            context?.reply(id, true, Rules.overnight(on))
            context?.changed()
        default:
            return false
        }
        return true
    }

    // MARK: Settings and usage

    private static var allowed: Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: PocketDefaults.allowKickoff) && (defaults.object(forKey: PocketDefaults.shareAgents) as? Bool ?? true)
    }

    private func allowedChanged() {
        if Self.allowed { readFolders(force: true) }
        schedule()
        context?.changed()
    }

    private func usageChanged(_ snapshot: AgentUsageSnapshot) {
        let next = PocketClaudeRules.usage(snapshot, now: Date())
        guard next != usage else { return }
        usage = next
        schedule()
    }

    /// The folders, read again at most once a minute (on the io queue: it reads transcripts).
    private func readFolders(force: Bool = false) {
        guard Self.allowed, !readingFolders else { return }
        if !force, let foldersReadAt, Date().timeIntervalSince(foldersReadAt) < 60 { return }
        readingFolders = true
        io.async { [weak self] in
            let found = Rules.folders()
            DispatchQueue.main.async {
                guard let self else { return }
                self.readingFolders = false
                self.foldersReadAt = Date()
                guard found != self.folders else { return }
                self.folders = found
                self.context?.changed()
            }
        }
    }

    // MARK: Commands

    private func kickoff(projectID: String, text: String, queue: Bool, photoSlot: Int?, id: UUID) {
        let now = Date()
        let binary = Rules.binary()
        if let refusal = Rules.refusal(text: text, projectID: projectID, queue: queue, photoSlot: photoSlot, allowed: Self.allowed,
                                       folders: folders, records: records, usage: usage, binary: binary, now: now) {
            context?.reply(id, false, refusal)
            return
        }
        guard let folder = folders.first(where: { $0.id == projectID }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ahead = records.filter(\.task.isOpen).count
        let task = PocketClaude.Kickoff(id: String(UUID().uuidString.prefix(8)).lowercased(), projectID: folder.id,
                                        project: folder.name, text: Rules.shown(trimmed), state: queue ? .queued : .starting,
                                        createdAt: now)
        records.append(Rules.Record(task: task, path: folder.path, prompt: trimmed))
        if queue {
            context?.reply(id, true, Rules.queued(folder.name, ahead: ahead))
            schedule()
        } else {
            context?.reply(id, true, Rules.started(folder.name))
            launch(task.id)
        }
        save()
        holdAwake(Self.overnight && hasWork)
        context?.changed()
    }

    private func cancel(_ taskID: String, id: UUID) {
        guard let index = records.firstIndex(where: { $0.task.id == taskID }) else {
            context?.reply(id, false, Rules.unknownTask)
            return
        }
        let record = records[index]
        switch record.task.state {
        case .queued, .waitingForLimit:
            records[index].task.state = .cancelled
            records[index].task.endedAt = Date()
            records[index].task.note = Rules.cancelled
            records[index].prompt = nil
            context?.reply(id, true, Rules.cancelled)
        case .running:
            if let launchID = record.launchID, let binary = Rules.binary() {
                io.async { _ = Self.run(binary, ["stop", launchID], in: nil, timeout: 20) }
            }
            records[index].task.state = .cancelled
            records[index].task.endedAt = Date()
            records[index].task.note = Rules.stopped
            context?.reply(id, true, Rules.stopped)
        case .starting:
            context?.reply(id, false, "It's starting. Try again in a moment.")
            return
        case .done, .failed, .cancelled:
            context?.reply(id, false, Rules.alreadyOver)
            return
        }
        save()
        schedule()
        context?.changed()
    }

    // MARK: The queue

    private var hasWork: Bool { records.contains(where: \.task.isOpen) }

    private func schedule() {
        limitTimer?.invalidate(); limitTimer = nil
        guard Self.allowed else { holdAwake(false); return }
        switch Rules.next(records, usage: usage, now: Date()) {
        case .none:
            break
        case .start(let taskID):
            launch(taskID)
        case .waitForLimit(let taskID, let until):
            if let index = records.firstIndex(where: { $0.task.id == taskID }), records[index].task.startsAt != until {
                records[index].task.state = .waitingForLimit
                records[index].task.startsAt = until
                records[index].task.note = Rules.waitsForLimit
                save()
                context?.changed()
            }
            // A little past the renewal, so the usage reader has seen it.
            let timer = Timer(fire: until.addingTimeInterval(60), interval: 0, repeats: false) { [weak self] _ in
                self?.usage = nil
                self?.schedule()
            }
            RunLoop.main.add(timer, forMode: .common)
            limitTimer = timer
        }
        holdAwake(Self.overnight && hasWork)
    }

    /// Starts a task: `claude --bg` in its folder, its words as one argument (never a shell).
    private func launch(_ taskID: String) {
        guard let index = records.firstIndex(where: { $0.task.id == taskID }) else { return }
        guard let binary = Rules.binary() else {
            fail(taskID, Rules.noClaude)
            return
        }
        let text = records[index].prompt ?? records[index].task.text
        let path = records[index].path
        records[index].task.state = .starting
        records[index].task.startsAt = nil
        records[index].task.note = nil
        context?.changed()
        io.async { [weak self] in
            let result = Self.run(binary, ["--bg", Rules.argument(text)], in: path, timeout: Rules.launchTimeout)
            let output = result.map { String(decoding: $0.output, as: UTF8.self) } ?? ""
            let launchID = result?.status == 0 ? Rules.launchID(output) : nil
            DispatchQueue.main.async {
                guard let self, let index = self.records.firstIndex(where: { $0.task.id == taskID }) else { return }
                self.records[index].prompt = nil
                guard let launchID else {
                    let line = output.split(separator: "\n").last.map { String($0.prefix(160)) }
                    self.fail(taskID, line.map { Rules.notStarted + " " + $0 } ?? Rules.notStarted)
                    return
                }
                self.records[index].launchID = launchID
                self.records[index].task.state = .running
                self.records[index].task.startedAt = Date()
                self.save()
                self.context?.changed()
                self.announce(self.records[index].task)
                self.startPolling()
            }
        }
    }

    private func fail(_ taskID: String, _ note: String) {
        guard let index = records.firstIndex(where: { $0.task.id == taskID }) else { return }
        records[index].task.state = .failed
        records[index].task.endedAt = Date()
        records[index].task.note = note
        save()
        context?.changed()
        schedule()
    }

    // MARK: Following running tasks

    private func startPolling() {
        guard poll == nil, records.contains(where: { $0.task.state == .running }) else { return }
        let timer = Timer(timeInterval: Rules.pollEvery, repeats: true) { [weak self] _ in self?.look() }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
        look()
    }

    /// Asks `claude agents` how the running tasks are, then `track`s them.
    private func look() {
        guard !polling else { return }
        guard records.contains(where: { $0.task.state == .running }), let binary = Rules.binary() else {
            poll?.invalidate(); poll = nil
            return
        }
        polling = true
        io.async { [weak self] in
            let result = Self.run(binary, ["agents", "--json", "--all"], in: nil, timeout: 20)
            let agents = result?.status == 0 ? Rules.agents(result?.output ?? Data()) : nil
            DispatchQueue.main.async {
                self?.polling = false
                self?.track(agents)
            }
        }
    }

    /// The hooks' sessions say when a turn ended; `claude agents` (when
    /// given) whether the session is still there.
    private func track(_ agents: [Rules.Agent]? = nil) {
        let sessions = ClaudeHooksService.shared.sessions
        let now = Date()
        var changed = false
        for index in records.indices where records[index].task.state == .running {
            let record = records[index]
            let session = record.task.sessionID.flatMap { id in sessions.first { $0.id == id } }
            var working = false
            if case .working? = session?.state { working = true }
            let next: Rules.Record
            if let agents {
                let agent = record.launchID.flatMap { launch in agents.first { $0.id == launch || ($0.id?.hasPrefix(launch) ?? false) } }
                next = Rules.progress(record, agent: agent, hookFinished: session?.finished, hookWorking: working, now: now)
            } else {
                // Without `claude agents`, only a turn the hooks saw end counts.
                guard let finished = session?.finished, let started = record.task.startedAt, finished > started, !working else { continue }
                var done = record
                done.task.state = .done
                done.task.endedAt = finished
                next = done
            }
            if next != record { records[index] = next; changed = true }
        }
        if changed {
            save()
            context?.changed()
            schedule()
        }
        if !records.contains(where: { $0.task.state == .running }) { poll?.invalidate(); poll = nil }
    }

    // MARK: The Mac

    /// "Claude started from your iPhone" in the island.
    private func announce(_ task: PocketClaude.Kickoff) {
        let title = "Claude started from your iPhone"
        let subtitle = task.project + " · " + String(task.text.prefix(60))
        ZenithNoticeCenter.shared.pocketFile(key: "kickoff-" + task.id, title: title, subtitle: subtitle,
                                             symbol: "sparkles", reveal: nil)
    }

    private func holdAwake(_ on: Bool) {
        if on, awake == 0 {
            var id = IOPMAssertionID(0)
            let made = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                   IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                   "Zenith Pocket Overnight: Claude Code's queue has work" as CFString, &id)
            if made == kIOReturnSuccess { awake = id }
        } else if !on, awake != 0 {
            IOPMAssertionRelease(awake)
            awake = 0
        }
    }

    private static func load() -> [Rules.Record] {
        guard let url = storeURL, let data = try? Data(contentsOf: url) else { return [] }
        return Rules.pruned((try? JSONDecoder().decode([Rules.Record].self, from: data)) ?? [], now: Date())
    }

    private func save() {
        records = Rules.pruned(records, now: Date())
        guard let url = Self.storeURL, let data = try? JSONEncoder().encode(records) else { return }
        _ = PrivateFileStore.write(data, to: url)
    }

    /// Runs a program (never a shell) and gives back its status and what it
    /// printed. The output goes to a file, not a pipe: `claude --bg` leaves a
    /// session running that could hold a pipe open.
    static func run(_ binary: String, _ arguments: [String], in folder: String?, timeout: TimeInterval) -> (status: Int32, output: Data)? {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-kickoff-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: log) else { return nil }
        defer { try? FileManager.default.removeItem(at: log) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        process.environment = Rules.environment(ProcessInfo.processInfo.environment)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { try? handle.close(); return nil }
        if ended.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = ended.wait(timeout: .now() + 2)
        }
        try? handle.close()
        let output = (try? Data(contentsOf: log)) ?? Data()
        return (process.isRunning ? -1 : process.terminationStatus, output)
    }
}

