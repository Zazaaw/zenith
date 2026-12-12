// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import EventKit
import SwiftUI

// Zenith fork: the widgets themselves. White type with a soft shadow straight
// on the wallpaper, as on the site's render: no card, no material, nothing
// that redraws unless what it shows changed.

/// What one widget window shows, changed by DesktopWidgetsService.
final class DesktopWidgetHost: ObservableObject {
    let kind: DesktopWidgetKind
    @Published var scale: CGFloat
    @Published var trailing: Bool
    @Published var arranging = false
    /// Drawn small on the Settings stage: never hidden, with a sample lyric.
    let preview: Bool

    init(kind: DesktopWidgetKind, scale: CGFloat, trailing: Bool, preview: Bool = false) {
        self.kind = kind
        self.scale = scale
        self.trailing = trailing
        self.preview = preview
    }
}

struct DesktopWidgetView: View {
    @ObservedObject var host: DesktopWidgetHost
    @ObservedObject private var music = NotchMusicService.shared

    private var text: ZenithDesktopWidgetsStrings { ZenithStrings.desktopWidgets(L10n.shared.language) }
    private var corner: Alignment { host.trailing ? .bottomTrailing : .bottomLeading }

    /// Music widgets step aside while nothing plays, unless being arranged.
    private var idle: Bool {
        !host.preview && host.kind.followsMusic && DesktopWidgetsSettings.hidesIdle() && music.playback?.isPlaying != true
    }

    var body: some View {
        let style = DesktopWidgetStyle(scale: host.scale, trailing: host.trailing)
        ZStack(alignment: corner) {
            if host.arranging {
                RoundedRectangle(cornerRadius: 18 * host.scale, style: .continuous)
                    .fill(Color.black.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18 * host.scale, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    )
                    .overlay(alignment: host.trailing ? .topTrailing : .topLeading) {
                        Text(text.name(host.kind))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor))
                            .padding(10)
                    }
            }
            content(style)
                .padding(DesktopWidgetStyle.margin * host.scale)
                .opacity(idle && !host.arranging ? 0 : 1)
                .animation(.easeInOut(duration: 0.45), value: idle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func content(_ style: DesktopWidgetStyle) -> some View {
        switch host.kind {
        case .lyrics: DesktopLyricsWidget(style: style, text: text, preview: host.preview)
        case .clock: DesktopClockWidget(style: style)
        case .nowPlaying: DesktopNowPlayingWidget(style: style, text: text)
        case .batteries: DesktopBatteriesWidget(style: style, text: text)
        case .upNext: DesktopUpNextWidget(style: style, text: text)
        case .wakaTime: DesktopWakaTimeWidget(style: style, text: text)
        case .weather: DesktopWeatherWidget(style: style, text: text)
        case .prayer: DesktopPrayerWidget(style: style, text: text)
        case .system: DesktopSystemWidget(style: style, text: text)
        }
    }
}

// MARK: - Type

/// The site's type: a small mono label over big bold white text.
struct DesktopWidgetStyle {
    /// Room around the text for its shadow.
    static let margin: CGFloat = 26

    let scale: CGFloat
    let trailing: Bool

    var alignment: HorizontalAlignment { trailing ? .trailing : .leading }
    var textAlignment: TextAlignment { trailing ? .trailing : .leading }
    var frameAlignment: Alignment { trailing ? .trailing : .leading }

    func size(_ points: CGFloat) -> CGFloat { (points * scale).rounded() }

    func label(_ string: String) -> some View {
        Text(string.uppercased())
            .font(.system(size: size(13), weight: .medium, design: .monospaced))
            .tracking(size(13) * 0.08)
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
    }

    /// A bold value with tracking tightened as it grows, as the site sets it.
    func display(_ points: CGFloat) -> Font { .system(size: size(points), weight: .bold) }
    func tracking(_ points: CGFloat, _ fraction: CGFloat) -> CGFloat { size(points) * fraction }

    func caption(_ string: String) -> some View {
        Text(string)
            .font(.system(size: size(16), weight: .medium))
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
    }
}

private extension View {
    /// The soft shadow that keeps white type readable on any wallpaper.
    func desktopShadow(_ style: DesktopWidgetStyle) -> some View {
        shadow(color: .black.opacity(0.5), radius: 14 * style.scale, x: 0, y: 2 * style.scale)
    }
}

/// A label, a big value and a line under it: most of the small widgets.
private struct DesktopStatWidget: View {
    let style: DesktopWidgetStyle
    let label: String
    let value: String
    var symbol: String?
    var caption: String?

