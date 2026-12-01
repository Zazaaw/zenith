// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: the island's notice for an app using a lot of CPU. An app
// whose processes together stay at or above 30% CPU for two minutes gets one
// notice, with Quit and Ignore. Percentages are Activity Monitor's (and Kill
// Process's): 100% is one full core, so a busy app on several cores can pass
// 100%. Pure decisions here, so the tests reach them: the rule, which app a
// process belongs to, the sustained window, the cooldown and Ignore, and the
// words. CpuHogService samples; ZenithNoticeCenter shows the notice.

enum CpuHogSupport {
    /// Percent of one core every sample must reach.
    static let threshold: Double = 30
    /// How long the samples must stay there, back to back.
    static let sustained: TimeInterval = 120
    /// Between samples; longer while Appearance's battery saver is saving.
    static let interval: TimeInterval = 30
    static let savingInterval: TimeInterval = 60
    /// Timers fire a little early or late: four 30 s samples still make two
    /// minutes, and three never do.
    static let slack: TimeInterval = 5
    /// A longer wait between two samples (a sleep, a locked screen, the
    /// island away) says nothing about the time between, so it starts over.
    static let maximumGap: TimeInterval = 90
    /// The same app is told at most once in this long.
    static let cooldown: TimeInterval = 30 * 60
    /// A parent chain longer than this is not followed further.
    static let maximumDepth = 32

    /// On unless turned off with the island's notices; and only with the island on.
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        NotchSupport.isEnabled(in: defaults) && (defaults.object(forKey: DefaultsKey.notchNoticeCpuHog) as? Bool ?? true)
    }

    static func interval(savingBattery: Bool) -> TimeInterval {
        savingBattery ? savingInterval : interval
    }

    /// CPU time used over the wall time it was used in, 100 for one full core.
    static func percent(cpuNanoseconds: UInt64, elapsed: TimeInterval) -> Double {
        guard elapsed > 0, elapsed.isFinite else { return 0 }
        return Double(cpuNanoseconds) / (elapsed * 1_000_000_000) * 100
    }

    /// Whether a sample counts toward the sustained window.
    static func isHigh(_ percent: Double) -> Bool {
        percent.isFinite && percent >= threshold
    }
}

// MARK: - Which app a process belongs to

/// What the attribution reads of one process.
struct CpuHogProcess: Equatable {
    var parent: Int32
    /// The process macOS holds responsible for it, itself when none.
    var responsible: Int32
    /// Its executable, when it can be read.
    var path: String?
    /// It has a controlling terminal: started from a shell, so the person's
    /// own work (a build, a script), not the app that hosts the terminal.
    var terminal: Bool
}

enum CpuHogAttribution {
    /// The regular app `pid` belongs to, among `apps` (pid → bundle path), or
    /// nil: the app itself; else, unless run from a terminal, the app whose
    /// bundle holds its executable (Chrome Helper, Code Helper, WhatsApp's
    /// helpers), the app macOS holds responsible for it (Safari's WebKit
    /// processes), or the first app up its parent chain.
    static func owner(of pid: Int32, apps: [Int32: String], process: (Int32) -> CpuHogProcess?) -> Int32? {
        guard pid > 0 else { return nil }
        if apps[pid] != nil { return pid }
        guard let info = process(pid), !info.terminal else { return nil }
        if let path = info.path, let app = app(containing: path, apps: apps) { return app }
        if info.responsible != pid, apps[info.responsible] != nil { return info.responsible }
        var seen: Set<Int32> = [pid]
        var current = info.parent
        for _ in 0..<CpuHogSupport.maximumDepth {
            // launchd (1) and the kernel (0) own everything; they are no app.
            guard current > 1, seen.insert(current).inserted else { return nil }
            if apps[current] != nil { return current }
            guard let next = process(current), !next.terminal else { return nil }
            current = next.parent
        }
        return nil
    }

    /// The app whose bundle holds `path`; the deepest bundle when one app
    /// sits inside another's.
    static func app(containing path: String, apps: [Int32: String]) -> Int32? {
        var best: (pid: Int32, length: Int)?
        for (pid, bundle) in apps where !bundle.isEmpty {
            let root = bundle.hasSuffix("/") ? bundle : bundle + "/"
            guard path.hasPrefix(root) else { continue }
            let length = root.utf8.count
            if let current = best, current.length > length || (current.length == length && current.pid < pid) { continue }
            best = (pid, length)
        }
        return best?.pid
    }
}

