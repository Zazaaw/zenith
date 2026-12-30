// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
@preconcurrency import EventKit
import Observation
import PocketKit
import UIKit

/// The meetings, their sound and their words, on this iPhone only and kept
/// out of its backups. Only the words leave it, for the notes.
@MainActor
@Observable
final class MeetingStore {
    static let shared = MeetingStore()

    /// Newest first.
    private(set) var meetings: [PocketMeeting]
    /// The meeting being recorded.
    private(set) var live: PocketMeeting?
    /// Words iOS is still weighing.
    private(set) var hearing = ""
    private(set) var waves: [Float] = MeetingStore.still
    private(set) var paused = false
    /// The last words are being written down.
    private(set) var ending = false
    /// The meetings GPT is reading now, and why it couldn't, by meeting.
    private(set) var reading: Set<String> = []
    private(set) var trouble: [String: String] = [:]
    /// The name others call this person by, to tell whose a task is.
    var me: String { didSet { if !PocketDemo.isOn { UserDefaults.standard.set(me, forKey: "meetingsMe") } } }

    @ObservationIgnored private var recorder: MeetingRecorder?
    @ObservationIgnored private var saved = Date.distantPast
    private static let still = [Float](repeating: 0, count: 41)
    /// GPT's own time, and the way there and back.
    private static let patience: TimeInterval = 115

    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "meetings") }
    private static var file: URL { folder.appending(path: "meetings.json") }
    private static var draft: URL { folder.appending(path: "draft.json") }
    private static func raw(_ id: String) -> URL { folder.appending(path: id + ".caf") }
    private static func small(_ id: String) -> URL { folder.appending(path: id + ".m4a") }

    private init() {
        me = UserDefaults.standard.string(forKey: "meetingsMe") ?? ""
        guard !PocketDemo.isOn else { meetings = PocketDemo.meetings(now: Date()); me = "Faiz"; return }
        meetings = (try? JSONDecoder().decode([PocketMeeting].self, from: Data(contentsOf: Self.file))) ?? []
        rescue()
    }

    /// A meeting that was still recording when Pocket was closed.
    private func rescue() {
        guard var lost = try? JSONDecoder().decode(PocketMeeting.self, from: Data(contentsOf: Self.draft)) else { return }
        try? FileManager.default.removeItem(at: Self.draft)
        guard !meetings.contains(where: { $0.id == lost.id }), let sound = try? AVAudioFile(forReading: Self.raw(lost.id)) else { return }
        lost.seconds = Double(sound.length) / sound.fileFormat.sampleRate
        guard lost.seconds > 2 else { return }
        // Read again from the start: the last words were never kept.
        lost.lines = []
        meetings.insert(lost, at: 0)
        save()
    }

    func meeting(_ id: String) -> PocketMeeting? { meetings.first { $0.id == id } }

    private func save() {
        guard !PocketDemo.isOn else { return }
        Self.write(meetings, to: Self.file)
    }

    private static func write(_ value: some Encodable, to file: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        makeFolder()
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func makeFolder() {
        var folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    func change(_ id: String, _ edit: (inout PocketMeeting) -> Void) {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return }
        edit(&meetings[index])
        save()
    }

    /// The sound, the words and the notes, for good.
    func delete(_ id: String) {
        MeetingPlayer.shared.stop()
        meetings.removeAll { $0.id == id }
        save()
        guard !PocketDemo.isOn else { return }
        for url in [Self.raw(id), Self.small(id)] { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Recording

    /// False when the microphone isn't allowed.
    func record(language: String, listen: Bool) async -> Bool {
        guard live == nil else { return true }
        let meeting = PocketMeeting(began: Date(), language: language)
        (hearing, waves, paused, ending) = ("", Self.still, false, false)
        if PocketDemo.isOn { live = meeting; return true }
        MeetingPlayer.shared.stop()
        Self.makeFolder()
        let recorder = MeetingRecorder()
        recorder.heard = { [weak self] lines in self?.live?.lines += lines; self?.keepDraft(force: true) }
        recorder.hearing = { [weak self] text in self?.hearing = text }
        recorder.paused = { [weak self] paused in self?.paused = paused }
        recorder.level = { [weak self] level, seconds in self?.heardLevel(level, at: seconds) }
        self.recorder = recorder
        live = meeting
        do { try await recorder.start(to: Self.raw(meeting.id), language: language, listen: listen) } catch {
            _ = await recorder.stop()
            forget(meeting.id)
            return false
        }
        keepDraft(force: true)
        return true
    }

    private func heardLevel(_ level: Float, at seconds: Double) {
        guard live != nil else { return }
        waves.removeFirst(); waves.append(level)
        live?.seconds = seconds
        let second = Int(seconds)
        while (live?.levels.count ?? 0) <= second { live?.levels.append(0) }
        live?.levels[second] = max(live?.levels[second] ?? 0, level)
        keepDraft(force: false)
    }

    private func keepDraft(force: Bool) {
        guard let live, !PocketDemo.isOn, force || saved.timeIntervalSinceNow < -20 else { return }
        saved = Date()
        Self.write(live, to: Self.draft)
    }

    private func forget(_ id: String) {
        recorder = nil; live = nil
        guard !PocketDemo.isOn else { return }
        for url in [Self.draft, Self.raw(id)] { try? FileManager.default.removeItem(at: url) }
    }

    func throwAway() async {
        guard let id = live?.id else { return }
        _ = await recorder?.stop()
        forget(id)
    }

    /// Stops and keeps it. Nil when there was nothing to keep.
    func stop() async -> String? {
        guard live != nil, !ending else { return nil }
        ending = true
        let seconds = await recorder?.stop() ?? live?.seconds ?? 0
        guard var done = live else { return nil }
        // Words dictation never settled on are still words.
        if !hearing.isEmpty { done.lines.append(.init(at: done.lines.last.map { min($0.at + 2, seconds) } ?? 0, text: hearing)) }
        done.seconds = seconds
        guard seconds >= 1 || PocketDemo.isOn else { forget(done.id); return nil }
        meetings.insert(done, at: 0)
        save()
        recorder = nil; live = nil; hearing = ""
        if !PocketDemo.isOn { try? FileManager.default.removeItem(at: Self.draft) }
        return done.id
    }

    // MARK: Notes

    /// What's still missing from a meeting: a smaller file, the words, then
    /// the notes, which need the Mac.
    func finish(_ id: String, model: PocketModel, again: Bool = false) async {
        guard !reading.contains(id), let meeting = meeting(id), !PocketDemo.isOn || again, meeting.notes == nil, !meeting.asked || again else { return }
        reading.insert(id)
        trouble[id] = nil
        defer { reading.remove(id) }
        let hold = UIApplication.shared.beginBackgroundTask(withName: "meeting")
        defer { UIApplication.shared.endBackgroundTask(hold) }
        if !PocketDemo.isOn {
            // Asked for by hand: the language is worth fetching now.
            if meeting.lines.isEmpty, again, await MeetingRecorder.language(meeting.language) == .toFetch { _ = await MeetingRecorder.fetch(meeting.language) { _ in } }
            if meeting.lines.isEmpty, let sound = Self.sound(id), let lines = await MeetingRecorder.read(sound, language: meeting.language) { change(id) { $0.lines = lines } }
            if FileManager.default.fileExists(atPath: Self.raw(id).path), await MeetingRecorder.pack(Self.raw(id), into: Self.small(id)), self.meeting(id) != nil { try? FileManager.default.removeItem(at: Self.raw(id)) }
        }
        guard let ready = self.meeting(id) else { try? FileManager.default.removeItem(at: Self.small(id)); return }
        guard !ready.lines.isEmpty else {
            trouble[id] = await MeetingRecorder.language(ready.language) == .toFetch ? "iOS hasn't fetched the language yet. It needs the internet once." : "iOS couldn't make out any words."
            return
        }
        switch await FilesStore.shared.ask(.ask(PocketAsk(kind: .meeting, text: PocketMeetingFormat.text(ready))), model: model, timeout: Self.patience) {
        case .answer(let answer)?:
            guard let notes = answer.meeting, !(notes.bold.isEmpty && notes.points.isEmpty && notes.decisions.isEmpty && notes.tasks.isEmpty) else { change(id) { $0.asked = true }; return }
            change(id) { $0.take(notes, me: me) }
            Haptics.success()
        case .failed(let line)?: trouble[id] = line
        default: trouble[id] = FilesStore.shared.problem ?? PocketPresentation.noAnswer
        }
    }

    /// Meetings still waiting, when the page opens or the Mac comes back.
    func finishAll(model: PocketModel) async {
        guard model.link == .live, live == nil else { return }
        for meeting in meetings where meeting.notes == nil && !meeting.asked { await finish(meeting.id, model: model) }
    }

    /// The recording, as whichever file it is now.
    static func sound(_ id: String) -> URL? { [small(id), raw(id)].first { FileManager.default.fileExists(atPath: $0.path) } }

    // MARK: Reminders

    func tick(_ id: String, _ task: String) {
        var reminder: String?, done = false
        change(id) { meeting in
            guard let index = meeting.notes?.tasks.firstIndex(where: { $0.id == task }) else { return }
            meeting.notes?.tasks[index].done.toggle()
            (reminder, done) = (meeting.notes?.tasks[index].reminder, meeting.notes?.tasks[index].done ?? false)
        }
        guard let reminder, !PocketDemo.isOn, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return }
        let store = EKEventStore()
        guard let item = store.calendarItem(withIdentifier: reminder) as? EKReminder else { return }
        item.isCompleted = done
        try? store.save(item, commit: true)
    }

    /// Puts mine in the Reminders app. How many; nil when it isn't allowed.
    func remind(_ id: String) async -> Int? {
        guard let meeting = meeting(id), let tasks = meeting.notes?.tasks.filter({ $0.mine && !$0.done && $0.reminder == nil }), !tasks.isEmpty else { return 0 }
        var kept: [String: String] = [:]
        if PocketDemo.isOn { tasks.forEach { kept[$0.id] = "demo" } } else {
            let store = EKEventStore()
            guard (try? await store.requestFullAccessToReminders()) == true, let list = store.defaultCalendarForNewReminders() else { return nil }
            for task in tasks {
                let item = EKReminder(eventStore: store)
                item.calendar = list
                item.title = task.text
                item.notes = "From " + PocketMeetingsPresentation.name(meeting)
                if let day = PocketMeetingsPresentation.date(task.day) { item.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: day) }
                if (try? store.save(item, commit: true)) != nil { kept[task.id] = item.calendarItemIdentifier }
            }
        }
        change(id) { meeting in
            for index in meeting.notes?.tasks.indices ?? 0..<0 { if let found = kept[meeting.notes?.tasks[index].id ?? ""] { meeting.notes?.tasks[index].reminder = found } }
        }
        return kept.count
    }

    #if DEBUG
    /// The sample meeting, `seconds` in.
    func rehearse(_ seconds: Double) {
        let whole = PocketDemo.meetings(now: Date())[0]
        live?.seconds = seconds
        live?.lines = whole.lines.filter { $0.at + 5 < seconds }
        live?.levels = whole.levels
        hearing = whole.lines.first { $0.at + 5 >= seconds && $0.at < seconds }?.text ?? ""
        waves = (0..<41).map { index -> Float in
            let x = Double(index), swell = abs(sin(x * 0.9) * cos(x * 0.35))
            return index < 9 ? 0.05 : Float(0.15 + swell * 0.85)
        }
    }
    #endif
}

