// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

// The seven pages of StandBy. Each fills the landscape screen, black with
// one quiet glow, in the Style Kit: Plus Jakarta Sans, mono for metadata,
// colour only for status. Night tints them all red from the outside.

/// One page by its name.
struct StandByPageView: View {
    let page: PocketStandByPage
    let now: Date

    var body: some View {
        switch page {
        case .clock: StandByClockPage(now: now)
        case .split: StandBySplitPage(now: now)
        case .music: StandByMusicPage(now: now)
        case .mac: StandByMacPage(now: now)
        case .focus: StandByFocusPage(now: now)
        case .prayer: StandByPrayerPage(now: now)
        case .batteries: StandByBatteriesPage(now: now)
        }
    }
}

// MARK: - 1 · Clock

/// The hour as large as it goes, and the Mac in one line of pills.
struct StandByClockPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                StandByEyebrow(text: StandByFormat.date(now))
                Text(StandByFormat.time(now))
                    .font(K.sans(min(geometry.size.height * 0.6, geometry.size.width / 3.05), bold: true))
                    .tracking(-8)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .padding(.leading, -4)
                pills.padding(.top, 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .standByPage()
        .background { StandByDots(center: UnitPoint(x: 0.72, y: 0.5)) }
    }

    @ViewBuilder
    private var pills: some View {
        let state = model.state
        HStack(spacing: 8) {
            if let battery = state?.battery {
                StandByPill(dot: K.color(PocketPresentation.batteryTone(percent: battery.percent, charging: battery.charging)),
                            text: "\(PocketPresentation.macNoun(state)) \(battery.percent)% · " + PocketPresentation.batteryNote(battery))
            }
            if state?.questions.isEmpty == false {
                StandByPill(symbol: "asterisk", tint: K.amber, text: "Claude needs you")
            }
            if let prayer = state?.nextPrayer {
                StandByPill(text: "\(prayer.name) \(StandByFormat.time(prayer.at))")
            }
        }
    }
}

// MARK: - 2 · Split

/// Two tiles side by side: the clock, and what plays (or the Mac).
struct StandBySplitPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 12) {
                clockTile(width: (geometry.size.width - 12) / 2)
                rightTile
            }
        }
        .padding(.vertical, 4)
        .standByPage(vertical: 14)
    }

    private func clockTile(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            StandByEyebrow(text: StandByFormat.date(now, short: true))
            Text(StandByFormat.time(now))
                .font(K.sans(width / 3.2, bold: true)).tracking(-5)
                .lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .padding(.top, 4)
            if let line = clockLine {
                Text(line).font(K.mono(12)).foregroundStyle(K.muted).lineLimit(1).padding(.top, 8)
            }
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            RadialGradient(colors: [K.blue.opacity(0.22), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
        }
        .standByTile()
    }

    /// Under the clock: the next prayer, else the Mac.
    private var clockLine: String? {
        let state = model.state
        if let prayer = state?.nextPrayer, prayer.at > now {
            return "\(prayer.name) \(StandByFormat.time(prayer.at)) · in " + PocketPresentation.duration(seconds: prayer.at.timeIntervalSince(now))
        }
        return state?.battery.map { "\(state?.macName ?? "Mac") · \($0.percent)%" }
    }

    @ViewBuilder
    private var rightTile: some View {
        if let song = model.state?.nowPlaying {
            StandBySongTile(song: song)
        } else {
            let sentence = PocketPresentation.homeSentence(model.state, freshness: model.freshness(now: now))
            VStack(alignment: .leading, spacing: 14) {
                StandByEyebrow(text: model.state?.macName ?? model.pairing?.macName ?? "Mac")
                Spacer(minLength: 0)
                StandBySentenceText(sentence: sentence, size: 26)
                if let battery = model.state?.battery {
                    StandByMeter(value: Double(battery.percent) / 100, tint: K.color(sentence.tone))
                }
            }
            .padding(26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .standByTile()
        }
    }
}

/// The song as a tile: its cover, its name, where it is.
private struct StandBySongTile: View {
    @Environment(PocketModel.self) private var model
    let song: PocketMacState.NowPlaying

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                StandByCover(image: model.mac.artwork, size: 104, radius: 18)
                Spacer()
                if let app = song.app, !app.isEmpty {
                    StandByPill(text: app + " · on Mac", size: 10.5)
                }
            }
            Spacer(minLength: 10)
            Text(song.title).font(K.sans(24, bold: true)).tracking(-0.5).lineLimit(1)
            Text(StandByFormat.artist(song)).font(K.sans(14)).foregroundStyle(K.muted).lineLimit(1).padding(.top, 2)
            StandBySongProgress(song: song).padding(.top, 14)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { StandBySongGlow(image: model.mac.artwork, strength: 0.55) }
        .standByTile()
    }
}