    var body: some View {
        VStack(alignment: style.alignment, spacing: style.size(8)) {
            style.label(label)
            HStack(spacing: style.size(10)) {
                if let symbol {
                    Image(systemName: symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: style.size(34), weight: .semibold))
                }
                Text(value)
                    .font(style.display(48))
                    .tracking(style.tracking(48, -0.04))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(.white)
            if let caption { style.caption(caption) }
        }
        .desktopShadow(style)
    }
}

// MARK: - Lyrics

private struct DesktopLyricsWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    let preview: Bool
    @ObservedObject private var music = NotchMusicService.shared
    @ObservedObject private var lyrics = NotchLyricsService.shared

    var body: some View {
        VStack(alignment: style.alignment, spacing: style.size(12)) {
            style.label(text.labelLyrics)
            if let playback = music.playback, let set = lyrics.lyrics, !set.lines.isEmpty {
                TimelineView(.explicit(set.changeDates(for: playback, offset: lyrics.offset, from: Date()))) { context in
                    let index = set.activeIndex(at: playback.position(at: context.date), offset: lyrics.offset)
                    verse(set, index: index)
                }
            } else if preview, music.playback == nil {
                Text("\(Text(text.previewLyric).foregroundStyle(.white))\(Text(" " + text.previewNext).foregroundStyle(.white.opacity(0.6)))")
                    .font(style.display(44))
                    .tracking(style.tracking(44, -0.03))
                    .lineLimit(3)
                    .multilineTextAlignment(style.textAlignment)
            } else {
                Text(music.playback?.track.title ?? "")
                    .font(style.display(44))
                    .tracking(style.tracking(44, -0.03))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(style.textAlignment)
            }
        }
        .frame(maxWidth: style.size(680), alignment: style.frameAlignment)
        .desktopShadow(style)
    }

    /// The line being sung, with the next one running on behind it at 60%.
    private func verse(_ set: NotchLyrics, index: Int?) -> some View {
        let current = index.map { set.lines[$0].text.trimmingCharacters(in: .whitespaces) } ?? ""
        let nextIndex = (index ?? -1) + 1
        let next = nextIndex < set.lines.count ? set.lines[nextIndex].text.trimmingCharacters(in: .whitespaces) : ""
        let sung = current.isEmpty ? "♪" : current
        return Text("\(Text(sung).foregroundStyle(.white))\(Text(next.isEmpty ? "" : " " + next).foregroundStyle(.white.opacity(0.6)))")
            .font(style.display(44))
            .tracking(style.tracking(44, -0.03))
            .lineLimit(3)
            .multilineTextAlignment(style.textAlignment)
            .id(index ?? -1)
            .transition(.opacity.combined(with: .offset(y: style.size(10))))
            .animation(.easeOut(duration: 0.35), value: index)
    }
}

// MARK: - Clock

private struct DesktopClockWidget: View {
    let style: DesktopWidgetStyle

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: style.alignment, spacing: style.size(2)) {
                Text(context.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                    .font(style.display(120))
                    .tracking(style.tracking(120, -0.05))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: style.size(18), weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .lineLimit(1)
            .desktopShadow(style)
        }
    }
}

// MARK: - Now Playing

private struct DesktopNowPlayingWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    @ObservedObject private var music = NotchMusicService.shared

    var body: some View {
        let playback = music.playback
        HStack(spacing: style.size(16)) {
            if !style.trailing { artwork }
            VStack(alignment: style.alignment, spacing: style.size(6)) {
                style.label(text.labelNowPlaying)
                Text(playback?.track.title ?? "")
                    .font(style.display(24))
                    .tracking(style.tracking(24, -0.02))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                style.caption(playback?.track.artist ?? "")
                if let playback, playback.hasPosition, playback.duration > 0 {
                    progress(playback)
                }
            }
            .frame(maxWidth: style.size(260), alignment: style.frameAlignment)
            if style.trailing { artwork }
        }
        .desktopShadow(style)
    }

    private var artwork: some View {
        let side = style.size(88)
        return Group {
            if let image = music.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.4, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: side, height: side)
                    .background(Color.white.opacity(0.14))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: style.size(14), style: .continuous))
    }

    /// Ticks once a second while playing; still while paused.
    private func progress(_ playback: NotchPlayback) -> some View {
        TimelineView(.periodic(from: .now, by: playback.isPlaying ? 1 : 3600)) { context in
            let fraction = min(max(playback.position(at: context.date) / playback.duration, 0), 1)
            Capsule().fill(Color.white.opacity(0.25))
                .frame(width: style.size(200), height: style.size(4))
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.white).frame(width: style.size(200) * fraction)
                }
        }
        .frame(height: style.size(4))
        .padding(.top, style.size(4))
    }
}

