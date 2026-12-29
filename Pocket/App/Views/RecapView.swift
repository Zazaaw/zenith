// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UIKit

/// A page of its own over the tabs: what a notification opens, or a press on
/// Home's day.
enum PocketPage: String, Identifiable {
    case today, week, prayers, sites, safety
    var id: String { rawValue }
}

/// The day and the week in numbers.
struct RecapSheet: View {
    @Environment(PocketModel.self) private var model
    @State var week: Bool
    @Namespace private var pill

    var body: some View {
        let now = PocketDemo.shown(Date())
        let state = model.state
        let shown = PocketRecapPresentation.week(state?.recap, now: now)
        MacSheetFrame(eyebrow: "Recap", sentence: week ? RecapWords.week(shown) : RecapWords.today(state, now: now)) {
            segments
            if week { weekPage(shown) } else { todayPage(state, now: now) }
        }
        .presentationDetents([.large])
        .animation(Motion.spring, value: week)
    }

    private var segments: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { isWeek in
                let on = week == isWeek
                Button {
                    Haptics.select()
                    withAnimation(Motion.spring) { week = isWeek }
                } label: {
                    Text(isWeek ? "This week" : "Today").font(K.sans(14, bold: true))
                        .foregroundStyle(on ? K.inverse : K.muted)
                        .frame(maxWidth: .infinity).frame(height: 38)
                        .background { if on { Capsule().fill(K.fg).matchedGeometryEffect(id: "recap", in: pill) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .surface(radius: 23)
    }

    // MARK: Today

    @ViewBuilder
    private func todayPage(_ state: PocketMacState?, now: Date) -> some View {
        let day = PocketRecapPresentation.today(state, now: now)
        if let day, day.seconds >= 60 {
            RecapRing(seconds: day.seconds, goal: state?.recap?.goalSeconds ?? state?.coding?.goalSeconds, coding: state?.coding)
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .surface(radius: 18)
        }
        if let projects = state?.recap?.projects, !projects.isEmpty, let tasks = day?.tasks, tasks > 0 {
            SectionLabel(text: "Claude finished", trailing: tasks == 1 ? "1 task" : "\(tasks) tasks").padding(.top, 8)
            Rows {
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    Row(symbol: "sparkle", title: project.name, meta: RecapWords.files(project), divider: index < projects.count - 1) { EmptyView() }
                }
            }
        }
        let waiting = (state?.safety?.repos ?? []).filter { $0.unpushed > 0 }
        if !waiting.isEmpty {
            SectionLabel(text: "Still on this Mac").padding(.top, 8)
            Rows {
                ForEach(Array(waiting.enumerated()), id: \.offset) { index, repo in
                    Row(symbol: "arrow.triangle.branch", title: repo.name,
                        meta: repo.unpushed == 1 ? "1 commit to push" : "\(repo.unpushed) commits to push",
                        divider: index < waiting.count - 1) { EmptyView() }
                }
            }
        }
        if let heard = model.heardAt {
            note("Counted until \(PocketWidgetPresentation.clock(PocketDemo.shown(heard))), when your Mac was last heard.")
        }
    }

    // MARK: The week

    @ViewBuilder
    private func weekPage(_ week: PocketWeek?) -> some View {
        if let week {
            let goal = model.state?.recap?.goalSeconds
            VStack(alignment: .leading, spacing: 12) {
                RecapBars(week: week, goal: goal)
                if let goal { note("The dashed line is your \(PocketRecapPresentation.hours(goal)) goal.") }
            }
            .padding(18).surface(radius: 18)
            SectionLabel(text: week.isLast ? "Last week" : "This week").padding(.top, 8)
            Rows {
                if let longest = week.longest {
                    Row(symbol: "clock", title: "\(PocketRecapPresentation.weekday(longest.date)), \(PocketRecapPresentation.hours(longest.seconds))",
                        meta: "your longest day", divider: week.language != nil || week.tasks != nil) { EmptyView() }
                }
                if let language = week.language {
                    Row(symbol: "chevron.left.forwardslash.chevron.right", title: "\(language.name), \(language.percent)%",
                        meta: "your main language", divider: week.tasks != nil) { EmptyView() }
                }
                if let tasks = week.tasks {
                    Row(symbol: "sparkle", title: tasks == 1 ? "1 task" : "\(tasks) tasks", meta: "finished by Claude", divider: false) { EmptyView() }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(K.sans(13)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }
}

enum RecapWords {
    static func today(_ state: PocketMacState?, now: Date) -> PocketSentence {
        guard let state else { return PocketSentence(lead: "", value: "Waiting", after: " for your Mac.", rest: "", tone: .quiet) }
        guard let day = PocketRecapPresentation.today(state, now: now), day.seconds >= 60 else {
            return PocketSentence(lead: "", value: "No coding", after: " counted today.",
                                  rest: state.recap == nil ? "Your Mac sends it once Zenith is up to date." : "", tone: .quiet)
        }
        let goal = PocketRecapPresentation.goalLine(day.seconds, goal: state.recap?.goalSeconds)
        return PocketSentence(lead: "You coded ", value: whole(day.seconds), after: goal == nil ? " today." : " today,",
                              rest: goal ?? "", tone: .good)
    }

    static func week(_ week: PocketWeek?) -> PocketSentence {
        guard let week else { return PocketSentence(lead: "", value: "Nothing", after: " to count yet.", rest: "", tone: .quiet) }
        let when = week.isLast ? "last week" : "this week"
        return PocketSentence(lead: "You coded ", value: whole(week.seconds), after: week.longest == nil ? " \(when)." : " \(when),",
                              rest: week.longest.map { PocketRecapPresentation.weekday($0.date) + " was the longest." } ?? "", tone: .good)
    }

    /// "5h 12m" on one line, however large.
    private static func whole(_ seconds: Int) -> String {
        PocketRecapPresentation.hours(seconds).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    static func files(_ project: PocketRecap.Project) -> String {
        let files = project.files == 0 ? "no files changed" : project.files == 1 ? "1 file changed" : "\(project.files) files changed"
        return project.tasks > 1 ? "\(project.tasks) tasks, \(files)" : files
    }
}

// MARK: - The pictures

/// Today's coding against the goal.
struct RecapRing: View {
    let seconds: Int
    let goal: Int?
    let coding: PocketMacState.Coding?
    @State private var shown = 0.0
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var part: Double { goal.map { $0 > 0 ? min(1, Double(seconds) / Double($0)) : 1 } ?? 1 }

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(K.track, lineWidth: 11)
                Circle().trim(from: 0, to: still ? part : shown)
                    .stroke(K.emerald, style: StrokeStyle(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .padding(5.5).frame(width: 92, height: 92).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(PocketRecapPresentation.hours(seconds)).font(K.sans(25, bold: true)).tracking(-0.8)
                if let goal { Text("of your \(PocketRecapPresentation.hours(goal)) goal").font(K.sans(13.5)).foregroundStyle(K.muted) }
                if let language = coding?.topLanguage, let percent = coding?.topLanguagePercent {
                    Text("mostly \(language), \(percent)%").font(K.sans(13.5)).foregroundStyle(K.muted)
                }
            }
        }
        .foregroundStyle(K.fg)
        .onAppear {
            withAnimation(reduceMotion ? nil : Motion.fill.delay(0.15)) { shown = part }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Monday to Sunday, the longest day lit, the goal as a dashed line.
struct RecapBars: View {
    let week: PocketWeek
    let goal: Int?
    var still = false
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let height: CGFloat = 112

    var body: some View {
        let most = Double(max(week.bars.map(\.seconds).max() ?? 1, goal ?? 0, 1)) * 1.08
        HStack(alignment: .bottom, spacing: 9) {
            ForEach(Array(week.bars.enumerated()), id: \.offset) { index, bar in
                VStack(spacing: 7) {
                    UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5, style: .continuous)
                        .fill(bar.longest ? K.emerald : K.fg.opacity(0.24))
                        .frame(maxWidth: 26)
                        .frame(height: bar.seconds == 0 ? 2 : max(4, Double(bar.seconds) / most * Self.height))
                        .scaleEffect(y: grown || still ? 1 : 0.05, anchor: .bottom)
                        .animation(reduceMotion ? nil : Motion.spring.delay(Double(index) * 0.045), value: grown)
                    Text(PocketRecapPresentation.weekday(bar.date, short: true)).font(K.mono(11))
                        .foregroundStyle(bar.longest ? K.fg : K.muted).frame(height: 13)
                }
                .frame(maxWidth: .infinity, alignment: .bottom)
                .accessibilityElement()
                .accessibilityLabel("\(PocketRecapPresentation.weekday(bar.date)), \(PocketRecapPresentation.hours(bar.seconds))")
            }
        }
        .frame(height: Self.height + 20, alignment: .bottom)
        .overlay(alignment: .bottom) {
            if let goal {
                GoalLine().stroke(K.muted, style: StrokeStyle(lineWidth: 1, dash: [4, 4])).frame(height: 1)
                    .offset(y: -(20 + Double(goal) / most * Self.height)).accessibilityHidden(true)
            }
        }
        .onAppear { grown = true }
    }

    private struct GoalLine: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }
}

/// The same drawings as a notification's picture.
@MainActor
enum RecapPicture {
    static func image(_ picture: PocketAlert.Picture, state: PocketMacState, at: Date, scheme: ColorScheme) -> UIImage? {
        let content: AnyView
        switch picture {
        case .ring:
            guard let day = PocketRecapPresentation.today(state, now: at), day.seconds >= 60 else { return nil }
            content = AnyView(RecapRing(seconds: day.seconds, goal: state.recap?.goalSeconds, coding: state.coding, still: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity))
        case .week:
            guard let week = PocketRecapPresentation.week(state.recap, now: at) else { return nil }
            content = AnyView(RecapBars(week: week, goal: state.recap?.goalSeconds, still: true).padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxHeight: .infinity))
        }
        let renderer = ImageRenderer(content: content.frame(width: 360, height: 180).background(K.card).environment(\.colorScheme, scheme))
        renderer.scale = 3
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light).performAsCurrent { image = renderer.uiImage }
        return image
    }
}

// MARK: - Prayer times

struct PrayersSheet: View {
    @Environment(PocketModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let today = model.state?.prayers ?? []
            let later = (today + (model.state?.prayersAhead ?? [])).filter { $0.at > now }.sorted { $0.at < $1.at }
            MacSheetFrame(eyebrow: "Prayer times", sentence: sentence(later)) {
                if today.isEmpty {
                    Text("Turn on prayer times in Zenith on your Mac, and today's show here.")
                        .font(K.sans(13)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                } else {
                    SectionLabel(text: "Today", trailing: "from your Mac")
                    Rows {
                        ForEach(Array(today.enumerated()), id: \.element.name) { index, prayer in
                            let next = prayer == later.first
                            Row(symbol: next ? "moon.stars.fill" : "moon.stars", title: prayer.name,
                                meta: next ? PocketPresentation.countdown(to: prayer.at, now: now) : prayer.at > now ? "later today" : "passed",
                                divider: index < today.count - 1) {
                                Text(clock(prayer.at)).font(K.mono(15, .semibold)).foregroundStyle(next ? K.blue : prayer.at > now ? K.fg : K.muted)
                            }
                        }
                    }
                }
            }
        }
    }

    private func clock(_ date: Date) -> String { PocketWidgetPresentation.clock(PocketDemo.shown(date)) }

    private func sentence(_ later: [PocketMacState.Prayer]) -> PocketSentence {
        guard let next = later.first else { return PocketSentence(lead: "No prayer times ", value: "yet", after: ".", rest: "", tone: .quiet) }
        let after = later.dropFirst().first
        return PocketSentence(lead: "\(next.name) is ", value: "at \(clock(next.at))", after: after == nil ? "." : ",",
                              rest: after.map { "\($0.name) follows at \(clock($0.at))." } ?? "", tone: .info)
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
