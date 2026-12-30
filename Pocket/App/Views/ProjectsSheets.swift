// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// An idea, said or typed, saved as an issue where the site's code is.
struct IdeaSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The site it's for; nil lets the person choose among `homes`.
    let site: PocketProjects.Site?
    let homes: [PocketProjects.Site]

    @State private var chosen: String?
    @State private var typed = ""
    @State private var missing = false
    @State private var dictation = Dictation()
    @FocusState private var typing: Bool

    private var home: PocketProjects.Site? { site ?? homes.first { $0.id == chosen } ?? homes.first }
    private var idea: String { typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? dictation.transcript : typed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "New idea") { dismiss() }
            Text("It becomes an issue in \(home?.name ?? "your repository")\(home?.isPublic == true ? ", which anyone can read." : ".")")
                .font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).contentTransition(.opacity)
            if site == nil, homes.count > 1 { choices.padding(.top, 14) }
            Text(dictation.problem ?? (missing && idea.isEmpty ? "Say it or type it first." : dictation.transcript.isEmpty ? "Say it the way you'd say it to a friend." : dictation.transcript))
                .font(K.sans(21, bold: true)).tracking(-0.4).foregroundStyle(dictation.transcript.isEmpty ? K.muted : K.fg)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                .padding(.horizontal, 4).padding(.top, 16).contentTransition(.interpolate).animation(Motion.quick, value: dictation.transcript)
            TalkWave(on: dictation.listening).frame(maxWidth: .infinity).padding(.top, 6)
            Button { typing = false; missing = false; Haptics.press(); Task { await dictation.toggle() } } label: {
                Image(systemName: dictation.listening ? "stop.fill" : "mic.fill").font(.system(size: 28, weight: .medium)).foregroundStyle(K.inverse)
                    .contentTransition(.symbolEffect(.replace)).frame(width: 76, height: 76)
                    .background(K.fg, in: RoundedRectangle(cornerRadius: dictation.listening ? 24 : 38, style: .continuous))
                    .animation(Motion.spring, value: dictation.listening)
            }
            .pressable(haptic: false).frame(maxWidth: .infinity).padding(.top, 12)
            .accessibilityLabel(dictation.listening ? "Stop" : "Speak")
            TextField("", text: $typed, prompt: Text("Or type it here").foregroundStyle(K.muted))
                .font(K.sans(15)).focused($typing).submitLabel(.done).onSubmit(keep)
                .padding(.horizontal, 14).frame(height: 46).background(K.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(typing ? K.fg.opacity(0.5) : K.border, lineWidth: 1))
                .accessibilityLabel("Type the idea").padding(.top, 18)
            Button(action: keep) { Text("Save the idea").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable().padding(.top, 16)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.height(site == nil && homes.count > 1 ? 542 : 488)]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onDisappear { dictation.stop() }
    }

    private var choices: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(homes) { each in
                    let on = each.id == home?.id
                    Button { Haptics.select(); withAnimation(Motion.quick) { chosen = each.id } } label: {
                        Text(each.name).font(K.sans(13, bold: true)).foregroundStyle(on ? K.inverse : K.fg).padding(.horizontal, 14).frame(height: 36)
                            .background(on ? K.fg : K.track, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(haptic: false)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden).padding(.horizontal, -16)
    }

    private func keep() {
        guard let home else { return }
        guard PocketProjectsPresentation.idea(idea) != nil else { missing = true; Haptics.warning(); return }
        if model.saveIdea(idea, for: home) { Haptics.success(); dismiss() }
    }
}

/// Bars that move while the phone listens, and lie down when it doesn't.
private struct TalkWave: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !on || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<27, id: \.self) { index in
                    let tall = 0.25 + abs(sin(Double(index) * 1.3)) * 0.75
                    let sway = reduceMotion ? 0.6 : (sin(time * 4.5 + Double(index) * 0.6) + 1) / 2
                    Capsule().fill(K.fg).frame(width: 5, height: on ? 8 + 70 * tall * sway : 5)
                }
            }
        }
        .frame(height: 80).animation(Motion.spring, value: on).accessibilityHidden(true)
    }
}

/// The ideas Claude works on tonight, and the button that hands them over.
struct TonightSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var store = ProjectsStore.shared
    @State private var problem: String?
    @State private var going = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "Tonight") { dismiss() }
            Text(problem ?? "Claude takes them one by one while you sleep. Each gets its own branch, and nothing goes live until you say so.")
                .font(K.sans(15)).foregroundStyle(problem == nil ? K.muted : K.fg).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4).padding(.bottom, 8).contentTransition(.opacity).animation(Motion.quick, value: problem)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.tonight) { idea in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(idea.title).font(K.sans(16, bold: true)).fixedSize(horizontal: false, vertical: true)
                                Text(idea.site).font(K.sans(14)).foregroundStyle(K.muted)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer(minLength: 0)
                            Button { withAnimation(Motion.spring) { store.remove(idea) } } label: {
                                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(K.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .pressable().accessibilityLabel("Not tonight")
                        }
                        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 12).surface(radius: 20)
                        .transition(.blurReplace)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            Button(action: sleep) { Label("Good night", systemImage: "moon.fill").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                .pressable().disabled(going || store.tonight.isEmpty).padding(.top, 12)
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 8)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onChange(of: store.tonight.isEmpty) { _, empty in if empty, !going { dismiss() } }
    }

    /// Face ID first: each idea makes Claude Code work on the Mac.
    private func sleep() {
        if let why = PocketPresentation.kickoffBlocker(model.claude, reachable: model.canControl()) { problem = why; Haptics.warning(); return }
        going = true
        Task {
            switch await OwnerCheck.confirm(reason: "Let Claude Code work on your Mac tonight") {
            case .passed: Haptics.success(); dismiss(); await model.goodNight()
            case .cancelled: going = false
            case .unavailable(let why): problem = why; going = false
            }
        }
    }
}

/// What changed on the Mac and isn't committed yet.
struct ChangesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let site: PocketProjects.Site

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: site.changedCount == 1 ? "1 file changed" : "\(site.changedCount) files changed") { dismiss() }
            Text("In \(site.name), on your Mac. Commit them there, then push from here.").font(K.sans(15)).foregroundStyle(K.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(site.changed, id: \.self) { path in
                        let name = (path as NSString).lastPathComponent, folder = (path as NSString).deletingLastPathComponent
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name.isEmpty ? path : name).font(K.sans(16, bold: true))
                            if !folder.isEmpty { Text(folder).font(K.sans(13)).foregroundStyle(K.muted) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if site.changedCount > site.changed.count { Text("and \(site.changedCount - site.changed.count) more").font(K.sans(15)).foregroundStyle(K.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