/// Plays one moment of a meeting, and stops where the next line begins.
@MainActor
@Observable
final class MeetingPlayer {
    static let shared = MeetingPlayer()

    struct Moment: Equatable { var meeting: String; var at: Double; var end: Double; var text: String }
    private(set) var moment: Moment?
    /// 0 to 1 through the moment.
    private(set) var done = 0.0

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticking: Task<Void, Never>?

    /// The same moment again stops it. False when the sound is gone.
    func toggle(_ meeting: PocketMeeting, at second: Double) -> Bool {
        if moment?.meeting == meeting.id, moment?.at == second { stop(); return true }
        stop()
        let end = meeting.end(of: second)
        if !PocketDemo.isOn {
            guard let url = MeetingStore.sound(meeting.id), let player = try? AVAudioPlayer(contentsOf: url) else { return false }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            // A breath before, so the first word isn't cut.
            player.currentTime = max(0, second - 0.4)
            guard player.play() else { return false }
            self.player = player
        }
        moment = Moment(meeting: meeting.id, at: second, end: end, text: meeting.line(at: second)?.text ?? "")
        let began = Date()
        ticking = Task {
            while !Task.isCancelled {
                let now = player?.currentTime ?? second + Date().timeIntervalSince(began)
                done = min(1, max(0, (now - second) / max(0.1, end - second)))
                if now >= end || player?.isPlaying == false { stop(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return true
    }

    func stop() {
        ticking?.cancel(); ticking = nil
        guard moment != nil else { return }
        moment = nil; done = 0
        guard let player else { return }
        player.stop()
        self.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
