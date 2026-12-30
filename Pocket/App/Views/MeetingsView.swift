// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

extension K {
    /// The colour of a recording.
    static let ember = dynamic(light: Color(red: 0.898, green: 0.345, blue: 0.180), dark: Color(red: 0.941, green: 0.451, blue: 0.294))
}

/// Meetings: what's left to do from them, the last one as its own sound, and
/// the ones before.
struct MeetingsView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    let now: Date

    typealias Words = PocketMeetingsPresentation
    @State private var store = MeetingStore.shared
    @State private var open: String?
    @State private var asking = false
    @State private var recording = false
    @State private var refused = false

    var body: some View {
        ZStack {
            if let open, let meeting = store.meeting(open) {
                MeetingPage(meeting: meeting, now: now) { show(nil) }.transition(.opacity)
            } else { home.transition(.opacity) }
        }
        .sheet(isPresented: $asking) { MeetingStartSheet { language, listen in begin(language, listen) } }
        .fullScreenCover(isPresented: $recording) {
            MeetingCover { id in
                recording = false
                guard let id else { return }
                show(id)
                Task { await store.finish(id, model: model, again: true) }
            }
        }
        .task(id: model.link == .live) { await store.finishAll(model: model) }
        .onDisappear { MeetingPlayer.shared.stop() }
        // Recording goes on when Pocket is left; coming back finds it.
        .onAppear { if store.live != nil { recording = true } }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.meetings)) { ask in
            switch ask.object as? String {
            case "ask": asking = true
            case "record": asking = false; begin("id", false)
            case "said": store.rehearse(25)
            case "result": recording = false; Task { await store.throwAway() }; show(store.meetings.first?.id)
            case "play": if let meeting = store.meetings.first { _ = MeetingPlayer.shared.toggle(meeting, at: 19) }
            default: asking = false; recording = false; MeetingPlayer.shared.stop(); show(nil)
            }
        }
        #endif
    }

    private func show(_ id: String?) {
        MeetingPlayer.shared.stop()
        withAnimation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.28))) { open = id }
    }

    private func begin(_ language: String, _ listen: Bool) {
        Task {
            // Up at once: the first words are the easiest to miss.
            guard await store.record(language: language, listen: listen) else { refused = true; Haptics.warning(); return }
            refused = false
            Haptics.press()
            recording = true
        }
    }

    private var home: some View {
        let words = refused ? ("It can't hear anything.", "Allow the microphone for Pocket in Settings.") : Words.hero(store.meetings, now: now)
        return QuietPage(title: "Meetings", bold: words.0, rest: words.1) {
            if refused { QuietButton(title: "Open Settings", symbol: "gearshape", primary: true) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } } else {
                QuietButton(title: "Record a meeting", symbol: "mic", primary: true) { asking = true }
            }
        } content: {
            if let last = store.meetings.first {
                Button { show(last.id) } label: { card(last) }.pressable().padding(.top, 30).blurFade(index: 2)
            } else {
                card(nil).padding(.top, 30).blurFade(index: 2)
            }
            if store.meetings.count > 1 {
                QuietHeading("Before that")
                VStack(spacing: 4) { ForEach(store.meetings.dropFirst()) { row($0) } }.blurFade(index: 3)
            }
        }
    }

    private func card(_ meeting: PocketMeeting?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(meeting.map { Words.name($0) } ?? "Nothing recorded yet").font(K.sans(25, bold: true)).tracking(-0.8).foregroundStyle(K.fg).lineLimit(2).multilineTextAlignment(.leading)
            Text(meeting.map { store.reading.contains($0.id) ? "Finding the tasks in it" : Words.when($0, now: now) } ?? "Your first meeting shows up here.").font(K.sans(14)).foregroundStyle(K.muted).contentTransition(.opacity)
            MeetingBars(levels: meeting?.bars(19) ?? Array(repeating: 0.05, count: 19), color: meeting == nil ? K.faint : K.ember).frame(height: 194).padding(.top, 38)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 30)
        .background(K.paper, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.05), radius: 16, y: 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func row(_ meeting: PocketMeeting) -> some View {
        Button { show(meeting.id) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Words.name(meeting)).font(K.sans(16, bold: true)).lineLimit(1)
                    Text(Words.when(meeting, now: now)).font(K.sans(14)).foregroundStyle(K.muted)
                }
                Spacer(minLength: 0)
                Text(store.reading.contains(meeting.id) ? "Reading it" : Words.left(meeting)).font(K.sans(14)).foregroundStyle(K.muted).contentTransition(.opacity)
            }
            .foregroundStyle(K.fg).padding(.horizontal, 4).frame(minHeight: 62).contentShape(Rectangle())
        }
        .pressable().accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// A meeting as its own sound: the bars open from the middle, one after another.
struct MeetingBars: View {
    let levels: [Double]
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false
    var body: some View {
        HStack(spacing: 0) {
            ForEach(levels.indices, id: \.self) { index in
                GeometryReader { box in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color)
                        .frame(height: max(6, box.size.height * levels[index])).frame(maxHeight: .infinity)
                        .scaleEffect(y: grown || reduceMotion ? 1 : 0.04)
                        .animation(Motion.respecting(reduceMotion, Motion.spring.delay(0.12 + Double(index) * 0.022)), value: grown)
                }
                .frame(width: 10)
                if index < levels.count - 1 { Spacer(minLength: 2) }
            }
        }
        .onAppear { grown = true }
        .accessibilityHidden(true)
    }
}

