// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Darwin

/// Zenith fork: watches for an app using a lot of CPU (CpuHogSupport) and
/// asks the island's notice center to say so. While the island and its
/// switch are on there is one timer, every 30 s (60 s while Appearance's
/// battery saver is saving). Each tick lists the regular apps, then, on a
/// utility queue, reads every process's CPU time with libproc (one
/// `proc_listallpids` and a `proc_pid_rusage` per process) and sums each
/// app's helpers into it; which app a process belongs to is worked out once
/// per process and remembered. Nothing runs between ticks, and nothing is
/// read while the screen is locked or the island is away. Off, nothing runs.
/// Tests, the selftest and the catalog never sample. Used on the main
/// thread, as the island's other services are.
final class CpuHogService {
    static let shared = CpuHogService()

    private var timer: DispatchSourceTimer?
    private var interval: TimeInterval = 0
    private var generation = 0
    private var tracker = CpuHogTracker()
    /// The regular apps the last sample saw, for Quit and the notice.
    private var apps: [Int32: NSRunningApplication] = [:]
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.cpu-hog", qos: .utility)
    /// Used on `queue` only.
    private var sampler = CpuHogSampler()

    private init() {}

    private var text: ZenithCpuHogStrings { ZenithStrings.cpuHog(L10n.shared.language) }

    // MARK: Life

    /// Follows the preferences: called with the island's own.
    func syncWithPreferences() {
        guard !ZenithQuiet.isOn, CpuHogSupport.isEnabled() else { return stop() }
        guard timer == nil else { return }
        schedule(CpuHogSupport.interval(savingBattery: savingBattery))
    }

    func stop() {
        timer?.cancel()
        timer = nil
        interval = 0
        startOver()
        apps.removeAll()
    }

    private var savingBattery: Bool {
        MainActor.assumeIsolated { ZenithAppearance.shared.isSavingBattery }
    }

