// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Projects: every site the person has online, as it looks, with what's
/// only on the Mac and their year of code under it. A site opens out of its
/// own picture (`ProjectPage`).
struct ProjectsView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date

    typealias Words = PocketProjectsPresentation
    enum Sheet: Identifiable {
        case idea(PocketProjects.Site?), tonight, changes(PocketProjects.Site), claude(String?)
        var id: String {
            switch self {
            case .idea(let site): "idea" + (site?.id ?? "")
            case .tonight: "tonight"
            case .changes(let site): "changes" + site.id
            case .claude: "claude"
            }
        }
    }
    /// A push that would put a site live, waiting for a yes.
    struct Push: Identifiable { let path: String, name: String; var id: String { path } }

    nonisolated static let space = "projects"
    private static let header: CGFloat = 60
    private static let shownFirst = 13, inRow = 7

    @State private var store = ProjectsStore.shared
    @State private var filter = Words.Filter.all
    @State private var everything = false
    @State private var opened: PocketProjects.Site?
    /// Where the open site's picture came from.
    @State private var from = CGRect.zero
    /// The site page is all the way out of its picture.
    @State private var out = false
    @State private var sheet: Sheet?
    @State private var asking: Push?
    @State private var titled = false
    @State private var middle: String?
    @State private var frames = Frames()

    /// Where each picture is on the screen, kept out of the view's state: it changes with every scroll.
    @MainActor final class Frames { var all: [String: CGRect] = [:] }

    private var projects: PocketProjects? { store.projects }
    private var off: Bool { model.state != nil && model.state?.projectsHash == nil }
    private var sites: [PocketProjects.Site] { Words.sorted(projects?.sites ?? []) }
    /// Sites an idea can be saved for.
    private var homes: [PocketProjects.Site] { sites.filter { $0.repo != nil } }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                list(width: geometry.size.width).accessibilityHidden(opened != nil)
                bar.opacity(opened == nil ? 1 : 0)
                if let opened {
                    ProjectPage(site: sites.first { $0.id == opened.id } ?? opened, now: now, from: from, top: geometry.safeAreaInsets.top, out: out,
                                close: close, sheet: { sheet = $0 }, push: push)
                        .zIndex(1)
                }
            }
            .coordinateSpace(.named(Self.space))
            .overlay(alignment: .bottom) { night }
        }
        .statusBarHidden(opened != nil)
        .task(id: scenePhase) { if scenePhase == .active { model.lookAtProjects() } }
        .onDisappear { model.barAside = false; store.pageClosed(); SiteShots.shared.rest() }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .idea(let site): IdeaSheet(site: site, homes: homes)
                case .tonight: TonightSheet()
                case .changes(let site): ChangesSheet(site: site)
                case .claude(let folder): if let claude = model.claude { KickoffSheet(claude: claude, now: now, folder: folder) }
                }
            }
            .environment(model)
        }
        .confirmationDialog("Put \(asking?.name ?? "it") live?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { push in
            Button("Push and go live") { model.putOnline(push.path) }
        } message: { _ in Text("Vercel deploys what you push, so visitors see it in a minute or two.") }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.projects)) { note in
            switch note.object as? String {
            case "site": if let site = sites.first(where: { !$0.isDown }) { open(site) }
            case "real": if let site = sites.first(where: { SiteShots.isReal($0) }) { open(site) }
            case "idea": sheet = .idea(opened ?? homes.first)
            case "tonight": sheet = .tonight
            case "mac": pick(.mac)
            case "closed": sheet = nil; close(); pick(.all)
            default: sheet = nil
            }
        }
        #endif
    }

    // MARK: Moving about

    private func pick(_ next: Words.Filter) {
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { filter = next }
    }

    private func open(_ site: PocketProjects.Site) {
        guard opened == nil else { return }
        Haptics.soft()
        from = frames.all[site.id] ?? .zero
        opened = site
        model.barAside = true
        // The page is there first, on top of the picture it grows from.
        Task { withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.52, dampingFraction: 0.86)) { out = true } }
    }

    private func close() {
        guard let opened else { return }
        Haptics.tap()
        from = frames.all[opened.id] ?? .zero
        model.barAside = false
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.9)) { out = false } completion: { self.opened = nil }
    }

    private func push(_ site: PocketProjects.Site) {
        guard let path = site.path else { return }
        put(path, name: site.name, live: true)
    }

    private func put(_ path: String, name: String, live: Bool) {
        if live { asking = Push(path: path, name: name) } else { model.putOnline(path) }
    }

    // MARK: The page

    private var bar: some View {
        ZStack {
            Text("Projects").font(K.sans(17, bold: true)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                .opacity(titled ? 1 : 0).offset(y: titled || reduceMotion ? 0 : 8)
            HStack {
                Button { model.tab = .shelf } label: { RoundSymbol(symbol: "chevron.left") }.pressable().accessibilityLabel("Back")
                Spacer()
                if !homes.isEmpty {
                    Button { sheet = .idea(nil) } label: { RoundSymbol(symbol: "lightbulb") }.pressable().accessibilityLabel("New idea")
                }
            }
        }
        .padding(.horizontal, 16).frame(height: Self.header - 4)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: K.bg, location: 0.8), .init(color: K.bg.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 140).offset(y: -76).allowsHitTesting(false)
        }
    }

    private func list(width: CGFloat) -> some View {
        let sites = self.sites, down = sites.filter(\.isDown), up = sites.filter { !$0.isDown }
        let all = everything || filter == .live ? up : Array(up.prefix(Self.shownFirst))
        let words = off ? Words.Words("Projects is off on your Mac.", "Turn it on in Zenith's Settings, under Watchtower.") : Words.hero(projects, filter: filter, now: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(words.bold).font(K.sans(43, bold: true)).tracking(-1.6).lineHeight(.exact(points: 45)).contentTransition(.numericText())
                    if !words.rest.isEmpty { Text(words.rest).font(K.sans(16)).foregroundStyle(K.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .id(filter).transition(.blurReplace)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20).blurFade(index: 0)
                if projects == nil, !off {
                    Skeleton(height: 200, radius: 18).padding(.horizontal, 20).padding(.top, 40)
                    HStack(spacing: 14) { Skeleton(height: 105, radius: 18); Skeleton(height: 105, radius: 18) }.padding(.horizontal, 20).padding(.top, 34)
                } else if !off {
                    ProjectChips(filter: filter, pick: pick).padding(.horizontal, 20).padding(.top, 22).blurFade(index: 1)
                    if filter == .all {
                        ForEach(down) { site in tile(site).padding(.horizontal, 20).padding(.top, 20).blurFade(index: 2) }
                    }
                    if filter != .mac {
                        flow(Array(up.prefix(Self.inRow)), width: width).padding(.top, 26).blurFade(index: 2)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 20) {
                            ForEach(Array(all.dropFirst(Self.inRow).enumerated()), id: \.element.id) { index, site in tile(site).blurFade(index: min(index % 6, 5), base: 0.15) }
                        }
                        .padding(.horizontal, 20).padding(.top, 20)
                        if all.count < up.count {
                            Button { withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { everything = true } } label: {
                                Text("Show the other \(up.count - all.count)").font(K.sans(13, bold: true)).modifier(WideCapsule(primary: false))
                            }
                            .pressable().padding(.horizontal, 20).padding(.top, 22)
                        }
                    }
                    if filter == .all, !store.locals.isEmpty { heading("Only on this Mac") }
                    if filter != .live, !store.locals.isEmpty {
                        ProjectLocals(locals: store.locals) { local in
                            put(local.path, name: local.name, live: self.sites.contains { $0.path == local.path })
                        }
                        .padding(.horizontal, 20).padding(.top, filter == .mac ? 26 : 0).blurFade(index: 3)
                    }
                    if filter == .all, let year = projects?.year, !year.days.isEmpty {
                        heading("A year of code")
                        ProjectYear(year: year).padding(.horizontal, 20)
                    }
                }
            }
            .padding(.top, Self.header + 6).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(opened != nil)
        .refreshable { model.lookAtProjects(); try? await Task.sleep(for: .seconds(1.2)) }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 70 } action: { _, past in withAnimation(Motion.quick) { titled = past } }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(K.sans(27, bold: true)).tracking(-0.8).padding(.horizontal, 20).padding(.top, 68).padding(.bottom, 16).accessibilityAddTraits(.isHeader)
    }

    /// The newest ones, as a row of covers: the middle one faces you.
    private func flow(_ sites: [PocketProjects.Site], width: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(sites) { site in tile(site, cover: true).frame(width: 300) }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
        .contentMargins(.horizontal, max(0, (width - 300) / 2), for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $middle)
        .onChange(of: middle) { old, _ in if old != nil { Haptics.select() } }
    }

    private func tile(_ site: PocketProjects.Site, cover: Bool = false) -> some View {
        Button { open(site) } label: {
            ProjectTile(site: site, cover: cover && !reduceMotion, hidden: opened?.id == site.id)
                .onGeometryChange(for: CGRect.self) { proxy in
                    let frame = proxy.frame(in: .named(ProjectsView.space))
                    return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: site.isDown ? frame.width / 2.5 : frame.width / 1.6)
                } action: { frames.all[site.id] = $0 }
        }
        .buttonStyle(TilePress())
        .accessibilityLabel("\(site.name), \(site.isDown ? "down" : site.status == .unknown ? "not checked yet" : "up")")
        .accessibilityHint("Opens it")
    }

    // MARK: Tonight

    @ViewBuilder private var night: some View {
        let count = store.tonight.count
        if count > 0 {
            Button { sheet = .tonight } label: {
                HStack(spacing: 9) {
                    Image(systemName: "moon.fill").font(.system(size: 15))
                    Text("Tonight, \(count) \(count == 1 ? "idea" : "ideas")").font(K.sans(14, bold: true)).contentTransition(.numericText())
                }
                .foregroundStyle(Color(white: 0.96)).padding(.horizontal, 18).frame(height: 48)
                .background(Color(red: 0.078, green: 0.094, blue: 0.122), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                .contentShape(Capsule())
            }
            .pressable()
            .padding(.bottom, 12).offset(y: out ? 58 : 0)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct TilePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.12) : Motion.spring, value: configuration.isPressed)
    }
}

