// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the notice for an app using a lot of CPU. The switch (on by
/// default, only with the island); percentages on Activity Monitor's scale;
/// which app a process belongs to (the app, its bundle's helpers, the app
/// responsible for it, its parent chain, never a terminal's commands); the
/// sustained window (four 30 s samples, or two 60 s ones, every one high; a
/// spike or a dip never counts, a long gap starts over); the 30-minute
/// cooldown and Ignore; the words and the notice itself. No sampling.
enum CpuHogTests {
    static func run(_ suite: TestSuite) {
        suite.run("cpu hog settings") { settings(suite) }
        suite.run("cpu hog percent") { percent(suite) }
        suite.run("cpu hog attribution") { attribution(suite) }
        suite.run("cpu hog sustained") { sustained(suite) }
        suite.run("cpu hog cooldown and ignore") { cooldown(suite) }
        suite.run("cpu hog words") { words(suite) }
        suite.run("cpu hog notice") { notice(suite) }
    }

    // MARK: Settings

    private static func settings(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.cpu-hog"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: AppFeature.notch.availabilityKey)
        defaults.set(true, forKey: DefaultsKey.notchEnabled)
        suite.expect(CpuHogSupport.isEnabled(in: defaults), "on by default once the island is on")
        suite.expect(Defaults.registeredDefaults[DefaultsKey.notchNoticeCpuHog] as? Bool == true,
                     "registered on, so it travels with the settings backup")
        defaults.set(false, forKey: DefaultsKey.notchNoticeCpuHog)
        suite.expect(!CpuHogSupport.isEnabled(in: defaults), "its switch with the island's notices turns it off")
        defaults.set(true, forKey: DefaultsKey.notchNoticeCpuHog)
        defaults.set(false, forKey: DefaultsKey.notchEnabled)
        suite.expect(!CpuHogSupport.isEnabled(in: defaults), "nothing samples while the island is off")

        suite.expect(CpuHogSupport.interval(savingBattery: false) == 30 && CpuHogSupport.interval(savingBattery: true) == 60,
                     "a sample every 30 s, every 60 s while the battery saver is saving")
        suite.expect(CpuHogSupport.threshold == 30 && CpuHogSupport.sustained == 120 && CpuHogSupport.cooldown == 30 * 60,
                     "the owner's rule: above 30% for 2 minutes, at most once in 30 minutes")
    }

    // MARK: Percent

    private static func percent(_ suite: TestSuite) {
        suite.expect(CpuHogSupport.percent(cpuNanoseconds: 15_000_000_000, elapsed: 30) == 50,
                     "15 s of CPU in 30 s is 50%")
        suite.expect(CpuHogSupport.percent(cpuNanoseconds: 90_000_000_000, elapsed: 30) == 300,
                     "three busy cores read 300%, as Activity Monitor shows them")
        suite.expect(CpuHogSupport.percent(cpuNanoseconds: 1_000, elapsed: 0) == 0
                        && CpuHogSupport.percent(cpuNanoseconds: 1_000, elapsed: .nan) == 0,
                     "no time, no percentage")
        suite.expect(CpuHogSupport.isHigh(30) && CpuHogSupport.isHigh(31.5) && !CpuHogSupport.isHigh(29.9)
                        && !CpuHogSupport.isHigh(.nan),
                     "30% counts, 29.9% does not")
    }

    // MARK: Attribution

    private static let whatsApp: Int32 = 500
    private static let chrome: Int32 = 600
    private static let terminal: Int32 = 700
    private static let safari: Int32 = 800
    private static let apps: [Int32: String] = [
        whatsApp: "/Applications/WhatsApp.app",
        chrome: "/Applications/Google Chrome.app",
        terminal: "/System/Applications/Utilities/Terminal.app",
        safari: "/Applications/Safari.app",
    ]

