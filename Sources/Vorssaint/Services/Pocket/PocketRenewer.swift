// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Combine
import Foundation

/// Zenith fork: renews apps installed with a free Apple ID (Pocket, and any
/// other app whose install script leaves a note, PocketRenewSupport) before
/// their 7 days run out. In an app's last two days it runs the script again
/// with --renew, which builds, installs over the app (keeping its data) and
/// notes the new date; the script exits 3 when the iPhone isn't around, and
/// this tries again in half an hour. One timer waits for the next moment
/// anything is due; nothing polls. A renewed app says so in the island.
///
/// It runs while Pocket is on, never in tests, the selftest or the catalog
/// (`ZenithQuiet`), and only one script at a time (each is a full Xcode
/// build). "Renew Now" in Settings, or on the expiry notice, runs one at once.
/// Used on the main thread.
final class PocketRenewer: ObservableObject {
    static let shared = PocketRenewer()

    /// The notes, by name; what Settings lists.
    @Published private(set) var records: [SideloadRecord] = []
    /// The app being renewed right now, by bundle.
    @Published private(set) var renewing: String?
    /// Each app's last attempt this launch.
    @Published private(set) var last: [String: (at: Date, outcome: SideloadOutcome)] = [:]

    private var running = false
    private var timer: Timer?
    private var process: Process?

    private init() {}

    private var text: ZenithPocketExpiryStrings { ZenithStrings.pocketExpiry(L10n.shared.language) }

    /// From PocketService's sync (a preference, pairing, the Mac waking).
    func sync() {
        running = PocketService.isEnabled && !ZenithQuiet.isOn
        reload()
        schedule(now: Date())
    }

    /// The note for an app, by bundle.
    func record(_ bundle: String) -> SideloadRecord? { records.first { $0.bundle == bundle } }

    /// Settings' and the notice's button: now, whatever the date.
    func renewNow(_ bundle: String) {
        reload()
        guard renewing == nil, !ZenithQuiet.isOn, let record = record(bundle) else { ZenithQuiet.beep(); return }
        attempt(record)
    }

    // MARK: Scheduling

    private func reload() {
        let fresh = SideloadRenewRules.load()
        if fresh != records { records = fresh }
    }

    /// Tries what is due now, then sets the timer for the next moment.
    private func schedule(now: Date) {
        timer?.invalidate()
        timer = nil
        guard running, SideloadRenewRules.autoOn() else { return }
        if renewing == nil, let due = records.first(where: { isDue($0, now: now) }) {
            attempt(due)
            return   // the attempt's end schedules again
        }
        let next = records.compactMap { record -> Date? in
            SideloadRenewRules.nextCheck(record, last: lastAttempt(record), now: now)
        }.min()
        guard let next, renewing == nil else { return }
        let timer = Timer(fire: max(next, now.addingTimeInterval(5)), interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.reload()
            self.schedule(now: Date())
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func isDue(_ record: SideloadRecord, now: Date) -> Bool {
        guard SideloadRenewRules.due(record, now: now),
              let next = SideloadRenewRules.nextCheck(record, last: lastAttempt(record), now: now) else { return false }
        return next <= now
    }

    /// The last attempt, as long as it was for the note as it stands (a new
    /// install by hand starts afresh).
    private func lastAttempt(_ record: SideloadRecord) -> (at: Date, outcome: SideloadOutcome)? {
        guard let last = last[record.bundle] else { return nil }
        if let installed = record.installedAt, installed > last.at { return nil }
        return last
    }

    // MARK: Running the script

    private func attempt(_ record: SideloadRecord) {
        let command = SideloadRenewRules.command(record)
        guard FileManager.default.isExecutableFile(atPath: command.executable.path),
              FileManager.default.fileExists(atPath: command.arguments[0]) else {
            finish(record, outcome: .failed(-1))
            return
        }
        let log = SideloadRenewRules.log(for: record)
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try? FileHandle(forWritingTo: log)

        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.directory
        var environment = ProcessInfo.processInfo.environment
        environment["DEVELOPER_DIR"] = environment["DEVELOPER_DIR"] ?? "/Applications/Xcode.app/Contents/Developer"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output ?? FileHandle.nullDevice
        process.standardError = output ?? FileHandle.nullDevice
        process.qualityOfService = .utility
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            try? output?.close()
            DispatchQueue.main.async { self?.ended(record, status: status) }
        }
        do {
            try process.run()
        } catch {
            try? output?.close()
            finish(record, outcome: .failed(-1))
            return
        }
        self.process = process
        renewing = record.bundle
    }

    private func ended(_ before: SideloadRecord, status: Int32) {
        process = nil
        renewing = nil
        reload()
        finish(before, outcome: SideloadRenewRules.outcome(status: status, before: before, after: record(before.bundle)))
    }

    private func finish(_ record: SideloadRecord, outcome: SideloadOutcome) {
        let now = Date()
        last[record.bundle] = (now, outcome)
        if case .renewed(let until) = outcome {
            let words = SideloadText.renewed(self.record(record.bundle) ?? record, until: until,
                                             locale: L10n.shared.language.formattingLocale(), text: text)
            ZenithNoticeCenter.shared.sideloadRenewed(title: words.title, subtitle: words.subtitle)
            // Pocket's reminder learns the new date now, not at the phone's next report.
            if record.bundle == PocketRenewer.pocketBundle, let until {
                PocketExpiryReminder.shared.received(until, phone: record.deviceName, readAt: now)
            }
        }
        schedule(now: now)
    }

    /// Pocket's bundle, as its install script notes it.
    static let pocketBundle = "id.satuvisual.zenith.pocket"
}