/// One meeting: what came out of it, each with the moment it was said.
struct MeetingPage: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let meeting: PocketMeeting
    let now: Date
    let back: () -> Void

    typealias Words = PocketMeetingsPresentation
    @State private var store = MeetingStore.shared
    @State private var player = MeetingPlayer.shared
    @State private var renaming = false
    @State private var name = ""
    @State private var deleting = false
    @State private var words = false

    private var reading: Bool { store.reading.contains(meeting.id) }

    var body: some View {
        let hero = reading ? ("Reading it once more.", "GPT is looking for what matters.") : Words.hero(meeting, now: now)
        QuietPage(title: Words.name(meeting), bold: hero.0, rest: hero.1, back: back, corner: AnyView(menu)) {
            if meeting.notes == nil, !reading { QuietButton(title: meeting.lines.isEmpty ? "Write it down" : "Find the tasks", symbol: meeting.lines.isEmpty ? "text.quote" : "text.magnifyingglass", primary: true) { Task { await store.finish(meeting.id, model: model, again: true) } } }
        } content: {
            if let line = store.trouble[meeting.id], !reading { Text(line).font(K.sans(14)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 14) }
            if let notes = meeting.notes {
                if !notes.points.isEmpty { QuietHeading("Points"); points(notes.points).blurFade(index: 2) }
                if !notes.decisions.isEmpty { QuietHeading("Decisions"); points(notes.decisions).blurFade(index: 3) }
                if !notes.tasks.isEmpty { QuietHeading("Tasks"); tasks(notes.tasks).blurFade(index: 4) }
            } else if reading {
                VStack(alignment: .leading, spacing: 22) { ForEach([0.82, 0.6, 0.72], id: \.self) { share in Capsule().fill(K.track).frame(height: 16).scaleEffect(x: share, anchor: .leading) } }
                    .modifier(Shimmer()).padding(.top, 64).accessibilityHidden(true)
            } else if !meeting.lines.isEmpty {
                QuietHeading("What was said")
                MeetingLines(meeting: meeting) { play($0) }.blurFade(index: 2)
            }
            Color.clear.frame(height: player.moment == nil ? 20 : 90)
        }
        .overlay(alignment: .bottom) {
            if let moment = player.moment {
                MomentBar(moment: moment).padding(.horizontal, 20).padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.respecting(reduceMotion, Motion.toast), value: player.moment)
        .animation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.3)), value: reading)
        .alert("What was it about?", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { let new = name.trimmingCharacters(in: .whitespacesAndNewlines); if !new.isEmpty { store.change(meeting.id) { $0.name = String(new.prefix(60)) } } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this meeting?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete the sound and the notes", role: .destructive) { let id = meeting.id; back(); store.delete(id) }
        } message: { Text("It can't be brought back. Tasks already in Reminders stay there.") }
        .sheet(isPresented: $words) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { SheetHead(title: "What was said") { words = false }; MeetingLines(meeting: meeting) { play($0) } }.padding(20)
            }
            .overlay(alignment: .bottom) { if let moment = player.moment { MomentBar(moment: moment).padding(20) } }
            .background(K.bg).presentationDetents([.large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        }
    }

    private var menu: some View {
        Menu {
            Button("Rename", systemImage: "pencil") { name = Words.name(meeting); renaming = true }
            if meeting.notes != nil, !meeting.lines.isEmpty { Button("What was said", systemImage: "text.quote") { words = true } }
            ShareLink(item: Words.share(meeting, now: now)) { Label("Share the notes", systemImage: "square.and.arrow.up") }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
        } label: { RoundSymbol(symbol: "ellipsis") }
        .accessibilityLabel("More")
    }

    private func play(_ second: Double) {
        Haptics.tap()
        if !player.toggle(meeting, at: second) { model.show("The sound isn't here anymore", ok: false) }
    }

    private func points(_ list: [PocketMeetingNotes.Point]) -> some View {
        VStack(spacing: 18) {
            ForEach(list, id: \.self) { point in
                HStack(spacing: 16) {
                    Text(point.text).font(K.sans(16, bold: true)).tracking(-0.2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    MomentPill(at: point.at, on: playing(point.at)) { play(point.at) }
                }
            }
        }
    }

    private func playing(_ second: Double) -> Bool { player.moment?.meeting == meeting.id && player.moment?.at == second }

    @ViewBuilder private func tasks(_ list: [PocketMeetingNotes.Job]) -> some View {
        VStack(spacing: 6) { ForEach(list) { task($0) } }
        let mine = list.filter { $0.mine && !$0.done }, left = mine.filter { $0.reminder == nil }
        if list.allSatisfy({ !$0.mine && !$0.done }) {
            Text("Tap a task's name to make it yours.").font(K.sans(14)).foregroundStyle(K.muted).padding(.top, 14)
        } else if !mine.isEmpty {
            Button {
                Task {
                    switch await store.remind(meeting.id) {
                    case nil: model.show("Allow Reminders for Pocket in Settings", ok: false)
                    case 0?: model.show("Reminders didn't take them", ok: false)
                    case let count?: Haptics.success(); model.show(count == 1 ? "1 task in Reminders" : "\(count) tasks in Reminders", ok: true)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: left.isEmpty ? "checkmark" : "bell").font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    Text(left.isEmpty ? "Yours are in Reminders" : "Put mine in Reminders").font(K.sans(15, bold: true)).contentTransition(.opacity)
                }
                .modifier(WideCapsule(primary: !left.isEmpty))
            }
            .pressable().allowsHitTesting(!left.isEmpty).padding(.top, 20)
        }
    }

    private func task(_ task: PocketMeetingNotes.Job) -> some View {
        HStack(spacing: 6) {
            Button { Haptics.select(); withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.tick(meeting.id, task.id) } } label: {
                ZStack {
                    Circle().strokeBorder(task.done ? .clear : K.faint, lineWidth: 2)
                    Circle().fill(K.fg).scaleEffect(task.done ? 1 : 0.01).opacity(task.done ? 1 : 0)
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(K.inverse).scaleEffect(task.done ? 1 : 0.4).opacity(task.done ? 1 : 0)
                }
                .frame(width: 26, height: 26).frame(width: 46, height: 52).contentShape(Rectangle())
            }
            .pressable(haptic: false).accessibilityLabel(task.text).accessibilityAddTraits(task.done ? .isSelected : [])
            Button {
                Haptics.select()
                store.change(meeting.id) { meeting in if let index = meeting.notes?.tasks.firstIndex(where: { $0.id == task.id }) { meeting.notes?.tasks[index].mine.toggle() } }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.text).font(K.sans(16, bold: true)).tracking(-0.2).strikethrough(task.done, color: K.muted).foregroundStyle(task.done ? K.muted : K.fg).multilineTextAlignment(.leading)
                    Text(Words.detail(task, now: now)).font(K.sans(14)).foregroundStyle(K.muted).contentTransition(.opacity)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .pressable(haptic: false).accessibilityHint(task.mine ? "Makes it someone else's" : "Makes it yours")
            MomentPill(at: task.at, on: playing(task.at)) { play(task.at) }.padding(.leading, 8)
        }
        .frame(minHeight: 62)
    }
}

