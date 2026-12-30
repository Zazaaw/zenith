// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Observation
import PocketKit
import UIKit

/// The alarm, on this iPhone only.
@MainActor
@Observable
final class AlarmStore {
    static let shared = AlarmStore()

    enum Cover: Identifiable, Equatable { case real, trying; var id: Self { self } }

    private(set) var alarm: PocketAlarm
    private(set) var denied = false
    /// The picture of the sink to find again, as Vision sees it.
    private(set) var sink: Data?
    /// The ring page is up, for real or to try it.
    var cover: Cover?

    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var planning: Task<Void, Never>?
    private static var file: URL { URL.applicationSupportDirectory.appending(path: "alarm.json") }
    private static var print: URL { URL.applicationSupportDirectory.appending(path: "alarm-sink.print") }

    private init() {
        alarm = PocketDemo.isOn ? PocketDemo.alarm(now: Date()) : (try? JSONDecoder().decode(PocketAlarm.self, from: Data(contentsOf: Self.file))) ?? PocketAlarm()
        sink = PocketDemo.isOn ? nil : try? Data(contentsOf: Self.print)
    }

    /// On opening: more rings for the mornings ahead, and the ring page when one is waiting.
    func opened() {
        guard !PocketDemo.isOn, alarm.on else { return }
        Task { await plan() }
        look()
        watch?.cancel()
        // Open at the very minute it rings, the page comes up by itself.
        guard let next = alarm.next(after: Date()).first else { return }
        watch = Task {
            try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow + 0.5))
            guard !Task.isCancelled else { return }
            look()
        }
    }

    func look() { if alarm.waiting(at: Date()) != nil, cover != .real { cover = .real } }

    func change(_ edit: (inout PocketAlarm) -> Void) {
        edit(&alarm)
        save()
        guard !PocketDemo.isOn else { return }
        Task {
            // Dragging the bell changes the minute many times over; the last one counts.
            let minute = alarm.minute
            try? await Task.sleep(for: .milliseconds(400))
            guard minute == alarm.minute else { return }
            if alarm.on { denied = !(await AlarmRinger.ask()) }
            await plan(silence: true)
            opened()
        }
    }

    /// Quiet until the next ring.
    func quiet() async { await plan(silence: true) }
    func setOut() async { alarm.setOut(at: Date()); save(); await plan(silence: true) }
    func up() async -> PocketAlarm.Morning? {
        let morning = alarm.up(at: Date())
        save()
        await plan(silence: true)
        return morning
    }

    func plan(silence: Bool = false) async {
        guard !PocketDemo.isOn else { return }
        // One after the other, so two never undo each other.
        let before = planning
        let task = Task { await before?.value; await AlarmRinger.hold(alarm.plan(at: Date()), mission: alarm.mission, silence: silence) }
        planning = task
        await task.value
        denied = alarm.on && AlarmRinger.denied
    }

    func learned(_ data: Data) {
        sink = data
        guard !PocketDemo.isOn else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.print, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func save() {
        guard !PocketDemo.isOn, let data = try? JSONEncoder().encode(alarm) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