    private static func attribution(_ suite: TestSuite) {
        let processes: [Int32: CpuHogProcess] = [
            // Chrome's renderer, launched by Chrome, inside its bundle.
            601: CpuHogProcess(parent: chrome, responsible: chrome,
                               path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/131/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)",
                               terminal: false),
            // A WhatsApp helper launchd started, in WhatsApp's bundle.
            501: CpuHogProcess(parent: 1, responsible: 501,
                               path: "/Applications/WhatsApp.app/Contents/XPCServices/Helper.xpc/Contents/MacOS/Helper",
                               terminal: false),
            // Safari's web content: a system XPC service macOS holds Safari responsible for.
            801: CpuHogProcess(parent: 1, responsible: safari,
                               path: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent",
                               terminal: false),
            // A tool Chrome started from its own folder of tools, outside its bundle, then that tool's child.
            602: CpuHogProcess(parent: chrome, responsible: chrome, path: "/usr/bin/ditto", terminal: false),
            603: CpuHogProcess(parent: 602, responsible: 603, path: "/usr/bin/bsdtar", terminal: false),
            // A build run in Terminal: a shell and its compiler, with a controlling terminal.
            701: CpuHogProcess(parent: terminal, responsible: terminal, path: "/bin/zsh", terminal: true),
            702: CpuHogProcess(parent: 701, responsible: terminal, path: "/usr/bin/swift-frontend", terminal: true),
            // A daemon, and a process in a parent loop.
            900: CpuHogProcess(parent: 1, responsible: 900, path: "/usr/libexec/photoanalysisd", terminal: false),
            901: CpuHogProcess(parent: 902, responsible: 901, path: "/tmp/a", terminal: false),
            902: CpuHogProcess(parent: 901, responsible: 902, path: "/tmp/b", terminal: false),
            // A process whose path only starts like WhatsApp's bundle.
            950: CpuHogProcess(parent: 1, responsible: 950, path: "/Applications/WhatsApp.app2/Contents/MacOS/x",
                               terminal: false),
        ]
        func owner(_ pid: Int32) -> Int32? {
            CpuHogAttribution.owner(of: pid, apps: apps) { processes[$0] }
        }
        suite.expect(owner(whatsApp) == whatsApp && owner(terminal) == terminal, "an app is its own")
        suite.expect(owner(601) == chrome, "Chrome Helper counts as Chrome")
        suite.expect(owner(501) == whatsApp, "a helper in the app's bundle counts as the app, whoever launched it")
        suite.expect(owner(801) == safari, "Safari's web content counts as Safari, the app responsible for it")
        suite.expect(owner(602) == chrome && owner(603) == chrome, "what the app started counts as the app, up the parent chain")
        suite.expect(owner(701) == nil && owner(702) == nil,
                     "a command run in a terminal is the person's work, not the terminal app's")
        suite.expect(owner(900) == nil, "a daemon belongs to no app")
        suite.expect(owner(901) == nil, "a parent loop ends")
        suite.expect(owner(950) == nil, "a path only starting like a bundle's is not in it")
        suite.expect(owner(12_345) == nil && owner(0) == nil, "a process gone, or the kernel, belongs to no app")

