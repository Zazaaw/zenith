// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Kickoff on the Claude tab: a new task for Claude Code on the Mac, the
/// tasks it runs or keeps waiting, and Overnight. Shown once the Mac lets
/// the phone start Claude Code.
struct KickoffCard: View {
    @Environment(PocketModel.self) private var model
    let claude: PocketClaude
    let now: Date

    @State private var composing = false

    var body: some View {
        let rows = PocketPresentation.kickoffRows(claude)
        let open = rows.contains(where: \.isOpen)
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Kickoff", trailing: open ? "\(rows.filter(\.isOpen).count) to do" : nil)
            VStack(alignment: .leading, spacing: 0) {
                Button { composing = true } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(K.fg)
                            .frame(width: 34, height: 34)
                            .overlay(Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(K.inverse))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Give Claude a task").font(K.sans(15, bold: true))
                            Text("It starts on your Mac, in a folder it knows").font(K.mono(11)).foregroundStyle(K.faint)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(K.faint)
                    }
                    .padding(14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!model.canControl(now: now))
                ForEach(rows) { task in
                    Rectangle().fill(K.border).frame(height: 1)
                    KickoffRow(task: task, now: now)
                }
                if open || claude.overnight == true {
                    Rectangle().fill(K.border).frame(height: 1)
                    overnight
                }
            }
            .background(K.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(K.border, lineWidth: 1))
            .animation(Motion.spring, value: rows.map(\.state))
        }
        .sheet(isPresented: $composing) {
            KickoffSheet(claude: claude, now: now).environment(model)
        }
    }

    private var overnight: some View {
        let on = claude.overnight == true
        return HStack(spacing: 12) {
            Image(systemName: on ? "moon.stars.fill" : "moon").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? K.purple : K.muted).frame(width: 34)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text("Overnight").font(K.sans(14, bold: true))
                Text(PocketPresentation.overnightCaption(claude)).font(K.mono(11)).foregroundStyle(K.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("Overnight", isOn: Binding(get: { on }, set: { model.setOvernight($0) }))
                .labelsHidden().tint(K.purple)
                .disabled(!model.canControl(now: now))
        }
        .padding(14)
    }
}

/// One task: its state as a dot, the project, the words, and how it goes.
struct KickoffRow: View {
    @Environment(PocketModel.self) private var model
    let task: PocketClaude.Kickoff
    let now: Date

    @State private var confirming = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(K.color(PocketPresentation.kickoffTone(task.state)))
                .frame(width: 8, height: 8).padding(.top, 6).frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.project).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                Text(task.text).font(K.sans(14)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(PocketPresentation.kickoffLine(task, now: now)).font(K.mono(11))
                    .foregroundStyle(task.state == .failed ? K.red : K.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            if task.isOpen, task.state != .starting {
                Button { confirming = true } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(K.muted)
                        .frame(width: 28, height: 28).background(K.track, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!model.canControl(now: now))
                .accessibilityLabel(task.state == .running ? "Stop this task" : "Take off the queue")
            }
        }
        .padding(14)
        .confirmationDialog(task.state == .running ? "Stop this task?" : "Take it off the queue?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(task.state == .running ? "Stop" : "Take off", role: .destructive) { model.cancelKickoff(task) }
        } message: {
            Text(task.state == .running ? "Claude Code's session on the Mac ends where it is." : "It won't start.")
        }
    }
}

