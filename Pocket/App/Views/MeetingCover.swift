// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Before the first word: telling the room, the language, and whose tasks to look for.
struct MeetingStartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The language, and whether iOS can write it down now.
    let start: (String, Bool) -> Void
    @State private var store = MeetingStore.shared
    @AppStorage("meetingsLanguage") private var language = "id"
    @State private var state = MeetingRecorder.Language.ready
    @State private var fetching: Double?
    @State private var work: Task<Void, Never>?

    private var said: String { language == "en" ? "English" : "Indonesian" }

    var body: some View {
        @Bindable var store = store
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    SheetHead(title: "Before you start") { dismiss() }
                    Text("Tell the room you're recording. The sound stays on this iPhone, and you can delete it any time. Only the words go to GPT, through your Mac, to find the tasks.")
                        .font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Spoken in").font(K.sans(14, bold: true)).padding(.horizontal, 4)
                    HStack(spacing: 8) {
                        QuietChip(title: "Indonesian", on: language == "id") { language = "id" }
                        QuietChip(title: "English", on: language == "en") { language = "en" }
                    }
                    .disabled(fetching != nil)
                }
                QuietField(label: "What do they call you?", prompt: "So it knows which tasks are yours", text: $store.me)
                VStack(alignment: .leading, spacing: 12) {
                    Button(action: go) {
                        HStack(spacing: 8) {
                            Image(systemName: "mic.fill").font(.system(size: 15, weight: .semibold))
                            Text(fetching.map { "Getting \(said) ready, \(Int($0 * 100))%" } ?? "They know, start").font(K.sans(15, bold: true)).monospacedDigit().contentTransition(.opacity)
                        }
                        .modifier(WideCapsule(primary: true))
                    }
                    .pressable().disabled(fetching != nil)
                    if fetching != nil {
                        Button("Start now, write it down later") { work?.cancel(); leave(false) }.font(K.sans(14, bold: true)).foregroundStyle(K.fg).frame(maxWidth: .infinity, minHeight: 44)
                    } else if state == .toFetch {
                        Text("iOS downloads \(said) first, once. After that it works offline.").font(K.sans(14)).foregroundStyle(K.muted).padding(.horizontal, 4)
                    }
                }
                .animation(Motion.respecting(reduceMotion, Motion.quick), value: fetching != nil)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .background(K.bg).presentationDetents([.height(470), .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .task(id: language) { state = PocketDemo.isOn ? .ready : await MeetingRecorder.language(language) }
        .onDisappear { work?.cancel() }
    }

    private func go() {
        guard state == .toFetch else { leave(state == .ready); return }
        fetching = 0
        let language = language
        work = Task {
            let there = await MeetingRecorder.fetch(language) { fetching = $0 }
            guard !Task.isCancelled else { return }
            // Without the internet it still records; the words come later.
            leave(there)
        }
    }

    private func leave(_ listen: Bool) { fetching = nil; start(language, listen); dismiss() }
}

/// While it records: the words as they're heard, and how loud the room is.
struct MeetingCover: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The meeting kept, or nil when it was thrown away.
    let done: (String?) -> Void
    @State private var store = MeetingStore.shared
    @State private var folding = false
    @State private var throwing = false

    static let ground = Color(red: 0.055, green: 0.063, blue: 0.071)
    static let coral = Color(red: 1, green: 0.478, blue: 0.435)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(folding ? "Listening again" : store.paused ? "Paused by a call" : "Recording").font(K.sans(15, bold: true)).foregroundStyle(store.paused && !folding ? .white : Self.coral).contentTransition(.opacity)
                Spacer()
                Text(PocketMeetingsPresentation.clock(store.live?.seconds ?? 0)).font(K.sans(22, bold: true)).monospacedDigit().contentTransition(.numericText())
                    .accessibilityLabel("Recorded \(PocketMeetingsPresentation.length(store.live?.seconds ?? 0))")
            }
            .padding(.horizontal, 22).padding(.top, 18)
            MeetingTalk(folding: folding)
            MeetingWave(folding: folding).frame(height: 150)
            HStack(spacing: 8) {
                button("Throw away", light: false) { throwing = true }
                button("Stop", symbol: "stop", light: true, action: stop)
            }
            .opacity(folding ? 0 : 1).allowsHitTesting(!folding)
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .foregroundStyle(.white)
        .background(Self.ground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .animation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.3)), value: folding)
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: store.paused)
        .interactiveDismissDisabled()
        .confirmationDialog("Throw this recording away?", isPresented: $throwing, titleVisibility: .visible) {
            Button("Throw it away", role: .destructive) { Haptics.warning(); Task { await store.throwAway(); done(nil) } }
            Button("Keep recording", role: .cancel) {}
        }
        // The screen stays on while someone reads along.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func button(_ title: String, symbol: String? = nil, light: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .bold)) }; Text(title).font(K.sans(15, bold: true)) }
                .foregroundStyle(light ? Self.ground : .white).frame(maxWidth: .infinity).frame(height: 54)
                .background(light ? Color(white: 0.98) : .white.opacity(0.17), in: Capsule()).contentShape(Capsule())
        }
        .pressable()
    }

    private func stop() {
        Haptics.press()
        folding = true
        Task {
            // The last words are being written down; the fold gets its time.
            async let id = store.stop()
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.4 : 1.1))
            done(await id)
        }
    }
}