// MARK: - Batteries

private struct DesktopBatteriesWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    @ObservedObject private var store = BatteriesStore.shared

    private struct Row: Identifiable {
        let id: String
        let symbol: String
        let name: String
        let percent: Int?
        let charging: Bool
    }

    var body: some View {
        // The island's Batteries fills the store; without it, this Mac alone.
        TimelineView(.periodic(from: .now, by: store.devices.isEmpty ? 120 : 3600)) { _ in
            VStack(alignment: style.alignment, spacing: style.size(10)) {
                style.label(text.labelBatteries)
                ForEach(rows()) { row in
                    HStack(spacing: style.size(10)) {
                        if !style.trailing { icon(row) }
                        Text(row.name)
                            .font(.system(size: style.size(17), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                        Text(row.percent.map { "\($0)%" } ?? "—")
                            .font(.system(size: style.size(17), weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        if style.trailing { icon(row) }
                    }
                }
            }
            .desktopShadow(style)
        }
    }

    private func icon(_ row: Row) -> some View {
        Image(systemName: row.charging ? "bolt.fill" : row.symbol)
            .font(.system(size: style.size(16), weight: .semibold))
            .foregroundStyle(row.charging ? Color.green : Color.white)
            .frame(width: style.size(22))
    }

    private func rows() -> [Row] {
        if !store.devices.isEmpty {
            return store.devices.prefix(4).map {
                Row(id: $0.id, symbol: $0.symbolName, name: $0.name, percent: $0.percent, charging: $0.isCharging)
            }
        }
        guard let mac = SystemInfo.batterySnapshot() else { return [] }
        return [Row(id: "mac", symbol: "laptopcomputer", name: text.thisMac,
                    percent: mac.percent, charging: mac.isCharging)]
    }
}

// MARK: - Up Next

/// Today's remaining events, read again when Calendar changes or the day turns.
final class DesktopCalendarModel: ObservableObject {
    static let shared = DesktopCalendarModel()

    struct Event: Equatable {
        let title: String
        let start: Date
        let end: Date
    }

    @Published private(set) var events: [Event] = []
    @Published private(set) var allowed = false
    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var day: Date?
    private var viewers = 0

    func viewAppeared() {
        viewers += 1
        guard viewers == 1 else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                          queue: .main) { [weak self] _ in
            self?.reload()
        }
        reload()
    }

    /// Calendar access was just granted or taken away.
    func refresh() {
        guard viewers > 0 else { return }
        reload()
    }

    func viewDisappeared() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        day = nil
        events = []
    }

    /// The next event not yet over at `now`; reloads when the day turned.
    func next(at now: Date) -> Event? {
        if let day, !Calendar.current.isDate(now, inSameDayAs: day) {
            DispatchQueue.main.async { [weak self] in self?.reload() }
        }
        return events.first { $0.end > now }
    }

    private func reload() {
        let now = Date()
        day = now
        allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard allowed else { events = []; return }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(8)
            .map { Event(title: $0.title ?? "", start: $0.startDate, end: $0.endDate) }
    }
}

private struct DesktopUpNextWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    @ObservedObject private var calendar = DesktopCalendarModel.shared

    var body: some View {
        TimelineView(.everyMinute) { context in
            let event = calendar.next(at: context.date)
            VStack(alignment: style.alignment, spacing: style.size(8)) {
                style.label(event.map { $0.start <= context.date ? text.labelNow : text.labelUpNext } ?? text.labelUpNext)
                Text(event?.title ?? text.nothingNext)
                    .font(style.display(30))
                    .tracking(style.tracking(30, -0.02))
                    .foregroundStyle(.white.opacity(event == nil ? 0.75 : 1))
                    .lineLimit(2)
                    .multilineTextAlignment(style.textAlignment)
                if let event { style.caption(caption(event, now: context.date)) }
            }
            .frame(maxWidth: style.size(380), alignment: style.frameAlignment)
            .desktopShadow(style)
        }
        .onAppear { calendar.viewAppeared() }
        .onDisappear { calendar.viewDisappeared() }
    }

    private func caption(_ event: DesktopCalendarModel.Event, now: Date) -> String {
        let span = "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
        if event.start <= now { return "\(span) · \(text.until(event.end.formatted(date: .omitted, time: .shortened)))" }
        return "\(span) · \(text.inTime(DesktopWidgetFormat.countdown(to: event.start, from: now)))"
    }
}