/// Every line with its time; tap one to hear it.
private struct MeetingLines: View {
    let meeting: PocketMeeting
    let play: (Double) -> Void
    @State private var player = MeetingPlayer.shared
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(meeting.lines.indices, id: \.self) { index in
                let line = meeting.lines[index], on = player.moment?.at == line.at
                Button { play(line.at) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(PocketMeetingsPresentation.clock(line.at)).font(K.sans(13, bold: true)).monospacedDigit().foregroundStyle(on ? K.fg : K.muted)
                        Text(line.text).font(K.sans(16)).foregroundStyle(K.fg).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8).padding(.horizontal, 10).background(on ? K.track : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
                }
                .pressable(haptic: false).accessibilityHint("Plays it")
            }
        }
        .padding(.horizontal, -10)
    }
}

/// The second something was said at. Tap to hear it.
private struct MomentPill: View {
    let at: Double
    let on: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: on ? "pause.fill" : "play.fill").font(.system(size: 11)).contentTransition(.symbolEffect(.replace))
                Text(PocketMeetingsPresentation.clock(at)).font(K.sans(13.5, bold: true)).monospacedDigit().fixedSize()
            }
            .foregroundStyle(on ? K.inverse : K.fg).padding(.horizontal, 15).frame(height: 44).background(on ? K.fg : K.track, in: Capsule()).contentShape(Capsule())
            .animation(Motion.respecting(reduceMotion, Motion.quick), value: on)
        }
        .pressable(haptic: false).accessibilityLabel(on ? "Pause" : "Hear it at \(PocketMeetingsPresentation.clock(at))")
    }
}

/// What's being said while a moment plays.
private struct MomentBar: View {
    let moment: MeetingPlayer.Moment
    @State private var player = MeetingPlayer.shared
    var body: some View {
        HStack(spacing: 14) {
            Button { player.stop() } label: { Image(systemName: "pause.fill").font(.system(size: 15)).foregroundStyle(K.inverse).frame(width: 44, height: 44).background(K.fg, in: Circle()) }.pressable().accessibilityLabel("Pause")
            VStack(alignment: .leading, spacing: 9) {
                Text(moment.text).font(K.sans(14, bold: true)).lineLimit(2).foregroundStyle(K.fg).fixedSize(horizontal: false, vertical: true)
                GeometryReader { box in
                    ZStack(alignment: .leading) { Capsule().fill(K.track); Capsule().fill(K.ember).frame(width: max(4, box.size.width * player.done)) }
                }
                .frame(height: 4).animation(.linear(duration: 0.1), value: player.done).accessibilityHidden(true)
            }
        }
        .padding(12).padding(.trailing, 8).background(K.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