/// The last things said, the newest bright.
private struct MeetingTalk: View {
    let folding: Bool
    @State private var store = MeetingStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lines = Array((store.live?.lines ?? []).enumerated().suffix(14)), hearing = store.hearing
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(lines, id: \.offset) { index, line in
                    MeetingWords(text: line.text, bright: hearing.isEmpty && index == lines.last?.offset)
                        .modifier(Fold(on: folding, index: index - (lines.first?.offset ?? 0)))
                }
                if !hearing.isEmpty { MeetingWords(text: hearing, bright: true).modifier(Fold(on: folding, index: lines.count)) }
                if lines.isEmpty, hearing.isEmpty {
                    Text("Put the iPhone in the middle of the table.").font(K.sans(21, bold: true)).tracking(-0.4).foregroundStyle(.white.opacity(0.62))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.vertical, 26)
        }
        .defaultScrollAnchor(.bottom).defaultScrollAnchor(.bottom, for: .alignment).defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollIndicators(.hidden)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
        .animation(Motion.respecting(reduceMotion, .easeOut(duration: 0.35)), value: hearing)
        .animation(Motion.respecting(reduceMotion, .easeOut(duration: 0.35)), value: lines.count)
    }

    private struct Fold: ViewModifier {
        let on: Bool
        let index: Int
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        func body(content: Content) -> some View {
            content.opacity(on ? 0 : 1).blur(radius: on && !reduceMotion ? 8 : 0).offset(y: on && !reduceMotion ? 46 : 0)
                .animation(Motion.respecting(reduceMotion, .easeIn(duration: 0.4).delay(Double(index) * 0.05)), value: on)
        }
    }
}

/// A line whose words come into focus as they're heard.
private struct MeetingWords: View {
    let text: String
    let bright: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let words = text.split(separator: " ").map(String.init)
        QuietFlow(spacing: 5) {
            ForEach(words.indices, id: \.self) { index in
                Text(words[index]).font(K.sans(21, bold: true)).tracking(-0.4)
                    .transition(reduceMotion ? .opacity : AnyTransition(.blurReplace).animation(.easeOut(duration: 0.35)))
            }
        }
        .foregroundStyle(.white.opacity(bright ? 1 : 0.62))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement().accessibilityLabel(text)
    }
}

/// The room's loudness: a glow that breathes with it, behind the last seconds.
private struct MeetingWave: View {
    let folding: Bool
    @State private var store = MeetingStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let waves = store.waves, loud = CGFloat(waves.suffix(5).max() ?? 0)
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(red: 0.93, green: 0.33, blue: 0.36), Color(red: 0.86, green: 0.36, blue: 0.24).opacity(0.75), .clear], center: .center, startRadius: 0, endRadius: 100))
                .frame(width: 200, height: 200).blur(radius: 14)
                .scaleEffect(reduceMotion ? 0.9 : folding ? 0.3 : 0.66 + loud * 0.4).opacity(store.paused || folding ? 0.25 : 0.55 + loud * 0.4)
                .animation(Motion.respecting(reduceMotion, .easeOut(duration: 0.3)), value: loud)
            HStack(spacing: 0) {
                ForEach(waves.indices, id: \.self) { index in
                    Capsule().fill(.white).frame(width: 3.4, height: 68).scaleEffect(y: folding ? 0.05 : 0.06 + 0.94 * CGFloat(waves[index]))
                    if index < waves.count - 1 { Spacer(minLength: 0) }
                }
            }
            .padding(.horizontal, 32).animation(.linear(duration: 0.09), value: waves)
        }
        .accessibilityHidden(true)
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