/// All, Live, Only on this Mac: the dark pill slides between them.
private struct ProjectChips: View {
    let filter: PocketProjectsPresentation.Filter
    let pick: (PocketProjectsPresentation.Filter) -> Void
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 8) {
            ForEach(PocketProjectsPresentation.Filter.allCases, id: \.self) { each in
                let on = each == filter
                Button { Haptics.select(); pick(each) } label: {
                    Text(each.title).font(K.sans(13, bold: true)).foregroundStyle(on ? K.inverse : K.fg).lineLimit(1)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background { if on { Capsule().fill(K.fg).matchedGeometryEffect(id: "pill", in: pill) } }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, -4)
    }
}

/// A site as it looks, with its name and how long it takes to answer.
private struct ProjectTile: View {
    let site: PocketProjects.Site
    let cover: Bool
    /// Its picture is out, being the page.
    let hidden: Bool

    var body: some View {
        VStack(spacing: 9) {
            Group {
                if site.isDown { dark } else { SitePicture(site: site).aspectRatio(1.6, contentMode: .fit) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(K.border, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(K.card).shadow(color: .black.opacity(0.14), radius: 12, y: 10))
            .opacity(hidden ? 0 : 1)
            .visualEffect { [cover] content, geometry in
                let turn = cover ? Self.turn(geometry) : (0, 0, 1)
                return content.scaleEffect(turn.2).rotation3DEffect(.degrees(turn.0), axis: (0, 1, 0), perspective: 0.33).offset(x: turn.1)
            }
            if !site.isDown {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(site.name).font(K.sans(15, bold: true)).tracking(-0.2).foregroundStyle(K.fg).lineLimit(1)
                    Spacer(minLength: 0)
                    if let ms = site.latencyMs { Text(PocketProjectsPresentation.seconds(ms)).font(K.sans(13)).foregroundStyle(K.muted).fixedSize() }
                }
                .padding(.horizontal, 4)
            }
        }
        .contentShape(Rectangle())
    }

    /// Down: its picture is gone, like a screen with no signal.
    private var dark: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.102, green: 0.110, blue: 0.118)
            Canvas { context, size in
                for y in stride(from: CGFloat(0), to: size.height, by: 4) { context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.white.opacity(0.05))) }
            }
            VStack(alignment: .leading, spacing: 4) {
                let words = PocketProjectsPresentation.hero(site)
                Text(words.bold.hasSuffix(".") ? String(words.bold.dropLast()) : words.bold).font(K.sans(22, bold: true)).tracking(-0.4).foregroundStyle(Color(white: 0.95))
                Text(words.rest).font(K.sans(14)).foregroundStyle(Color(white: 0.80))
            }
            .padding(.horizontal, 18).padding(.bottom, 16)
        }
        .aspectRatio(2.5, contentMode: .fit)
    }

    /// How far a cover turns away: degrees, points toward the middle, scale.
    private nonisolated static func turn(_ geometry: GeometryProxy) -> (Double, CGFloat, CGFloat) {
        guard let port = geometry.bounds(of: .scrollView(axis: .horizontal)) else { return (0, 0, 1) }
        let half = port.width / 2 + geometry.size.width / 2
        let away = max(-1, min(1, (geometry.size.width / 2 - port.midX) / half)), side = away < 0 ? -1.0 : 1.0
        let near = min(1, abs(away) / 0.28), far = max(0, (abs(away) - 0.28) / 0.72)
        return (-side * (near * 3 + far * 45), -side * far * 86, 1 - far * 0.2)
    }
}

