// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// One site: its picture, grown to the top of the screen, and under it
/// whether it's up, its last day, what's on the Mac, and its ideas.
struct ProjectPage: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let site: PocketProjects.Site
    let now: Date
    /// The picture it opens from, in the page's coordinates.
    let from: CGRect
    /// The status bar's height, which the picture goes under.
    let top: CGFloat
    let out: Bool
    let close: () -> Void
    let sheet: (ProjectsView.Sheet) -> Void
    let push: (PocketProjects.Site) -> Void

    @State private var store = ProjectsStore.shared

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .top) {
                K.bg.ignoresSafeArea().opacity(out ? 1 : 0)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        picture(width).zIndex(1)
                        words.padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 60)
                    }
                }
                .scrollIndicators(.hidden).scrollClipDisabled(!out)
                .ignoresSafeArea(edges: .top)
                buttons
            }
        }
        .overlay(alignment: .leading) {
            // The edge swipe back, as in any app.
            Color.clear.frame(width: 18).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 14).onEnded { if $0.translation.width > 60 { close() } })
                .accessibilityHidden(true)
        }
        .allowsHitTesting(out)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private func picture(_ width: CGFloat) -> some View {
        let small = !out && !reduceMotion && from.width > 0, scale = small ? from.width / width : 1
        return SitePicture(site: site, full: true).aspectRatio(1.6, contentMode: .fit)
            .grayscale(site.isDown ? 1 : 0).brightness(site.isDown ? -0.2 : 0)
            .overlay(alignment: .top) { LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 110).opacity(out ? 1 : 0) }
            .clipShape(RoundedRectangle(cornerRadius: small ? 18 / scale : 0, style: .continuous))
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: small ? from.minX : 0, y: small ? from.minY + top : 0)
            .opacity(!out && (reduceMotion || site.isDown || from.width == 0) ? 0 : 1)
    }

    private var buttons: some View {
        HStack {
            round("chevron.left", "Back", close)
            Spacer()
            if site.repo != nil { round("lightbulb", "New idea") { sheet(.idea(site)) } }
        }
        .padding(.horizontal, 16).padding(.top, 6)
        .opacity(out ? 1 : 0)
    }

    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
                .background(Color(red: 0.078, green: 0.086, blue: 0.094).opacity(0.76), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1)).contentShape(Circle())
        }
        .pressable().accessibilityLabel(label)
    }

    // MARK: Under the picture

    private var words: some View {
        let hero = PocketProjectsPresentation.hero(site)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(hero.bold)
                if !hero.rest.isEmpty { Text(hero.rest).foregroundStyle(K.muted) }
            }
            .font(K.sans(27, bold: true)).tracking(-0.6).lineHeight(.exact(points: 32)).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).modifier(rise(0))
            HStack(spacing: 8) {
                action("Ask Claude", "terminal", primary: site.isDown, ask)
                action(site.isDown ? "Open Vercel" : "Open", "arrow.up.right", primary: !site.isDown) {
                    if let url = URL(string: site.isDown ? "https://vercel.com/dashboard" : site.url) { openURL(url) }
                }
            }
            .padding(.top, 14).modifier(rise(1))
            ProjectPulse(site: site, on: out).padding(.horizontal, 4).padding(.top, 30).modifier(rise(2))
            facts.padding(.top, 14).modifier(rise(3))
            ideas.padding(.top, 34).modifier(rise(4))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rise(_ index: Int) -> Rise { Rise(up: out, delay: reduceMotion ? 0 : 0.10 + Double(index) * 0.05) }

    private func action(_ title: String, _ symbol: String, primary: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(K.sans(14, bold: true)).lineLimit(1)
            }
            .foregroundStyle(primary ? K.inverse : K.fg).frame(maxWidth: .infinity).frame(height: 48)
            .background(primary ? K.fg : K.track, in: Capsule()).contentShape(Capsule())
        }
        .pressable()
    }

    /// Kickoff, on this site's folder.
    private func ask() {
        if let why = PocketPresentation.kickoffBlocker(model.claude, reachable: model.canControl()) { model.show(why, ok: false); return }
        guard let folder = site.folderID else { model.show("Claude Code hasn't worked on \(site.name) on this Mac yet. Start it there once.", ok: false); return }
        sheet(.claude(folder))
    }

    private var facts: some View {
        VStack(spacing: 0) {
            fact("Last deploy", PocketProjectsPresentation.deployed(site, now: now)) { EmptyView() }
            if let local = PocketProjectsPresentation.onMac(site) {
                line
                let going = site.path.map(store.pushing.contains) ?? false
                fact("On this Mac", local.line) {
                    if local.push, site.path != nil { MiniButton(title: going ? "Pushing" : "Push", symbol: "icloud.and.arrow.up") { push(site) }.disabled(going) }
                    else if !site.changed.isEmpty { MiniButton(title: "Look", symbol: "eye") { sheet(.changes(site)) } }
                }
            }
            line
            fact("Address", site.url.replacingOccurrences(of: "https://", with: "")) { EmptyView() }
        }
        .surface(radius: 20)
    }

    private var line: some View { Rectangle().fill(K.border).frame(height: 1) }

    private func fact<Trailing: View>(_ title: String, _ value: String, @ViewBuilder _ trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(K.sans(12)).foregroundStyle(K.muted)
                Text(value).font(K.sans(15, bold: true)).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
    }

    private var ideas: some View {
        let fresh = store.fresh[site.id] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Ideas").font(K.sans(19, bold: true)).tracking(-0.4).padding(.horizontal, 4).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            if site.repo == nil {
                Text("Its code isn't on GitHub, so there is nowhere to keep ideas.").font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4)
            } else {
                if fresh.isEmpty, site.ideas.isEmpty {
                    Text("Nothing yet. Say one when it comes to you.").font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4)
                }
                ForEach(fresh, id: \.self) { title in idea(title, "Saving it on GitHub", nil).transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
                ForEach(site.ideas) { each in
                    let on = store.isTonight(each, of: site)
                    idea(each.title, on ? "Claude does it tonight" : "Saved as an issue on GitHub", site.folderID == nil ? nil : each)
                }
                if site.folderID == nil, site.path != nil, !site.ideas.isEmpty, model.claude?.projects != nil {
                    Text("Open Claude Code in this project's folder on your Mac once, and it can take these at night.")
                        .font(K.sans(13)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                }
                Button { sheet(.idea(site)) } label: {
                    Label("New idea", systemImage: "plus").font(K.sans(13, bold: true)).foregroundStyle(K.inverse).padding(.horizontal, 20).frame(height: 46).background(K.fg, in: Capsule())
                }
                .pressable().padding(.top, 6)
            }
        }
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: fresh)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: site.ideas)
    }

    private func idea(_ title: String, _ note: String, _ each: PocketProjects.Idea?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(K.sans(15, bold: true)).fixedSize(horizontal: false, vertical: true)
                Text(note).font(K.sans(13)).foregroundStyle(K.muted).contentTransition(.opacity)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let each {
                let on = store.isTonight(each, of: site)
                Button {
                    withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { if store.toggleTonight(each, of: site) { Haptics.success() } else { Haptics.tap() } }
                } label: {
                    Image(systemName: on ? "moon.fill" : "moon").font(.system(size: 17, weight: .medium)).foregroundStyle(on ? K.inverse : K.muted)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44).background(on ? K.fg : .clear, in: Circle()).rotationEffect(.degrees(on && !reduceMotion ? -18 : 0)).contentShape(Circle())
                }
                .pressable(haptic: false)
                .accessibilityLabel("Do it tonight").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10).frame(minHeight: 64)
        .surface(radius: 18)
    }
}

