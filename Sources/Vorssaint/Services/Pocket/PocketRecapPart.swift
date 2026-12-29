// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Combine
import CoreGraphics
import Foundation

/// Zenith fork: what Pocket's recaps and notifications need from the Mac
/// beyond the first round: the day log (`PocketDayLog`), the prayers of the
/// next days, and whether anyone is at the Mac while Claude Code waits.
final class PocketRecapPart: PocketPart {
    /// Days of prayers sent ahead of today's.
    private static let daysAhead = 3
    /// WakaTime is read this often for the recap when nothing else reads it.
    private static let readEvery: TimeInterval = 15 * 60

    private var context: PocketPartContext?
    private var sinks: Set<AnyCancellable> = []
    private var log = PocketDayLog()
    /// The end of each session's last counted turn.
    private var counted: [String: Date] = [:]
    private var readTimer: Timer?
    private var idleTimer: Timer?
    private var idle = false
    private var prayers: (day: String, place: SkyPlace, list: [PocketMacState.Prayer])?

    func start(_ context: PocketPartContext) {
        self.context = context
        log = UserDefaults.standard.data(forKey: PocketDayLog.key)
            .flatMap { try? JSONDecoder().decode(PocketDayLog.self, from: $0) } ?? PocketDayLog()
        if log.since.isEmpty {
            log.since = WakaTimeSupport.dayKey(Date())
            save()
        }
        // What ended before the link came up was counted then, or never will be.
        for session in ClaudeHooksService.shared.sessions { counted[session.id] = session.finished }
        ClaudeHooksService.shared.$sessions.receive(on: DispatchQueue.main).sink { [weak self] in self?.sessionsChanged($0) }.store(in: &sinks)
        MainActor.assumeIsolated {
            WakaTimeService.shared.$today.receive(on: DispatchQueue.main).sink { [weak self] in self?.codingRead($0) }.store(in: &sinks)
        }
        let timer = Timer(timeInterval: Self.readEvery, repeats: true) { _ in Self.readCoding() }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        readTimer = timer
        Self.readCoding()
    }

    func stop() {
        sinks = []
        readTimer?.invalidate(); readTimer = nil
        idleTimer?.invalidate(); idleTimer = nil
        idle = false
        context = nil
    }

    func fill(_ state: inout PocketMacState) {
        let now = Date()
        let shares = state.claude != nil
        state.recap = MainActor.assumeIsolated {
            let service = WakaTimeService.shared
            var recap = log.recap(history: service.history, goalMinutes: service.goalMinutes, now: now, calendar: PocketRecapPresentation.calendar())
            if !shares {
                recap.projects = []
                recap.days = recap.days.map { PocketRecap.Day(key: $0.key, seconds: $0.seconds) }
            }
            return recap
        }
        state.prayersAhead = ahead(now: now)
        if idle { state.idle = true }
    }

    // MARK: Claude Code

    private func sessionsChanged(_ sessions: [ClaudeHooksSupport.Session]) {
        var changed = false
        for session in sessions {
            guard let finished = session.finished, counted[session.id] != finished else { continue }
            counted[session.id] = finished
            let files = Set(session.steps.filter { $0.writes && $0.phase != .failed }.compactMap(\.target)).count
            log.finished(session.folder.isEmpty ? "Claude Code" : session.folder, files: files, on: WakaTimeSupport.dayKey(finished))
            changed = true
        }
        if changed {
            save()
            context?.changed()
        }
        // Someone may have left the Mac while Claude waits: look now and then.
        let waits = sessions.contains { if case .working = $0.state { return false } else { return true } }
        watchIdle(waits)
    }

    private func watchIdle(_ on: Bool) {
        guard on else {
            idleTimer?.invalidate(); idleTimer = nil
            if idle { idle = false; context?.changed() }
            return
        }
        guard idleTimer == nil else { return }
        let timer = Timer(timeInterval: PocketIdleRules.check, repeats: true) { [weak self] _ in self?.checkIdle() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
        checkIdle()
    }

    private func checkIdle() {
        let any = CGEventType(rawValue: ~0) ?? .null
        let next = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) >= PocketIdleRules.after
        guard next != idle else { return }
        idle = next
        context?.changed()
    }

    // MARK: Coding

    private static func readCoding() {
        MainActor.assumeIsolated {
            let service = WakaTimeService.shared
            if service.hasToken || WakaTimeSupport.hasConfiguration() { service.refreshIfStale() }
        }
    }

    private func codingRead(_ today: WakaTimeSupport.Today?) {
        guard let today else { return }
        var next = log
        next.read(today.languages.map { ($0.name, $0.seconds) }, on: today.date)
        guard next != log else { return }
        log = next
        save()
        context?.changed()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(log) { UserDefaults.standard.set(data, forKey: PocketDayLog.key) }
    }

    // MARK: Prayers

    /// The next days' prayers, worked out once a day.
    private func ahead(now: Date) -> [PocketMacState.Prayer]? {
        let sky = SkyService.shared
        guard let today = sky.currentDay(now: now) else { return nil }
        let key = WakaTimeSupport.dayKey(now)
        if let prayers, prayers.day == key, prayers.place == today.place { return prayers.list }
        let language = L10n.shared.language
        let list = (1...Self.daysAhead).flatMap { offset -> [PocketMacState.Prayer] in
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: now),
                  let day = SkyDay.make(containing: date, place: today.place, configuration: today.configuration).today else { return [] }
            return Prayer.obligatory.compactMap { prayer in
                day.time(prayer).map { PocketMacState.Prayer(name: sky.name(prayer, language: language), at: $0) }
            }
        }
        prayers = (key, today.place, list)
        return list
    }
}