/// The site's first screen, whole; its name until there is a picture.
struct SitePicture: View {
    let site: PocketProjects.Site
    /// The sharp one, for the page.
    var full = false
    @State private var shots = SiteShots.shared
    @State private var sharp: UIImage?

    var body: some View {
        let image = sharp ?? shots.pictures[site.id]
        ZStack {
            Color(red: 0.086, green: 0.094, blue: 0.102)
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).transition(.opacity)
            } else {
                Text(site.name).font(K.sans(full ? 27 : 17, bold: true)).tracking(-0.5).foregroundStyle(Color(white: 0.72)).multilineTextAlignment(.center).padding(14)
                    .opacity(shots.taking == site.id ? 0.5 : 1)
            }
        }
        .animation(Motion.quick, value: image == nil)
        .task(id: "\(site.id) \(site.deployedAt?.timeIntervalSince1970 ?? 0)") { await shots.want(site, now: full) }
        .task(id: shots.pictures[site.id]) { if full { sharp = await shots.full(site) } }
        .accessibilityHidden(true)
    }
}

/// Work that is nowhere but on the Mac, and the button that saves it.
private struct ProjectLocals: View {
    let locals: [PocketProjects.Local]
    let push: (PocketProjects.Local) -> Void
    @State private var store = ProjectsStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(locals.enumerated()), id: \.element.id) { index, local in
                row(local).overlay(alignment: .top) { if index > 0 { Rectangle().fill(K.border).frame(height: 1) } }
            }
        }
        .background(K.card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .surface(radius: 22)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: store.pushing)
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: locals)
    }

    private func row(_ local: PocketProjects.Local) -> some View {
        let going = store.pushing.contains(local.path), saved = store.isSaved(local.path)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(local.name).font(K.sans(15, bold: true)).lineLimit(1)
                Text(saved ? "Safe online, just now" : "\(local.commits) \(PocketProjectsPresentation.note(local))").font(K.sans(13)).foregroundStyle(K.muted).contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            if saved {
                Label("Saved", systemImage: "checkmark").font(K.sans(13, bold: true)).foregroundStyle(K.leaf).transition(.blurReplace)
            } else {
                MiniButton(title: going ? "Saving" : local.hasRemote ? "Push" : "Save online", symbol: "icloud.and.arrow.up") { push(local) }.disabled(going)
            }
        }
        .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 13)
        .overlay(alignment: .bottomLeading) { if going { SavingBar() } }
    }
}