    private func schedule(_ seconds: TimeInterval) {
        timer?.cancel()
        interval = seconds
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // The first tick only takes the baseline.
        timer.schedule(deadline: .now() + 1, repeating: seconds, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    /// The next sample is a baseline.
    private func startOver() {
        generation += 1
        tracker.reset()
        queue.async { [weak self] in self?.sampler.reset() }
    }

    // MARK: Sampling

    private func tick() {
        guard timer != nil else { return }
        let wanted = CpuHogSupport.interval(savingBattery: savingBattery)
        if wanted != interval { schedule(wanted) }
        // Locked, or the island away: nothing could show, so nothing is read.
        guard NotchService.shared.acceptsUserInteraction else { return startOver() }
        let own = ProcessInfo.processInfo.processIdentifier
        let ownBundle = Bundle.main.bundleURL.standardizedFileURL
        var running: [Int32: NSRunningApplication] = [:]
        var bundles: [Int32: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isTerminated {
            let pid = app.processIdentifier
            // Zenith is never reported, whichever copy of it runs.
            guard pid > 0, pid != own, let url = app.bundleURL?.standardizedFileURL, url != ownBundle,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { continue }
            running[pid] = app
            bundles[pid] = url.resolvingSymlinksInPath().path
        }
        let token = generation
        queue.async { [weak self] in
            guard let self else { return }
            let sample = self.sampler.sample(apps: bundles)
            DispatchQueue.main.async { self.receive(sample, apps: running, bundles: bundles, token: token) }
        }
    }

    private func receive(_ sample: CpuHogSampler.Sample?, apps running: [Int32: NSRunningApplication],
                         bundles: [Int32: String], token: Int) {
        guard timer != nil, token == generation else { return }
        apps = running
        guard let sample else { return }
        var usage: [CpuHogApp: Double] = [:]
        for (pid, app) in running {
            usage[CpuHogApp(pid: pid, identity: app.bundleIdentifier ?? bundles[pid] ?? "\(pid)")] = sample.usage[pid] ?? 0
        }
        let findings = tracker.record(usage, elapsed: sample.elapsed, now: ProcessInfo.processInfo.systemUptime)
        ZenithNoticeCenter.shared.cpuHogsChanged(hogging: tracker.hogging, running: Set(running.keys))
        for finding in findings {
            guard let app = running[finding.pid], let url = app.bundleURL else { continue }
            let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
            ZenithNoticeCenter.shared.cpuHogSpotted(CpuHogFormat.notice(finding, name: name, app: url, text: text))
        }
    }

    // MARK: Choices

    /// Quit: asks the app to quit as its own Quit would, so it can save
    /// first or decline. Only the launch the notice was about.
    func quit(_ pid: Int32) {
        guard let app = apps[pid], !app.isTerminated else { return }
        tracker.ignore(pid)
        if !app.terminate() { ZenithQuiet.beep() }
    }

    /// Ignore: nothing more about this launch of the app.
    func ignore(_ pid: Int32) {
        tracker.ignore(pid)
    }
}

/// Reads every process's CPU time and sums it by app. Used on the sampling
/// queue only.
private struct CpuHogSampler {
    struct Sample {
        /// Seconds since the sample before.
        let elapsed: TimeInterval
        /// Percent of one core, by the app's pid.
        let usage: [Int32: Double]
    }

    private struct Reading {
        /// When the process started, so a reused pid is another process.
        let start: UInt64
        /// User and system CPU, in nanoseconds.
        let total: UInt64
    }

    private var previous: (time: TimeInterval, readings: [Int32: Reading])?
    /// Each process's app (or none), by its start, worked out once; a
    /// process without one is looked at again when the apps change.
    private var owners: [Int32: (start: UInt64, owner: Int32?)] = [:]
    private var knownApps: Set<Int32> = []

    mutating func reset() {
        previous = nil
    }

    /// Nil for the first sample, which is the baseline.
    mutating func sample(apps: [Int32: String]) -> Sample? {
        let now = ProcessInfo.processInfo.systemUptime
        let readings = Self.readings()
        defer { previous = (now, readings) }
        let appPids = Set(apps.keys)
        let appsChanged = appPids != knownApps
        knownApps = appPids
        owners = owners.filter { pid, known in
            readings[pid]?.start == known.start && (known.owner.map { apps[$0] != nil } ?? !appsChanged)
        }
        guard let previous, now > previous.time, !apps.isEmpty else { return nil }
        let elapsed = now - previous.time
        var usage: [Int32: Double] = [:]
        var infos: [Int32: CpuHogProcess?] = [:]
        for (pid, reading) in readings {
            guard let before = previous.readings[pid], before.start == reading.start, reading.total > before.total,
                  let owner = owner(of: pid, start: reading.start, apps: apps, infos: &infos) else { continue }
            usage[owner, default: 0] += CpuHogSupport.percent(cpuNanoseconds: reading.total - before.total, elapsed: elapsed)
        }
        return Sample(elapsed: elapsed, usage: usage)
    }

    private mutating func owner(of pid: Int32, start: UInt64, apps: [Int32: String],
                                infos: inout [Int32: CpuHogProcess?]) -> Int32? {
        if let known = owners[pid], known.start == start { return known.owner }
        let owner = CpuHogAttribution.owner(of: pid, apps: apps) { pid in
            if let info = infos[pid] { return info }
            let info = Self.process(pid)
            infos[pid] = info
            return info
        }
        owners[pid] = (start, owner)
        return owner
    }

    /// Every process libproc lets this user read: its start and CPU time.
    private static func readings() -> [Int32: Reading] {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return [:] }
        let estimate = max(1, Int(proc_listallpids(nil, 0)))
        var pids = [pid_t](repeating: 0, count: estimate + 64)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [:] }
        var readings: [Int32: Reading] = [:]
        readings.reserveCapacity(Int(count))
        for pid in pids.prefix(min(Int(count), pids.count)) where pid > 0 {
            var info = rusage_info_current()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, rebound)
                }
            }
            guard status == 0 else { continue }
            let ticks = info.ri_user_time.addingReportingOverflow(info.ri_system_time)
            guard !ticks.overflow,
                  let nanoseconds = MetricFormat.machTimeNanoseconds(ticks.partialValue, numerator: timebase.numer,
                                                                     denominator: timebase.denom) else { continue }
            readings[pid] = Reading(start: info.ri_proc_start_abstime, total: nanoseconds)
        }
        return readings
    }

    /// What the attribution needs of one process, nil once it has gone.
    private static func process(_ pid: Int32) -> CpuHogProcess? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let path = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        return CpuHogProcess(parent: Int32(info.pbi_ppid), responsible: ResponsibleProcess.owner(of: pid), path: path,
                             terminal: info.pbi_flags & UInt32(PROC_FLAG_CONTROLT) != 0)
    }
}