/// The words under the picture come up one after another.
private struct Rise: ViewModifier {
    let up: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.opacity(up ? 1 : 0).offset(y: up || reduceMotion ? 0 : 18).animation(up ? Motion.reveal.delay(delay) : .easeOut(duration: 0.12), value: up)
    }
}

/// The last day in half hours: taller is slower, amber is no answer, a gap
/// is when the Mac wasn't looking.
private struct ProjectPulse: View {
    let site: PocketProjects.Site
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bars = PocketProjectsPresentation.bars(site.pulse)
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(bars.enumerated()), id: \.offset) { index, height in
                    let dead = site.pulse[index] < 0
                    Capsule().fill(dead ? K.amber : K.fg).opacity(height == nil ? 0.08 : dead || index == bars.count - 1 ? 1 : 0.2)
                        .frame(maxWidth: .infinity).frame(height: 54 * (height ?? 0.06))
                        .scaleEffect(y: on || reduceMotion ? 1 : 0, anchor: .bottom)
                        .animation(reduceMotion ? nil : Motion.reveal.delay(on ? 0.26 + Double(index) * 0.012 : 0), value: on)
                }
            }
            .frame(height: 54, alignment: .bottom)
            HStack {
                Text("24 hours ago")
                Spacer()
                Text(PocketProjectsPresentation.pulseLine(site))
            }
            .font(K.sans(12)).foregroundStyle(K.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Answers over the last 24 hours")
        .accessibilityValue(PocketProjectsPresentation.pulseLine(site) == "Now" ? site.latencyMs.map(PocketProjectsPresentation.seconds) ?? "" : PocketProjectsPresentation.pulseLine(site))
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