/// How long a push takes nobody knows, so the line slows down toward the end and waits there.
private struct SavingBar: View {
    @State private var filled = false
    var body: some View {
        Rectangle().fill(K.leaf).frame(height: 2).scaleEffect(x: filled ? 0.9 : 0.02, anchor: .leading)
            .onAppear { withAnimation(.timingCurve(0.1, 0.7, 0.2, 1, duration: 14)) { filled = true } }
            .accessibilityHidden(true)
    }
}

struct MiniButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(K.sans(13, bold: true)).lineLimit(1).contentTransition(.opacity)
            }
            .foregroundStyle(K.fg).padding(.horizontal, 15).frame(height: 40).background(K.track, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle()).opacity(isEnabled ? 1 : 0.6)
        }
        .pressable()
    }
}

/// The year on GitHub, a square a day, in two halves so a finger can find
/// one; a finger moving across them reads each day.
private struct ProjectYear: View {
    let year: PocketProjects.Year
    @State private var grown: Double = 0
    @State private var touched: Int?
    @State private var letGo: Task<Void, Never>?
    @State private var size = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gap: CGFloat = 3, between: CGFloat = 14
    private var columns: Int { max(1, (weeks + 1) / 2) }
    private var weeks: Int { (year.days.count + 6) / 7 }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(touched.map { PocketProjectsPresentation.grouped(year.days[$0]) } ?? PocketProjectsPresentation.grouped(year.total))
                    .font(K.sans(23, bold: true)).tracking(-0.4).monospacedDigit().contentTransition(.numericText())
                Spacer(minLength: 0)
                Text(touched.map { PocketProjectsPresentation.dayName(year, $0) } ?? "contributions on GitHub").font(K.sans(13)).foregroundStyle(K.muted).contentTransition(.opacity)
            }
            .animation(Motion.quick, value: touched)
            YearGrid(days: year.days, columns: columns, gap: Self.gap, between: Self.between, touched: touched, grown: grown)
                .aspectRatio(ratio, contentMode: .fit)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 10).onChanged { touch($0.location) }.onEnded { _ in release(after: 0) })
                .simultaneousGesture(SpatialTapGesture().onEnded { touch($0.location); release(after: 2) })
        }
        .padding(16).surface(radius: 22)
        .onScrollVisibilityChange(threshold: 0.3) { if $0, grown == 0 { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9)) { grown = 1 } } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(PocketProjectsPresentation.grouped(year.total)) contributions on GitHub in the last year")
    }

    /// Its width against its height, squares and gaps as wide as they are tall.
    private var ratio: CGFloat {
        let cell: CGFloat = 10, wide = CGFloat(columns) * (cell + Self.gap), tall = 14 * (cell + Self.gap) + Self.between
        return wide / tall
    }

    private func touch(_ point: CGPoint) {
        letGo?.cancel()
        guard size.width > 0 else { return }
        let step = (size.width + Self.gap) / CGFloat(columns), half = step * 7 - Self.gap + Self.between
        let second = point.y >= half - Self.between / 2, y = second ? point.y - half : point.y
        let column = Int(max(0, min(CGFloat(columns - 1), point.x / step))), row = Int(max(0, min(6, y / step)))
        let index = ((second ? columns : 0) + column) * 7 + row
        guard year.days.indices.contains(index), index != touched else { return }
        touched = index
        Haptics.select()
    }

    private func release(after seconds: Double) {
        letGo?.cancel()
        letGo = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { touched = nil } }
    }
}