// MARK: - 3 · Now Playing

/// The song across the whole screen, in its own colours, with the controls.
struct StandByMusicPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        if let song = model.state?.nowPlaying {
            GeometryReader { geometry in
                HStack(spacing: 34) {
                    StandByCover(image: model.mac.artwork, size: min(geometry.size.height * 0.78, 250), radius: 24)
                        .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        StandByEyebrow(text: "Playing on " + (model.state?.macName ?? "your Mac"))
                        Text(song.title).font(K.sans(46, bold: true)).tracking(-1.6)
                            .lineLimit(2).minimumScaleFactor(0.6).padding(.top, 8)
                        Text(StandByFormat.artist(song)).font(K.sans(18)).foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1).padding(.top, 4)
                        StandBySongProgress(song: song, thick: true).padding(.top, 22)
                        controls(song).padding(.top, 14)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
            .standByPage()
            .background { StandBySongGlow(image: model.mac.artwork, strength: 1).ignoresSafeArea() }
        } else {
            StandByClockPage(now: now)
        }
    }

    private func controls(_ song: PocketMacState.NowPlaying) -> some View {
        HStack(spacing: 30) {
            button("backward.fill", label: "Previous", size: 24) { model.media(.previous) }
            Button {
                Haptics.press()
                model.media(.playPause)
            } label: {
                Image(systemName: song.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 58, height: 58).background(.white, in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .pressable()
            .accessibilityLabel(song.playing ? "Pause" : "Play")
            button("forward.fill", label: "Next", size: 24) { model.media(.next) }
            Spacer()
            Text(StandByFormat.time(now)).font(K.mono(12)).foregroundStyle(.white.opacity(0.6))
        }
        .disabled(!model.canControl())
    }

    private func button(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .pressable()
        .accessibilityLabel(label)
    }
}

// MARK: - 4 · Your Mac

/// Pocket's sentence about the Mac, its vitals, and the Mac itself.
struct StandByMacPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        let state = model.state
        let freshness = model.freshness(now: now)
        let sentence = PocketPresentation.homeSentence(state, freshness: freshness)
        HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    StandByEyebrow(text: state?.macName ?? model.pairing?.macName ?? "Mac")
                    Spacer()
                    Status(badge: PocketPresentation.homeBadge(freshness))
                }
                StandBySentenceText(sentence: sentence, size: 30).padding(.top, 14)
                if freshness.isReachable, let battery = state?.battery {
                    StandByMeter(value: Double(battery.percent) / 100, tint: K.color(sentence.tone)).padding(.top, 18)
                }
                vitals(state?.health).padding(.top, 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MacShowcase(state: state, wallpaper: model.wallpaper, now: now)
                .frame(width: 344)
                .opacity(freshness.isReachable ? 1 : 0.6)
        }
        .frame(maxHeight: .infinity)
        .standByPage()
        .background {
            RadialGradient(colors: [K.amber.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 380)
                .ignoresSafeArea()
        }
    }

    private func vitals(_ health: PocketHealth?) -> some View {
        HStack(alignment: .bottom, spacing: 20) {
            if let health {
                vital("CPU", "\(health.cpuPercent)%")
                if let temperature = health.temperature { vital("Temp", "\(Int(temperature.rounded()))°") }
                if let free = health.diskFree {
                    vital("Disk free", ByteCountFormatter.string(fromByteCount: free, countStyle: .file))
                }
            }
            Spacer()
            vital("Now", StandByFormat.time(now), trailing: true)
        }
    }

    private func vital(_ label: String, _ value: String, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 4) {
            StandByEyebrow(text: label, size: 9.5)
            Text(value).font(K.mono(19)).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 5 · Focus

/// Today's coding as a ring, and Claude Code beside it.
struct StandByFocusPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        let state = model.state
        GeometryReader { geometry in
            HStack(spacing: 34) {
                ring(state?.coding, size: min(geometry.size.height * 0.9, 290))
                claude(state).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
        }
        .standByPage()
        .background { StandByDots(center: UnitPoint(x: 0.25, y: 0.5)) }
    }

    private func ring(_ coding: PocketMacState.Coding?, size: CGFloat) -> some View {
        let progress = coding.flatMap(PocketPresentation.codingProgress)
        return ZStack {
            Circle().stroke(K.track, lineWidth: 18)
            Circle().trim(from: 0, to: progress ?? (coding.map { $0.seconds > 0 ? 1 : 0 } ?? 0))
                .stroke(progress == nil ? K.muted : K.emerald, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.fill, value: progress)
            VStack(spacing: 4) {
                StandByEyebrow(text: "Coding today")
                Text(PocketPresentation.duration(seconds: TimeInterval(coding?.seconds ?? 0)))
                    .font(K.mono(44, .semibold)).tracking(-1.5).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                if let coding {
                    Text(PocketPresentation.codingNote(coding)).font(K.sans(12.5)).foregroundStyle(K.muted).lineLimit(1)
                }
            }
            .padding(.horizontal, 30)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }

    /// Kickoff in a line: what it got through since last night, then what's left.
    private func kickoffLine(_ claude: PocketClaude?) -> String? {
        let open = (claude?.kickoffs ?? []).filter(\.isOpen).count
        let summary = PocketPresentation.kickoffSummary(claude, since: now.addingTimeInterval(-12 * 3600))
        let left = open == 0 ? nil : open == 1 ? "1 to go" : "\(open) to go"
        let parts = [summary, left].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func claude(_ state: PocketMacState?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StandByEyebrow(text: "Claude Code")
            if let line = kickoffLine(state?.claude) {
                HStack(spacing: 8) {
                    Image(systemName: state?.claude?.overnight == true ? "moon.stars.fill" : "sparkles")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(K.purple)
                    Text(line).font(K.mono(12)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            if let question = state?.questions.first {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "asterisk").font(.system(size: 13, weight: .heavy))
                        Text(PocketPresentation.questionTitle(question)).font(K.sans(15, bold: true)).lineLimit(1)
                        Spacer()
                        Text(PocketPresentation.ago(question.askedAt, now: now)).font(K.mono(10)).foregroundStyle(K.faint)
                    }
                    .foregroundStyle(K.amber)
                    Text(([question.project] + [PocketPresentation.questionDetail(question)].compactMap { $0 }).joined(separator: " · "))
                        .font(K.mono(12)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                    AnswerButtons(question: question, compact: true, now: now)
                }
                .padding(14)
                .background(K.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(K.amber.opacity(0.25), lineWidth: 1))
            }
            let sessions = Array((state?.sessions ?? []).prefix(state?.questions.isEmpty == false ? 2 : 4))
            if sessions.isEmpty && state?.questions.isEmpty != false {
                Text("No sessions right now.").font(K.sans(15)).foregroundStyle(K.muted)
            }
            ForEach(sessions) { session in
                let badge = PocketPresentation.sessionBadge(session)
                HStack(spacing: 10) {
                    Circle().fill(K.color(badge.tone)).frame(width: 8, height: 8)
                    Text(session.project).font(K.sans(14, bold: true)).lineLimit(1)
                    Spacer()
                    Text(PocketPresentation.sessionLine(session, now: now)).font(K.mono(11)).foregroundStyle(K.muted)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - 6 · Prayer

/// The next prayer large, and the day's five on a line with now on it.
struct StandByPrayerPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        let state = model.state
        VStack(alignment: .leading, spacing: 0) {
            if let next = state?.nextPrayer {
                HStack(spacing: 8) {
                    Image(systemName: "moon.stars").font(.system(size: 13, weight: .semibold)).foregroundStyle(K.faint)
                    StandByEyebrow(text: "Next prayer")
                }
                Text("\(Text(next.name)) \(Text(StandByFormat.time(next.at)).foregroundStyle(K.amber))")
                    .font(K.sans(64, bold: true)).tracking(-2.5).lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .padding(.top, 10)
                Text("in " + PocketStandBy.spelled(seconds: next.at.timeIntervalSince(now)) + ".")
                    .font(K.sans(26)).tracking(-0.6).foregroundStyle(K.muted)
                    .padding(.top, 2)
                StandByPrayerLine(prayers: state?.prayers ?? [next], next: next, now: now)
                    .padding(.top, 34)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .standByPage()
        .background {
            ZStack {
                RadialGradient(colors: [K.amber.opacity(0.28), .clear], center: UnitPoint(x: 0.5, y: 1.25), startRadius: 0, endRadius: 420)
                RadialGradient(colors: [K.blue.opacity(0.18), .clear], center: UnitPoint(x: 0.85, y: -0.1), startRadius: 0, endRadius: 320)
            }
            .ignoresSafeArea()
        }
    }
}

/// The day's prayers spaced evenly, the passed part filled, now a white dot.
private struct StandByPrayerLine: View {
    let prayers: [PocketMacState.Prayer]
    let next: PocketMacState.Prayer
    let now: Date

    var body: some View {
        let position = PocketStandBy.timeline(now, times: prayers.map(\.at))
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                Capsule().fill(K.track).frame(height: 2).offset(y: 9)
                Capsule().fill(LinearGradient(colors: [K.amber.opacity(0.2), K.amber], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width * position, height: 2).offset(y: 9)
                ForEach(Array(prayers.enumerated()), id: \.offset) { index, prayer in
                    let x = width * (Double(index) + 0.5) / Double(prayers.count)
                    let isNext = prayer.name == next.name && abs(prayer.at.timeIntervalSince(next.at)) < 60
                    let passed = prayer.at <= now
                    Circle().fill(isNext ? K.amber : passed ? K.amber.opacity(0.6) : Color.white.opacity(0.35))
                        .frame(width: 8, height: 8)
                        .position(x: x, y: 10)
                    VStack(spacing: 2) {
                        Text(prayer.name).font(K.sans(13, bold: true)).foregroundStyle(isNext ? K.amber : .white)
                        Text(StandByFormat.time(prayer.at)).font(K.mono(10.5)).foregroundStyle(K.muted)
                    }
                    .fixedSize()
                    .position(x: x, y: 42)
                }
                Circle().fill(.white).frame(width: 12, height: 12)
                    .background(Circle().fill(.white.opacity(0.15)).frame(width: 22, height: 22))
                    .position(x: width * position, y: 10)
            }
        }
        .frame(height: 64)
        .accessibilityHidden(true)
    }
}

// MARK: - 7 · Batteries

/// Every battery Pocket knows of, in rings.
struct StandByBatteriesPage: View {
    @Environment(PocketModel.self) private var model
    let now: Date

    var body: some View {
        let items = Array(model.batteryItems.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                StandByEyebrow(text: "Batteries")
                Spacer()
                Text(StandByFormat.time(now)).font(K.mono(11)).foregroundStyle(K.faint)
            }
            StandBySentenceText(sentence: PocketPresentation.devicesSentence(items), size: 28, oneLine: true)
                .padding(.top, 10)
            Spacer(minLength: 16)
            HStack(alignment: .top, spacing: 0) {
                ForEach(items) { item in
                    ring(item).frame(maxWidth: .infinity)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .standByPage()
        .background { StandByDots(center: UnitPoint(x: 0.5, y: 0.7)) }
    }

    private func ring(_ item: PocketBatteryItem) -> some View {
        let tone = PocketPresentation.itemTone(item)
        let tint = tone == .plain ? K.emerald : K.color(tone)
        return VStack(spacing: 0) {
            ZStack {
                Circle().stroke(K.track, lineWidth: 10)
                Circle().trim(from: 0, to: Double(item.percent ?? 0) / 100)
                    .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: PocketPresentation.symbolName(item))
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(tone == .quiet ? K.muted : .white)
                if item.charging {
                    Image(systemName: "bolt.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.yellow)
                        .padding(3).background(.black, in: Circle())
                        .offset(y: -50)
                }
            }
            .frame(width: 100, height: 100)
            Text(item.percent.map { "\($0)%" } ?? "—").font(K.mono(17)).foregroundStyle(tint).padding(.top, 12)
            Text(item.role == .thisPhone ? "This iPhone" : item.name).font(K.sans(13, bold: true)).lineLimit(1).padding(.top, 2)
            Text(PocketPresentation.itemMeta(item, now: now)).font(K.mono(10)).foregroundStyle(K.muted).lineLimit(1).padding(.top, 2)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared parts

enum StandByFormat {
    static func time(_ date: Date) -> String { PocketDemo.shown(date).formatted(date: .omitted, time: .shortened) }

    static func date(_ date: Date, short: Bool = false) -> String {
        let date = PocketDemo.shown(date)
        return short ? date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
            : date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func artist(_ song: PocketMacState.NowPlaying) -> String {
        [song.artist, song.album ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The small spaced capitals over a page.
struct StandByEyebrow: View {
    let text: String
    var size: CGFloat = 10.5

    var body: some View {
        Text(text.uppercased()).font(K.sans(size, bold: true)).tracking(size * 0.16).foregroundStyle(K.faint).lineLimit(1)
    }
}

/// Pocket's hero sentence, sized for the side of a page.
struct StandBySentenceText: View {
    let sentence: PocketSentence
    let size: CGFloat
    var oneLine = false

    var body: some View {
        let tint = K.color(sentence.tone)
        let first = Text("\(Text(sentence.lead))\(Text(sentence.value).foregroundStyle(tint))\(Text(sentence.after))")
            .font(K.sans(size, bold: true))
        let rest = Text(sentence.rest).font(K.sans(size)).foregroundStyle(K.muted)
        Group {
            if oneLine {
                Text("\(first) \(rest)").lineLimit(1).minimumScaleFactor(0.6)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    first
                    if !sentence.rest.isEmpty { rest }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tracking(-size * 0.035)
        .contentTransition(.numericText())
        .animation(Motion.spring, value: sentence)
        .accessibilityElement(children: .combine)
    }
}

struct StandByPill: View {
    var dot: Color?
    var symbol: String?
    var tint: Color = .white
    let text: String
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
            if let symbol { Image(systemName: symbol).font(.system(size: size - 1, weight: .heavy)).foregroundStyle(tint) }
            Text(text).font(K.sans(size, bold: true)).lineLimit(1)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(.white.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 1))
    }
}

struct StandByMeter: View {
    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(K.track)
                Capsule().fill(tint).frame(width: geometry.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .animation(Motion.fill, value: value)
        .accessibilityHidden(true)
    }
}

/// The cover, or a quiet stand-in while it loads or when there is none.
struct StandByCover: View {
    let image: UIImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [K.purple.opacity(0.7), K.blue.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.28, weight: .semibold)).foregroundStyle(.white.opacity(0.8)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The song's colours behind it: the cover blown up and blurred.
struct StandBySongGlow: View {
    let image: UIImage?
    let strength: Double

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .blur(radius: 70).saturation(1.4)
                    .opacity(0.75 * strength)
            } else {
                RadialGradient(colors: [K.purple.opacity(0.45 * strength), .clear], center: .topLeading, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [K.blue.opacity(0.4 * strength), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 420)
            }
            Color.black.opacity(0.35)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Where the song is, counted on each second while it plays.
struct StandBySongProgress: View {
    @Environment(PocketModel.self) private var model
    let song: PocketMacState.NowPlaying
    var thick = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = PocketPresentation.elapsed(song, sentAt: model.stateSentAt ?? context.date, now: context.date)
            if let elapsed, let duration = song.duration, duration > 0 {
                VStack(spacing: 6) {
                    StandByMeter(value: elapsed / duration, tint: .white).frame(height: thick ? 5 : 4)
                    HStack {
                        Text(PocketPresentation.clock(elapsed))
                        Spacer()
                        Text("−" + PocketPresentation.clock(max(0, duration - elapsed)))
                    }
                    .font(K.mono(10.5)).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
    }
}

/// The ambient dot grid, faded out from one spot.
struct StandByDots: View {
    var center: UnitPoint

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 14
            var y: CGFloat = 1
            while y < size.height {
                var x: CGFloat = 1
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.white.opacity(0.10)))
                    x += step
                }
                y += step
            }
        }
        .mask(RadialGradient(colors: [.white, .clear], center: center, startRadius: 0, endRadius: 380))
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// A page's margins: clear of the island and the page dots.
    func standByPage(vertical: CGFloat = 22) -> some View {
        padding(.leading, 30).padding(.trailing, 44).padding(.vertical, vertical)
    }

    /// A rounded tile on the split page.
    func standByTile() -> some View {
        background(Color(white: 0.07))
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 1))
    }
}
