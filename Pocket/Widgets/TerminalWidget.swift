// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppIntents
import PocketKit
import SwiftUI
import WidgetKit

/// A small macOS terminal on the Home Screen: this iPhone, the Mac and
/// Claude Code, each as commands and what they answer (`PocketTerminal`).
struct TerminalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PocketTerminal", provider: TerminalProvider()) { entry in
            TerminalView(entry: entry)
        }
        .configurationDisplayName("Terminal")
        .description("Your iPhone, your Mac and Claude Code, as a terminal.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct TerminalEntry: TimelineEntry {
    let date: Date
    var snapshot: PocketWidgetSnapshot?
    var paired: Bool
    var phone: PocketTerminal.Phone
    var tab: PocketTerminal.Tab
    var follows: Bool

    /// The widget gallery's.
    static func sample(_ now: Date = Date()) -> TerminalEntry {
        TerminalEntry(date: now, snapshot: PocketEntry.sample(now).snapshot, paired: true,
                      phone: .init(percent: 94, charging: false, freeBytes: 29_600_000_000, openedAt: now.addingTimeInterval(-1800)),
                      tab: .phone, follows: false)
    }
}

struct TerminalProvider: TimelineProvider {
    func placeholder(in context: Context) -> TerminalEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (TerminalEntry) -> Void) {
        if context.isPreview { completion(.sample()); return }
        let done = TerminalDone(completion)
        Task { done.call(await Self.entry(now: Date())) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TerminalEntry>) -> Void) {
        let done = TerminalDone(completion)
        Task {
            let now = Date()
            let first = await Self.entry(now: now)
            let entries = PocketWidgetPresentation.entryDates(first.snapshot, now: now).map { date in
                TerminalEntry(date: date, snapshot: first.snapshot, paired: first.paired, phone: first.phone, tab: first.tab, follows: first.follows)
            }
            done.call(Timeline(entries: entries, policy: .after(now.addingTimeInterval(PocketWidgetPresentation.timelineSpan))))
        }
    }

    private static func entry(now: Date) async -> TerminalEntry {
        let (snapshot, paired) = await PocketProvider.read(now: now)
        let battery = await PhoneReading.now(name: nil) ?? snapshot?.phone
        let free = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        return TerminalEntry(date: now, snapshot: snapshot, paired: paired,
                             phone: .init(percent: battery?.percent, charging: battery?.charging ?? false,
                                          freeBytes: free, openedAt: WidgetVault.openedAt),
                             tab: WidgetVault.terminalTab, follows: WidgetVault.followsClaude)
    }
}

/// WidgetKit's completion, called once from the task that built the entries.
private struct TerminalDone<Value>: @unchecked Sendable {
    let call: (Value) -> Void
    init(_ call: @escaping (Value) -> Void) { self.call = call }
}

struct TerminalTabIntent: AppIntent {
    static let title: LocalizedStringResource = "Show a Terminal Tab"
    static let isDiscoverable = false

    @Parameter(title: "Tab") var tab: String

    init() {}
    init(_ tab: PocketTerminal.Tab) { self.tab = tab.rawValue }

    func perform() async throws -> some IntentResult {
        if let tab = PocketTerminal.Tab(rawValue: tab) { WidgetVault.terminalTab = tab }
        return .result()
    }
}