// MARK: - The sustained window, the cooldown and Ignore

/// A running regular app as one sample sees it.
struct CpuHogApp: Hashable {
    let pid: Int32
    /// The app across launches (its bundle identifier, else its path): what
    /// the cooldown remembers.
    let identity: String
}

/// An app to tell about.
struct CpuHogFinding: Equatable {
    let pid: Int32
    let identity: String
    /// The last sample, rounded.
    let percent: Int
    /// How long every sample has been high.
    let duration: TimeInterval
}

/// Turns samples into findings. A sample is each running regular app's CPU
/// over the seconds since the one before. An app is found once its samples
/// have been high back to back for two minutes, unless Ignore was chosen for
/// this launch of it or it was told about less than 30 minutes ago.
struct CpuHogTracker {
    /// Seconds each app has been high, back to back.
    private(set) var runs: [Int32: TimeInterval] = [:]
    /// When each app was last told about, by identity.
    private var told: [String: TimeInterval] = [:]
    /// Launches the person chose Ignore for, until they quit.
    private(set) var ignored: Set<Int32> = []

    /// Apps whose last sample was high.
    var hogging: Set<Int32> { Set(runs.keys) }

    mutating func record(_ usage: [CpuHogApp: Double], elapsed: TimeInterval, now: TimeInterval) -> [CpuHogFinding] {
        // Ignore lasts until the app quits; a relaunch has a new pid.
        ignored.formIntersection(Set(usage.keys.map(\.pid)))
        told = told.filter { now - $0.value < CpuHogSupport.cooldown }
        guard elapsed > 0, elapsed.isFinite, elapsed <= CpuHogSupport.maximumGap else {
            runs.removeAll()
            return []
        }
        var next: [Int32: TimeInterval] = [:]
        var findings: [CpuHogFinding] = []
        for (app, percent) in usage where CpuHogSupport.isHigh(percent) {
            let run = (runs[app.pid] ?? 0) + elapsed
            next[app.pid] = run
            guard run + CpuHogSupport.slack >= CpuHogSupport.sustained, !ignored.contains(app.pid),
                  told[app.identity] == nil else { continue }
            told[app.identity] = now
            findings.append(CpuHogFinding(pid: app.pid, identity: app.identity, percent: Int(percent.rounded()),
                                          duration: run))
        }
        runs = next
        return findings.sorted { $0.percent != $1.percent ? $0.percent > $1.percent : $0.pid < $1.pid }
    }

    /// Ignore: nothing more about this launch of the app.
    mutating func ignore(_ pid: Int32) {
        ignored.insert(pid)
    }

    /// The next sample is a baseline: what was counted starts over.
    mutating func reset() {
        runs.removeAll()
    }
}

// MARK: - Words

enum CpuHogFormat {
    /// "WhatsApp is using 32% CPU".
    static func title(app: String, percent: Int, text: ZenithCpuHogStrings) -> String {
        text.title.replacingOccurrences(of: "{app}", with: app)
            .replacingOccurrences(of: "{percent}", with: "\(max(0, percent))")
    }

    /// "for 2 minutes", "for over an hour", "for over 3 hours".
    static func duration(_ seconds: TimeInterval, text: ZenithCpuHogStrings) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes == 1 { return text.forMinute }
        if minutes < 60 { return text.forMinutes.replacingOccurrences(of: "{n}", with: "\(minutes)") }
        let hours = minutes / 60
        return hours == 1 ? text.forOverAnHour : text.forOverHours.replacingOccurrences(of: "{n}", with: "\(hours)")
    }

    /// The capsule notice for a finding: the app's icon, the title, how long
    /// below, and Quit and Ignore. One per launch of the app.
    static func notice(_ finding: CpuHogFinding, name: String, app: URL, text: ZenithCpuHogStrings) -> ZenithNotice {
        ZenithNotice(kind: .cpuHog, key: ZenithNoticeKey.cpuHog(finding.pid),
                     title: title(app: name, percent: finding.percent, text: text),
                     subtitle: duration(finding.duration, text: text), glyph: .app(app),
                     accessory: .choice(primary: text.quit, secondary: text.ignore), action: .cpuHog(finding.pid))
    }
}