        let nested: [Int32: String] = [1: "/Applications/Suite.app", 2: "/Applications/Suite.app/Contents/Applications/Tool.app"]
        suite.expect(CpuHogAttribution.app(containing: "/Applications/Suite.app/Contents/Applications/Tool.app/Contents/MacOS/Tool",
                                           apps: nested) == 2
                        && CpuHogAttribution.app(containing: "/Applications/Suite.app/Contents/MacOS/Suite", apps: nested) == 1,
                     "an app inside another's bundle is its own")
    }

    // MARK: Sustained

    private static let app = CpuHogApp(pid: whatsApp, identity: "net.whatsapp.WhatsApp")
    private static let other = CpuHogApp(pid: chrome, identity: "com.google.Chrome")

    private static func sustained(_ suite: TestSuite) {
        var tracker = CpuHogTracker()
        var now: TimeInterval = 1_000
        func sample(_ usage: [CpuHogApp: Double], elapsed: TimeInterval = 30) -> [CpuHogFinding] {
            now += elapsed
            return tracker.record(usage, elapsed: elapsed, now: now)
        }
        suite.expect(sample([app: 32]).isEmpty && sample([app: 31]).isEmpty && sample([app: 40]).isEmpty,
                     "three high samples are only 90 s")
        let found = sample([app: 32.4, other: 5])
        suite.expect(found == [CpuHogFinding(pid: whatsApp, identity: app.identity, percent: 32, duration: 120)],
                     "the fourth makes two minutes: the app, its last sample rounded, and how long")

        tracker = CpuHogTracker()
        var spikes: [CpuHogFinding] = []
        for value in [95.0, 2, 80, 3, 90, 1, 99, 4, 88, 2] { spikes += sample([app: value]) }
        suite.expect(spikes.isEmpty, "spikes never add up")

        tracker = CpuHogTracker()
        var dipped = sample([app: 50]) + sample([app: 50]) + sample([app: 50]) + sample([app: 29]) + sample([app: 50])
        suite.expect(dipped.isEmpty, "one sample under 30% starts the count again")
        dipped = sample([app: 50]) + sample([app: 50])
        suite.expect(dipped.isEmpty && sample([app: 50]).count == 1, "four high samples after the dip find it")

        tracker = CpuHogTracker()
        suite.expect(sample([app: 45], elapsed: 60).isEmpty && sample([app: 45], elapsed: 60).count == 1,
                     "while saving battery, two 60 s samples make two minutes")

        tracker = CpuHogTracker()
        let early = sample([app: 45], elapsed: 29.4) + sample([app: 45], elapsed: 29.4) + sample([app: 45], elapsed: 29.4)
        suite.expect(early.isEmpty && sample([app: 45], elapsed: 29.4).count == 1,
                     "a timer firing a little early still finds it on the fourth sample")

        tracker = CpuHogTracker()
        _ = sample([app: 50]) + sample([app: 50]) + sample([app: 50])
        suite.expect(sample([app: 50], elapsed: 8 * 3_600).isEmpty && tracker.runs.isEmpty,
                     "a sample after a sleep starts over")
        suite.expect(sample([app: 50]).isEmpty, "and needs two minutes again")

        tracker = CpuHogTracker()
        _ = sample([app: 50, other: 60]) + sample([app: 50, other: 60]) + sample([app: 50, other: 60])
        let both = sample([app: 50, other: 140])
        suite.expect(both.map(\.pid) == [chrome, whatsApp], "each app on its own, the busiest first")
        suite.expect(tracker.hogging == [whatsApp, chrome], "both still hogging")
        _ = sample([app: 50, other: 3])
        suite.expect(tracker.hogging == [whatsApp], "an app that calmed down no longer hogs")
        _ = sample([other: 3])
        suite.expect(tracker.hogging.isEmpty, "an app that quit no longer hogs")
    }

    // MARK: Cooldown and Ignore

    private static func cooldown(_ suite: TestSuite) {
        var tracker = CpuHogTracker()
        var now: TimeInterval = 1_000
        func sample(_ usage: [CpuHogApp: Double]) -> [CpuHogFinding] {
            now += 30
            return tracker.record(usage, elapsed: 30, now: now)
        }
        var found: [CpuHogFinding] = []
        for _ in 0..<4 { found += sample([app: 50]) }
        suite.expect(found.count == 1, "told once")
        found = []
        for _ in 0..<59 { found += sample([app: 50]) }
        suite.expect(found.isEmpty, "not again within 30 minutes, however long it keeps going")
        found = sample([app: 50])
        suite.expect(found.count == 1 && found.first.map { $0.duration >= 30 * 60 } == true,
                     "again after 30 minutes, saying how long it has gone on")

        let relaunched = CpuHogApp(pid: 4_321, identity: app.identity)
        found = []
        for _ in 0..<10 { found += sample([relaunched: 50]) }
        suite.expect(found.isEmpty, "the same app relaunched waits out the 30 minutes too")

        tracker = CpuHogTracker()
        tracker.ignore(whatsApp)
        found = []
        for _ in 0..<80 { found += sample([app: 50]) }
        suite.expect(found.isEmpty && tracker.ignored == [whatsApp], "Ignore: nothing more about this launch")
        _ = sample([other: 1])
        suite.expect(tracker.ignored.isEmpty, "Ignore ends when the app quits")
        found = []
        for _ in 0..<4 { found += sample([CpuHogApp(pid: 777, identity: app.identity): 50]) }
        suite.expect(found.count == 1, "a new launch is told about again")
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        let text = ZenithStrings.cpuHog(.ja)
        suite.expect(CpuHogFormat.title(app: "WhatsApp", percent: 32, text: text) == "WhatsApp is using 32% CPU",
                     "the title names the app and its CPU")
        suite.expect(CpuHogFormat.title(app: "Google Chrome", percent: 412, text: text) == "Google Chrome is using 412% CPU",
                     "several cores read past 100%, as in Activity Monitor")
        suite.expect(CpuHogFormat.duration(120, text: text) == "for 2 minutes"
                        && CpuHogFormat.duration(118.2, text: text) == "for 2 minutes",
                     "two minutes, even from a timer a little early")
        suite.expect(CpuHogFormat.duration(32 * 60, text: text) == "for 32 minutes", "minutes under an hour")
        suite.expect(CpuHogFormat.duration(40, text: text) == "for 1 minute", "one minute in the singular")
        suite.expect(CpuHogFormat.duration(62 * 60, text: text) == "for over an hour"
                        && CpuHogFormat.duration(3 * 3_600 + 600, text: text) == "for over 3 hours",
                     "hours past the hour")
        suite.expect(text.quit == "Quit" && text.ignore == "Ignore" && text.toggle == "App using a lot of CPU",
                     "English in every language")
        suite.expect(text.toggleInfo.contains("30%") && text.toggleInfo.contains("2 minutes")
                        && text.toggleInfo.contains("30 minutes"),
                     "the ⓘ says the rule")
        suite.expect(CpuHogSearch.aliases.contains("cpu tinggi") && CpuHogSearch.aliases.contains("cpu"),
                     "search finds it by English and Indonesian words")
    }

    // MARK: Notice

    private static func notice(_ suite: TestSuite) {
        let text = ZenithStrings.cpuHog(.enUS)
        let url = URL(fileURLWithPath: "/Applications/WhatsApp.app")
        let made = CpuHogFormat.notice(CpuHogFinding(pid: whatsApp, identity: app.identity, percent: 32, duration: 120),
                                       name: "WhatsApp", app: url, text: text)
        suite.expect(made.kind == .cpuHog && made.key == ZenithNoticeKey.cpuHog(whatsApp)
                        && made.title == "WhatsApp is using 32% CPU" && made.subtitle == "for 2 minutes",
                     "one notice per launch, worded")
        suite.expect(made.glyph == .app(url) && made.accessory == .choice(primary: "Quit", secondary: "Ignore")
                        && made.action == .cpuHog(whatsApp),
                     "the app's icon, with Quit and Ignore for that launch")
        suite.expect(made.priority == 1 && made.duration == 8 && ZenithNoticeQueue.lifetime(.cpuHog) == 10 * 60,
                     "below battery and headphones, long enough to choose, and it waits out a full screen app")

        var queue = ZenithNoticeQueue()
        _ = queue.enqueue(made, now: 0)
        let again = CpuHogFormat.notice(CpuHogFinding(pid: whatsApp, identity: app.identity, percent: 40, duration: 150),
                                        name: "WhatsApp", app: url, text: text)
        let chromeNotice = CpuHogFormat.notice(CpuHogFinding(pid: chrome, identity: other.identity, percent: 90, duration: 120),
                                               name: "Google Chrome", app: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                                               text: text)
        suite.expect(queue.enqueue(again, now: 1) == .coalesced && queue.enqueue(chromeNotice, now: 2) == .queued
                        && queue.pending.count == 2,
                     "the same launch updates its notice; another app waits its turn")
        let battery = ZenithNotice(kind: .batteryLow, key: ZenithNoticeKey.batteryLow, title: "", subtitle: "")
        _ = queue.enqueue(battery, now: 3)
        suite.expect(queue.next(now: 4)?.kind == .batteryLow, "a low battery goes first")
        suite.expect(queue.next(now: 10 * 60 + 5) == nil, "after ten minutes waiting, it is no longer news")
    }
}