private struct YearGrid: View, Animatable {
    let days: [Int]
    let columns: Int
    let gap: CGFloat, between: CGFloat
    let touched: Int?
    var grown: Double
    nonisolated var animatableData: Double { get { grown } set { grown = newValue } }

    var body: some View {
        Canvas { context, size in
            let step = (size.width + gap) / CGFloat(columns), side = step - gap
            for (index, count) in days.enumerated() {
                let week = index / 7, column = week % columns, below = week >= columns
                // They come up from the first week on, each a little after the one before.
                let start = Double(column + index % 7) / Double(columns + 7) * 0.6, size = max(0, min(1, (grown - start) / 0.4))
                guard size > 0 else { continue }
                let at = CGRect(x: CGFloat(column) * step, y: CGFloat(index % 7) * step + (below ? step * 7 - gap + between : 0), width: side, height: side)
                let inset = side * (1 - size) / 2 - (index == touched ? 2 : 0)
                let path = Path(roundedRect: at.insetBy(dx: inset, dy: inset), cornerRadius: 3)
                let level = PocketProjectsPresentation.level(count)
                context.fill(path, with: .color(level == 0 ? K.track : K.leaf.opacity([0, 0.32, 0.55, 0.78, 1][level])))
                if index == touched { context.stroke(path, with: .color(K.fg), lineWidth: 1.5) }
            }
        }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