/// A new task: the folder, the words (typed or spoken), now or queued.
/// Face ID first: the task makes Claude Code act on the Mac.
struct KickoffSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let claude: PocketClaude
    let now: Date
    /// The folder it opens on, when it was asked for from a project.
    var folder: String?

    @State private var project: String?
    @State private var draft = ""
    @State private var queue = false
    @State private var sending = false
    @State private var dictation = Dictation()
    @State private var spokenAfter = ""
    @FocusState private var focused: Bool

    var body: some View {
        let projects = claude.projects ?? []
        let chosen = projects.first { $0.id == project } ?? projects.first
        let blocker = PocketPresentation.kickoffBlocker(claude, reachable: model.canControl(now: now))
        let busy = claude.kickoffs?.contains { $0.state == .running || $0.state == .starting } == true
        let fits = PocketPresentation.kickoffFits(draft)
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Give Claude a task").font(K.sans(22, bold: true)).tracking(-0.4)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(K.muted)
                        .frame(width: 30, height: 30).background(K.track, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            if let blocker {
                Text(blocker).font(K.sans(14)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Folder")
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(projects) { item in
                                let picked = item.id == chosen?.id
                                Button {
                                    Haptics.select()
                                    withAnimation(Motion.quick) { project = item.id }
                                } label: {
                                    Text(item.name).font(K.sans(13, bold: true)).foregroundStyle(picked ? K.inverse : K.fg)
                                        .padding(.horizontal, 14).padding(.vertical, 9)
                                        .background(picked ? K.fg : K.card, in: Capsule())
                                        .overlay(Capsule().strokeBorder(picked ? .clear : K.border, lineWidth: 1))
                                }
                                .pressable()
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollIndicators(.hidden)
                    .padding(.horizontal, -20)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Task", trailing: draft.count > PocketPresentation.kickoffLimit - 300
                                 ? "\(draft.count)/\(PocketPresentation.kickoffLimit)" : nil)
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("What should Claude do?", text: $draft, axis: .vertical)
                            .font(K.sans(15)).lineLimit(3...10).focused($focused)
                            .padding(.vertical, 9)
                        Button {
                            Haptics.tap()
                            if !dictation.listening { spokenAfter = draft }
                            Task { await dictation.toggle() }
                        } label: {
                            Circle().fill(dictation.listening ? K.red.opacity(0.16) : K.fg.opacity(0.08))
                                .frame(width: 36, height: 36)
                                .overlay(Image(systemName: dictation.listening ? "stop.fill" : "mic.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(dictation.listening ? K.red : K.muted))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(dictation.listening ? "Stop dictation" : "Dictate")
                    }
                    .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
                    .background(K.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(focused ? K.fg.opacity(0.35) : K.border, lineWidth: focused ? 1.5 : 1))
                    if let problem = dictation.problem {
                        Text(problem).font(K.mono(11)).foregroundStyle(K.amber)
                    }
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Queue it").font(K.sans(14, bold: true))
                        Text(queue ? "Starts after the tasks before it, and waits out a used-up limit"
                                   : busy ? "Starts now, beside the task already running" : "Starts now")
                            .font(K.mono(11)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 8)
                    Toggle("Queue it", isOn: $queue.animation(Motion.quick)).labelsHidden().tint(K.fg)
                }
                Spacer(minLength: 0)
                Button { if let chosen { send(chosen) } } label: {
                    HStack(spacing: 8) {
                        if sending { ProgressView().tint(K.inverse) } else { Image(systemName: "faceid") }
                        Text(queue ? "Queue for \(chosen?.name ?? "Claude")" : "Start in \(chosen?.name ?? "Claude")")
                    }
                    .font(K.sans(15, bold: true)).foregroundStyle(K.inverse)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(K.fg, in: Capsule())
                    .opacity(fits && !sending ? 1 : 0.4)
                }
                .buttonStyle(PressStyle())
                .disabled(!fits || sending || chosen == nil)
                Text("Claude Code still asks before it acts, as it does at your desk.")
                    .font(K.mono(11)).foregroundStyle(K.faint).frame(maxWidth: .infinity)
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(K.bg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { if project == nil { project = projects.first { $0.id == folder }?.id ?? projects.first?.id } }
        .onChange(of: dictation.transcript) { _, heard in
            guard dictation.listening || !heard.isEmpty else { return }
            draft = spokenAfter.isEmpty ? heard : spokenAfter + " " + heard
        }
    }

    private func send(_ project: PocketClaude.Project) {
        focused = false
        sending = true
        Task {
            if dictation.listening { await dictation.toggle() }
            let outcome = await OwnerCheck.confirm(reason: "Start Claude Code on your Mac")
            sending = false
            switch outcome {
            case .passed:
                if model.startClaude(project, text: draft, queue: queue) {
                    Haptics.success()
                    dismiss()
                }
            case .cancelled: break
            case .unavailable(let why): model.show(why, ok: false)
            }
        }
    }
}