// MARK: - WakaTime

private struct DesktopWakaTimeWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    @ObservedObject private var waka = WakaTimeService.shared

    var body: some View {
        let today = waka.today
        let locale = Locale(identifier: L10n.shared.language.rawValue)
        DesktopStatWidget(style: style, label: text.labelWakaTime,
                          value: WakaTimeSupport.duration(today?.totalSeconds ?? 0, locale: locale),
                          caption: today?.projects.first?.name)
    }
}

// MARK: - Weather

private struct DesktopWeatherWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    @ObservedObject private var weather = WeatherService.shared

    var body: some View {
        let unit = TemperatureUnit(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.temperatureUnit) ?? "") ?? .celsius
        if let snapshot = weather.snapshot {
            DesktopStatWidget(style: style, label: text.labelWeather,
                              value: WeatherSupport.degrees(snapshot.temperature, unit: unit),
                              symbol: WeatherSupport.symbol(code: snapshot.code, isDay: snapshot.isDay),
                              caption: range(snapshot, unit: unit))
        } else {
            DesktopStatWidget(style: style, label: text.labelWeather, value: "—")
        }
    }

    private func range(_ snapshot: WeatherSupport.Snapshot, unit: TemperatureUnit) -> String? {
        guard let high = snapshot.high, let low = snapshot.low else { return nil }
        return "\(text.high) \(WeatherSupport.degrees(high, unit: unit))   \(text.low) \(WeatherSupport.degrees(low, unit: unit))"
    }
}

// MARK: - Prayer Times

private struct DesktopPrayerWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings

    var body: some View {
        TimelineView(.everyMinute) { context in
            let sky = SkyService.shared
            if let day = sky.currentDay(now: context.date),
               let next = PrayerTimesSupport.next(after: context.date, in: day.moments) {
                DesktopStatWidget(style: style, label: text.labelPrayer,
                                  value: sky.name(next.prayer, language: L10n.shared.language),
                                  caption: "\(next.time.formatted(date: .omitted, time: .shortened)) · "
                                      + text.inTime(DesktopWidgetFormat.countdown(to: next.time, from: context.date)))
            } else {
                DesktopStatWidget(style: style, label: text.labelPrayer, value: "—")
            }
        }
    }
}

// MARK: - System

private struct DesktopSystemWidget: View {
    let style: DesktopWidgetStyle
    let text: ZenithDesktopWidgetsStrings
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        let snapshot = monitor.snapshot
        let memory: Double? = {
            guard let used = snapshot.memoryUsed, let total = snapshot.memoryTotal, total > 0 else { return nil }
            return Double(used) / Double(total)
        }()
        VStack(alignment: style.alignment, spacing: style.size(12)) {
            style.label(text.labelSystem)
            meter(text.cpu, snapshot.cpuUsage)
            meter(text.memory, memory)
        }
        .desktopShadow(style)
    }

    private func meter(_ name: String, _ fraction: Double?) -> some View {
        let value = min(max(fraction ?? 0, 0), 1)
        return VStack(alignment: style.alignment, spacing: style.size(5)) {
            HStack(spacing: style.size(8)) {
                Text(name)
                    .font(.system(size: style.size(15), weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .font(.system(size: style.size(15), weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            Capsule().fill(Color.white.opacity(0.25))
                .frame(width: style.size(220), height: style.size(5))
                .overlay(alignment: style.trailing ? .trailing : .leading) {
                    Capsule().fill(Color.white).frame(width: style.size(220) * value)
                }
                .animation(.easeOut(duration: 0.6), value: value)
        }
    }
}
