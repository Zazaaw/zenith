// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Pocket Camera's gallery: every shot, newest first. Open one to look
/// closer, see what took it, share it, or develop it again with another
/// look or by hand.
struct GalleryView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var open: ShotLibrary.Shot?
    private var library: ShotLibrary { ShotLibrary.shared }

    var body: some View {
        let library = library
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                        .frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
                }
                .accessibilityLabel("Back to the camera")
                Spacer()
                VStack(spacing: 1) {
                    Text("Gallery").font(K.sans(17, bold: true))
                    Text(library.shots.count == 1 ? "1 shot" : "\(library.shots.count) shots")
                        .font(K.mono(10)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Color.clear.frame(width: 34, height: 34)
            }
            .padding(.horizontal, 16)
            .frame(height: 56)

            if library.shots.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "photo.stack").font(.system(size: 34, weight: .medium)).foregroundStyle(.white.opacity(0.4))
                    Text("No shots yet").font(K.sans(17, bold: true))
                    Text("Everything Pocket Camera takes shows up here,\nready to take another look.")
                        .font(K.sans(13)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(library.shots) { shot in
                            Button { open = shot } label: {
                                Color.white.opacity(0.06)
                                    .aspectRatio(1, contentMode: .fill)
                                    .overlay {
                                        if let picture = library.thumbnail(shot) {
                                            Image(uiImage: picture).resizable().scaledToFill()
                                        }
                                    }
                                    .clipped()
                                    .overlay(alignment: .bottomLeading) {
                                        if shot.edited {
                                            Image(systemName: "slider.horizontal.3").font(.system(size: 10, weight: .bold))
                                                .padding(5).background(.black.opacity(0.5), in: Circle()).padding(5)
                                        }
                                    }
                            }
                            .accessibilityLabel("Shot from \(shot.date.formatted(date: .abbreviated, time: .shortened)), \(shot.look.name)")
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .fullScreenCover(item: $open) { shot in
            ShotViewer(start: shot.id).environment(model)
        }
    }
}

// MARK: One shot

/// Shots one at a time, swiped through: pinch or double-tap to look
/// closer, the info card, share, edit, delete.
private struct ShotViewer: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current: String
    @State private var showingInfo = false
    @State private var editing: ShotLibrary.Shot?
    @State private var confirmingDelete = false
    @State private var chrome = true
    /// The shot GPT is naming now, and the last line that went wrong.
    @State private var captioning: String?
    @State private var captionProblem: String?
    private var library: ShotLibrary { ShotLibrary.shared }

    init(start: String) { _current = State(initialValue: start) }

    private var shot: ShotLibrary.Shot? { library.shots.first { $0.id == current } }

    var body: some View {
        let library = library
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(library.shots) { shot in
                    ZoomablePhoto(shot: shot) { withAnimation(.easeOut(duration: 0.2)) { chrome.toggle() } }
                        .tag(shot.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            if chrome {
                VStack {
                    topBar
                    Spacer()
                    if let shot, shot.caption != nil || captioning == shot.id || captionProblem != nil {
                        CaptionCard(shot: shot, asking: captioning == shot.id, problem: captionProblem)
                            .padding(.horizontal, 14)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if showingInfo, let shot { InfoCard(shot: shot).padding(.horizontal, 14).transition(.move(edge: .bottom).combined(with: .opacity)) }
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(Motion.spring, value: showingInfo)
        .animation(Motion.spring, value: captioning)
        .animation(Motion.spring, value: shot?.caption)
        .onChange(of: current) { _, _ in captionProblem = nil }
        .fullScreenCover(item: $editing) { shot in
            EditorView(shot: shot).environment(model)
        }
        .confirmationDialog("Delete this shot from Pocket?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("The copies on the Mac and in Photos stay.")
        }
        .onChange(of: library.shots.isEmpty) { _, empty in if empty { dismiss() } }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                    .frame(width: 36, height: 36).background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Back to the gallery")
            Spacer()
            if let shot {
                VStack(spacing: 1) {
                    Text(shot.date.formatted(date: .abbreviated, time: .omitted)).font(K.sans(14, bold: true))
                    Text(shot.date.formatted(date: .omitted, time: .shortened) + " · " + shot.look.name)
                        .font(K.mono(10)).foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            Color.clear.frame(width: 36, height: 36)
        }
        .padding(.horizontal, 14)
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            if let shot {
                ShareLink(item: library.shareURL(shot)) { barIcon("square.and.arrow.up", "Share") }
                Button { caption(shot) } label: {
                    barIcon("sparkles", shot.caption == nil ? "Caption" : "Again")
                }
                .disabled(captioning != nil)
                Button { showingInfo.toggle(); Haptics.select() } label: {
                    barIcon(showingInfo ? "info.circle.fill" : "info.circle", "Info")
                }
                Button { editing = shot } label: { barIcon("slider.horizontal.3", "Edit", accent: true) }
                Button { confirmingDelete = true } label: { barIcon("trash", "Delete") }
            }
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
    }

    private func barIcon(_ symbol: String, _ title: String, accent: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent ? Color.yellow : .white)
            Text(title).font(.system(size: 10, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    /// Asks GPT, through the Mac, for a name and a line about this shot.
    private func caption(_ shot: ShotLibrary.Shot) {
        Haptics.select()
        captioning = shot.id
        captionProblem = nil
        let url = ShotLibrary.photo(shot.id)
        Task {
            defer { captioning = nil }
            let jpeg = await Task.detached(priority: .userInitiated) { () -> Data? in
                guard let image = UIImage(contentsOfFile: url.path)?
                    .preparingThumbnail(of: CGSize(width: PocketAsk.pixels, height: PocketAsk.pixels)) else { return nil }
                return [0.7, 0.55, 0.4].lazy.compactMap { image.jpegData(compressionQuality: $0) }
                    .first { $0.count <= PocketAsk.maxBytes }
            }.value
            guard let jpeg else { captionProblem = "Pocket couldn't read this photo."; return }
            let body = await FilesStore.shared.ask(.ask(PocketAsk(kind: .caption, jpeg: jpeg)), model: model,
                                                   timeout: CameraModel.gptTimeout)
            switch body {
            case .answer(let answer)?:
                await library.describe(shot, title: answer.title, caption: answer.caption)
                Haptics.success()
            case .failed(let line)?:
                captionProblem = line
            default:
                captionProblem = FilesStore.shared.problem ?? PocketPresentation.noAnswer
            }
        }
    }

    private func delete() {
        guard let shot, let index = library.shots.firstIndex(of: shot) else { return }
        let next = library.shots.indices.contains(index + 1) ? library.shots[index + 1] : (index > 0 ? library.shots[index - 1] : nil)
        if let next { current = next.id }
        library.delete(shot)
        Haptics.success()
    }
}

/// GPT's name and line for a shot, with Copy; asked from the bar's Caption.
private struct CaptionCard: View {
    let shot: ShotLibrary.Shot
    let asking: Bool
    let problem: String?
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.yellow)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                if asking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(.white)
                        Text("Writing a caption…").font(K.sans(14)).foregroundStyle(.white.opacity(0.8))
                    }
                } else if let problem {
                    Text(problem).font(K.sans(13)).foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let title = shot.title {
                        Text(title).font(K.sans(15, bold: true))
                    }
                    if let caption = shot.caption {
                        Text(caption).font(K.sans(14)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
            if !asking, problem == nil, let caption = shot.caption {
                Button {
                    UIPasteboard.general.string = caption
                    copied = true
                    Haptics.success()
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 12, weight: .bold))
                        .frame(width: 30, height: 30).background(.white.opacity(0.12), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(copied ? "Copied" : "Copy the caption")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.6))
                    copied = false
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A photo that pinches and double-taps closer; a single tap hides the bars.
private struct ZoomablePhoto: View {
    let shot: ShotLibrary.Shot
    let tap: () -> Void
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var settled: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if let small = ShotLibrary.shared.thumbnail(shot) {
                    Image(uiImage: small).resizable().scaledToFit().blur(radius: 6)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .scaleEffect(scale)
            .offset(offset)
            .gesture(MagnifyGesture()
                .onChanged { scale = max(1, settled * $0.magnification) }
                .onEnded { _ in
                    settled = scale
                    if scale <= 1.01 { withAnimation(Motion.spring) { reset() } }
                })
            .simultaneousGesture(scale > 1 ? DragGesture()
                .onChanged { offset = CGSize(width: settledOffset.width + $0.translation.width,
                                             height: settledOffset.height + $0.translation.height) }
                .onEnded { _ in settledOffset = offset } : nil)
            .onTapGesture(count: 2) {
                withAnimation(Motion.spring) {
                    if scale > 1 { reset() } else { scale = 2.5; settled = 2.5 }
                }
            }
            .onTapGesture(perform: tap)
        }
        .task(id: shot.edited ? shot.hashValue : 0) {
            let url = ShotLibrary.photo(shot.id)
            image = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 2400, height: 2400))
            }.value
        }
        .accessibilityLabel("Photo, \(shot.look.name)")
    }

    private func reset() {
        scale = 1; settled = 1; offset = .zero; settledOffset = .zero
    }
}

/// What took the shot, and how it was developed.
private struct InfoCard: View {
    let shot: ShotLibrary.Shot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shot.info?.camera ?? "iPhone").font(K.sans(15, bold: true))
                    Text([shot.info?.lensName, shot.info?.lens].compactMap { $0 }.first ?? "")
                        .font(K.mono(10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer()
                if shot.hasRaw {
                    Text("RAW").font(.system(size: 10, weight: .heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(Color.orange, in: Capsule())
                }
            }
            HStack(spacing: 0) {
                cell(shot.info?.focalText ?? "–", "FOCAL")
                cell(shot.info?.apertureText ?? "–", "APERTURE")
                cell(shot.info?.shutterText ?? "–", "SHUTTER")
                cell(shot.info?.iso.map(String.init) ?? "–", "ISO")
            }
            Divider().overlay(.white.opacity(0.15))
            HStack {
                Label(shot.look.name, systemImage: "square.stack.3d.down.right.fill").font(K.sans(12, bold: true))
                Spacer()
                Text([shot.extras.aspect.rawValue, shot.extras.aperture.map { "Portrait ƒ\(CameraView.fNumber($0))" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(K.mono(10)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func cell(_ value: String, _ title: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 14, weight: .bold, design: .rounded))
            Text(title).font(.system(size: 8.5, weight: .heavy)).tracking(0.8).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: The editor

/// Develops a shot again, Lightroom style: start from any look, then light,
/// colour, the eight HSL colours, colour grading, curves, effects and the
/// extras. The preview is the shot itself, small; saving develops the full
/// photo and sends it to the Mac again. Edits can be kept as a look.
struct EditorView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let shot: ShotLibrary.Shot

    @State private var draft: PocketCameraLook
    @State private var extras: Darkroom.Extras
    @State private var tab = Tab.looks
    @State private var base: CIImage?
    @State private var preview: UIImage?
    @State private var lookPictures: [String: UIImage] = [:]
    @State private var band = PocketCameraLook.Band.orange
    @State private var wheel = 0
    @State private var channel = 0
    @State private var saving = false
    @State private var naming = false
    @State private var lookName = ""
    @GestureState private var comparing = false
    /// The people in the preview, found once per shape (portrait).
    @State private var people: (aspect: Darkroom.Aspect, mask: CIImage)?

    private var camera: CameraModel { CameraModel.shared }

    enum Tab: String, CaseIterable {
        case looks = "Looks", light = "Light", color = "Color", mix = "Mix", grading = "Grading"
        case curve = "Curve", effects = "Effects", extras = "Extras"

        var symbol: String {
            switch self {
            case .looks: "square.stack.3d.down.right"
            case .light: "sun.max"
            case .color: "thermometer.medium"
            case .mix: "paintpalette"
            case .grading: "circle.lefthalf.filled"
            case .curve: "point.topleft.down.to.point.bottomright.curvepath"
            case .effects: "sparkles"
            case .extras: "text.below.photo"
            }
        }
    }

    init(shot: ShotLibrary.Shot) {
        self.shot = shot
        _draft = State(initialValue: shot.look)
        _extras = State(initialValue: shot.extras)
    }

    private struct RenderKey: Equatable {
        var look: PocketCameraLook
        var extras: Darkroom.Extras
        var comparing: Bool
        var ready: Bool
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                if let preview {
                    Image(uiImage: preview).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration: 0.2).sequenced(before: DragGesture(minimumDistance: 0))
                .updating($comparing) { value, state, _ in if case .second(true, _) = value { state = true } })
            .overlay(alignment: .top) {
                Text(comparing ? "ORIGINAL" : "HOLD TO COMPARE")
                    .font(.system(size: 9.5, weight: .heavy)).tracking(1)
                    .foregroundStyle(comparing ? .black : .white.opacity(0.5))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(comparing ? Color.yellow : .clear, in: Capsule())
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }

            panel
                .frame(height: 236)
            tabs
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .task { await load() }
        .task(id: RenderKey(look: draft, extras: extras, comparing: comparing, ready: base != nil)) { await render() }
        .alert("Save as a look", isPresented: $naming) {
            TextField("Name", text: $lookName)
            Button("Save") {
                let name = lookName.trimmingCharacters(in: .whitespaces)
                camera.saveAsLook(draft, name: name.isEmpty ? "My look" : name)
                model.show("“\(name.isEmpty ? "My look" : name)” is in your looks.", ok: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These edits become a look in the camera, beside the others.")
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Text("Cancel").font(K.sans(14, bold: true)).padding(.horizontal, 12).frame(height: 34)
                    .background(.white.opacity(0.12), in: Capsule())
            }
            Spacer()
            Menu {
                Button { lookName = draft.name; naming = true } label: { Label("Save as a look", systemImage: "plus.square.on.square") }
                Button(role: .destructive) {
                    withAnimation(Motion.spring) { draft = shot.look; extras = shot.extras }
                    Haptics.select()
                } label: { Label("Back to how it was shot", systemImage: "arrow.uturn.backward") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                    .frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("More")
            Button { Task { await save() } } label: {
                Group {
                    if saving { ProgressView().tint(.black) } else { Text("Save").font(K.sans(14, bold: true)) }
                }
                .foregroundStyle(.black).padding(.horizontal, 16).frame(height: 34)
                .background(Color.yellow, in: Capsule())
            }
            .disabled(saving)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases, id: \.self) { item in
                    let on = item == tab
                    Button { withAnimation(Motion.spring) { tab = item }; Haptics.select() } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.symbol).font(.system(size: 17, weight: .semibold))
                            Text(item.rawValue).font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(on ? Color.yellow : .white.opacity(0.65))
                        .frame(width: 62, height: 52)
                        .background(on ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 64)
        .padding(.bottom, 4)
    }

    // MARK: Panels

    @ViewBuilder
    private var panel: some View {
        ScrollView {
            VStack(spacing: 16) {
                switch tab {
                case .looks: looksPanel
                case .light: lightPanel
                case .color: colorPanel
                case .mix: mixPanel
                case .grading: gradingPanel
                case .curve: curvePanel
                case .effects: effectsPanel
                case .extras: extrasPanel
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .scrollIndicators(.hidden)
        .background(Color(white: 0.06))
    }

    private var looksPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(camera.looks) { look in
                        let on = look.id == draft.id
                        Button {
                            withAnimation(Motion.spring) { draft = look; extras.strength = 1 }
                            Haptics.select()
                        } label: {
                            VStack(spacing: 6) {
                                Group {
                                    if let picture = lookPictures[look.id] {
                                        Image(uiImage: picture).resizable().scaledToFill()
                                    } else {
                                        Color.white.opacity(0.08)
                                    }
                                }
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.yellow, lineWidth: on ? 2.5 : 0))
                                Text(look.name).font(K.sans(10.5, bold: on)).foregroundStyle(on ? .yellow : .white.opacity(0.7))
                                    .lineLimit(1).frame(width: 70)
                            }
                        }
                        .accessibilityLabel(look.name)
                    }
                }
            }
            EditSlider(title: "Strength", value: $extras.strength, range: 0...2, neutral: 1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            if draft.id != shot.look.id || draft != shot.look {
                Text(draft.id == shot.look.id ? "Edited from \(draft.name)" : "Starting from \(draft.name)")
                    .font(K.mono(10)).foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private var lightPanel: some View {
        Group {
            EditSlider(title: "Exposure", value: bind(\.exposure), range: -5...5, step: 0.05) { String(format: "%+.2f", $0) }
            EditSlider(title: "Contrast", value: bind(\.contrast), range: -100...100)
            EditSlider(title: "Highlights", value: bind(\.highlights), range: -100...100)
            EditSlider(title: "Shadows", value: bind(\.shadows), range: -100...100)
            EditSlider(title: "Whites", value: bind(\.whites), range: -100...100)
            EditSlider(title: "Blacks", value: bind(\.blacks), range: -100...100)
        }
    }

    private var colorPanel: some View {
        Group {
            EditSlider(title: "Temp", value: bind(\.temperature), range: -100...100,
                       track: [Color(red: 0.3, green: 0.55, blue: 1), Color(white: 0.85), Color(red: 1, green: 0.8, blue: 0.3)])
            EditSlider(title: "Tint", value: bind(\.tint), range: -100...100,
                       track: [Color(red: 0.35, green: 0.85, blue: 0.4), Color(white: 0.85), Color(red: 0.9, green: 0.35, blue: 0.85)])
            EditSlider(title: "Vibrance", value: bind(\.vibrance), range: -100...100)
            EditSlider(title: "Saturation", value: bind(\.saturation), range: -100...100)
            Toggle(isOn: $draft.monochrome) { Text("Black & white").font(K.sans(13, bold: true)) }.tint(.yellow)
        }
    }

    private var mixPanel: some View {
        let i = band.rawValue
        return Group {
            HStack(spacing: 0) {
                ForEach(PocketCameraLook.Band.allCases, id: \.self) { item in
                    Button { band = item; Haptics.select() } label: {
                        Circle().fill(Self.colour(of: item))
                            .frame(width: 26, height: 26)
                            .padding(3)
                            .overlay(Circle().strokeBorder(.white, lineWidth: item == band ? 2 : 0))
                            .overlay(alignment: .topTrailing) {
                                if !draft.mix[item.rawValue].isUnchanged {
                                    Circle().fill(.white).frame(width: 5, height: 5)
                                }
                            }
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel(Self.bandName(item))
                }
            }
            EditSlider(title: "Hue", value: bind(\.mix[i].hue), range: -100...100,
                       track: [Self.colour(of: band, shift: -30), Self.colour(of: band), Self.colour(of: band, shift: 30)])
            EditSlider(title: "Saturation", value: bind(\.mix[i].saturation), range: -100...100,
                       track: [Color(white: 0.5), Self.colour(of: band)])
            EditSlider(title: "Luminance", value: bind(\.mix[i].luminance), range: -100...100,
                       track: [.black, Self.colour(of: band), .white])
        }
    }

    private var gradingPanel: some View {
        let paths: [WritableKeyPath<PocketCameraLook, PocketCameraLook.Wheel>] = [\.gradeShadows, \.gradeMidtones, \.gradeHighlights, \.gradeGlobal]
        let path = paths[wheel]
        let hue = draft[keyPath: path].hue
        return Group {
            Picker("Wheel", selection: $wheel) {
                Text("Shadows").tag(0); Text("Midtones").tag(1); Text("Highlights").tag(2); Text("Global").tag(3)
            }
            .pickerStyle(.segmented)
            EditSlider(title: "Hue", value: bind(path.appending(path: \.hue)), range: 0...360, neutral: 0,
                       track: stride(from: 0.0, through: 360, by: 60).map { Color(hue: $0 / 360, saturation: 0.8, brightness: 0.95) }) {
                "\(Int($0))°"
            }
            EditSlider(title: "Saturation", value: bind(path.appending(path: \.saturation)), range: 0...100,
                       track: [Color(white: 0.5), Color(hue: hue / 360, saturation: 0.85, brightness: 0.95)])
            EditSlider(title: "Luminance", value: bind(path.appending(path: \.luminance)), range: -100...100)
            EditSlider(title: "Blending", value: bind(\.gradeBlending), range: 0...100, neutral: 50)
            EditSlider(title: "Balance", value: bind(\.gradeBalance), range: -100...100)
        }
    }

    private var curvePanel: some View {
        let paths: [WritableKeyPath<PocketCameraLook, [PocketCameraLook.Point]>] = [\.curve, \.curveRed, \.curveGreen, \.curveBlue]
        let tints: [Color] = [.white, Color(red: 1, green: 0.35, blue: 0.35), Color(red: 0.35, green: 0.9, blue: 0.45), Color(red: 0.4, green: 0.6, blue: 1)]
        return Group {
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { i in
                    Button { channel = i; Haptics.select() } label: {
                        Text(["RGB", "R", "G", "B"][i]).font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(channel == i ? .black : tints[i])
                            .frame(width: 44, height: 28)
                            .background(channel == i ? tints[i] : Color.white.opacity(0.08), in: Capsule())
                    }
                }
                Spacer()
                Button("Reset") { draft[keyPath: paths[channel]] = []; Haptics.select() }
                    .font(K.sans(12, bold: true)).foregroundStyle(Color.yellow)
            }
            CurveEditor(points: Binding(get: { draft[keyPath: paths[channel]] }, set: { draft[keyPath: paths[channel]] = $0 }),
                        tint: tints[channel])
                .frame(height: 170)
            Text("Drag to bend · tap to add a point · double-tap a point to remove it")
                .font(K.mono(9.5)).foregroundStyle(.white.opacity(0.4))
            EditSlider(title: "Highlights", value: bind(\.parametric[3]), range: -100...100)
            EditSlider(title: "Lights", value: bind(\.parametric[2]), range: -100...100)
            EditSlider(title: "Darks", value: bind(\.parametric[1]), range: -100...100)
            EditSlider(title: "Shadows", value: bind(\.parametric[0]), range: -100...100)
        }
    }

    private var effectsPanel: some View {
        Group {
            EditSlider(title: "Texture", value: bind(\.texture), range: -100...100)
            EditSlider(title: "Clarity", value: bind(\.clarity), range: -100...100)
            EditSlider(title: "Dehaze", value: bind(\.dehaze), range: -100...100)
            EditSlider(title: "Vignette", value: bind(\.vignette), range: -100...100)
            Toggle(isOn: $extras.leak) { Text("Light leak").font(K.sans(13, bold: true)) }.tint(.yellow)
            Toggle(isOn: $extras.dust) { Text("Dust").font(K.sans(13, bold: true)) }.tint(.yellow)
            Toggle(isOn: $extras.grain) { Text("Grain").font(K.sans(13, bold: true)) }.tint(.yellow)
            if extras.grain {
                EditSlider(title: "Grain amount", value: bind(\.grain), range: 0...100, neutral: 0)
                EditSlider(title: "Grain size", value: bind(\.grainSize), range: 0...100, neutral: 25)
            }
        }
    }

    private var extrasPanel: some View {
        Group {
            HStack(spacing: 8) {
                ForEach(Darkroom.Aspect.allCases, id: \.self) { aspect in
                    Button { extras.aspect = aspect; Haptics.select() } label: {
                        Text(aspect.rawValue).font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(extras.aspect == aspect ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 34)
                            .background(extras.aspect == aspect ? Color.yellow : .white.opacity(0.08), in: Capsule())
                    }
                }
            }
            Toggle(isOn: $extras.info) { Label("Info bar", systemImage: "text.below.photo").font(K.sans(13, bold: true)) }.tint(.yellow)
            Toggle(isOn: $extras.frame) { Label("Frame", systemImage: "square.dashed").font(K.sans(13, bold: true)) }.tint(.yellow)
            Toggle(isOn: $extras.date) { Label("Date stamp", systemImage: "calendar").font(K.sans(13, bold: true)) }.tint(.yellow)
            Toggle(isOn: Binding(get: { extras.aperture != nil }, set: { extras.aperture = $0 ? 2.8 : nil })) {
                Label("Portrait blur", systemImage: "person.crop.circle").font(K.sans(13, bold: true))
            }
            .tint(.yellow)
            if let aperture = extras.aperture {
                EditSlider(title: "Depth", value: Binding(get: { aperture }, set: { extras.aperture = $0 }),
                           range: 1.4...16, neutral: 2.8, step: 0.1) { "ƒ" + CameraView.fNumber(($0 * 10).rounded() / 10) }
            }
        }
    }

    private func bind(_ path: WritableKeyPath<PocketCameraLook, Double>) -> Binding<Double> {
        Binding(get: { draft[keyPath: path] }, set: { draft[keyPath: path] = $0 })
    }

    static func colour(of band: PocketCameraLook.Band, shift: Double = 0) -> Color {
        Color(hue: ((band.center + shift + 360).truncatingRemainder(dividingBy: 360)) / 360, saturation: 0.8, brightness: 0.95)
    }

    static func bandName(_ band: PocketCameraLook.Band) -> String {
        ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"][band.rawValue]
    }

    // MARK: Developing

    private func load() async {
        guard base == nil, let data = ShotLibrary.shared.originalData(shot) else { return }
        let looks = camera.looks
        let made = await Task.detached(priority: .userInitiated) { () -> (CIImage, [String: UIImage])? in
            guard let image = Darkroom.shared.upright(data) else { return nil }
            let scale = 1400 / max(image.extent.width, image.extent.height)
            // Rendered once at preview size, so every change starts from pixels, not the full photo.
            let small = image.transformed(by: CGAffineTransform(scaleX: min(1, scale), y: min(1, scale)))
            guard let cg = Darkroom.shared.context.createCGImage(small, from: small.extent) else { return nil }
            let base = CIImage(cgImage: cg)
            var pictures: [String: UIImage] = [:]
            for look in looks { pictures[look.id] = Darkroom.shared.thumbnail(base, look: look, side: 150) }
            return (base, pictures)
        }.value
        guard let made else { return }
        base = made.0
        lookPictures = made.1
    }

    private func render() async {
        guard let base else { return }
        try? await Task.sleep(for: .milliseconds(25))
        if Task.isCancelled { return }
        let look = comparing ? PocketCameraLook.natural : draft
        var extras = self.extras
        if comparing { extras = Darkroom.Extras(grain: false, date: false, frame: false, aspect: extras.aspect) }
        let known = people?.aspect == extras.aspect ? people?.mask : nil
        let date = shot.date, info = shot.info
        let frozen = extras
        let result = await Task.detached(priority: .userInitiated) { () -> (UIImage, CIImage?)? in
            let cropped = Darkroom.shared.crop(base, to: frozen.aspect)
            var mask = known
            if frozen.aperture != nil, mask == nil { mask = Darkroom.shared.people(in: cropped) }
            let out = Darkroom.shared.finish(cropped, look: look, extras: frozen, at: date, info: info, people: mask)
            guard let cg = Darkroom.shared.context.createCGImage(out, from: out.extent) else { return nil }
            return (UIImage(cgImage: cg), mask)
        }.value
        guard let result, !Task.isCancelled else { return }
        preview = result.0
        if let mask = result.1 { people = (extras.aspect, mask) }
    }

    private func save() async {
        saving = true
        let ok = await camera.redevelop(shot, look: draft, extras: extras, model: model)
        saving = false
        if ok {
            Haptics.success()
            model.show("Saved, and on its way to the Mac.", ok: true)
            dismiss()
        } else {
            model.show("Pocket couldn't develop that shot again.", ok: false)
        }
    }
}

private extension PocketCameraLook.Shift {
    var isUnchanged: Bool { hue == 0 && saturation == 0 && luminance == 0 }
}

// MARK: Controls

/// A slider in Lightroom's manner: the name and the number above, the
/// track filled from its neutral point, drag anywhere to move it, double-tap to reset.
private struct EditSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral = 0.0
    var step = 1.0
    var track: [Color]?
    var format: (Double) -> String = { String(format: "%+.0f", $0) }
    @State private var start: Double?

    init(title: String, value: Binding<Double>, range: ClosedRange<Double>, neutral: Double = 0, step: Double = 1,
         track: [Color]? = nil, format: ((Double) -> String)? = nil) {
        self.title = title
        _value = value
        self.range = range
        self.neutral = neutral
        self.step = step
        self.track = track
        if let format { self.format = format } else if range.lowerBound >= 0 { self.format = { String(format: "%.0f", $0) } }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(K.sans(13, bold: value != neutral))
                    .foregroundStyle(value != neutral ? .white : .white.opacity(0.75))
                Spacer()
                Text(format(value)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(value != neutral ? Color.yellow : .white.opacity(0.5))
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let span = range.upperBound - range.lowerBound
                let x = CGFloat((value - range.lowerBound) / span) * width
                let zero = CGFloat((neutral - range.lowerBound) / span) * width
                ZStack(alignment: .leading) {
                    Group {
                        if let track {
                            Capsule().fill(LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing)).opacity(0.85)
                        } else {
                            Capsule().fill(.white.opacity(0.14))
                        }
                    }
                    .frame(height: 4)
                    if track == nil {
                        Capsule().fill(Color.yellow)
                            .frame(width: abs(x - zero), height: 4)
                            .offset(x: min(x, zero))
                    }
                    Circle().fill(.white)
                        .frame(width: 20, height: 20)
                        .shadow(color: .black.opacity(0.4), radius: 3)
                        .offset(x: x - 10)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let from = start ?? value
                        if start == nil { start = value }
                        var next = from + Double(drag.translation.width / width) * span
                        next = (next / step).rounded() * step
                        next = min(range.upperBound, max(range.lowerBound, next))
                        if (value - neutral) * (next - neutral) < 0 || (next == neutral && value != neutral) { Haptics.select() }
                        value = next
                    }
                    .onEnded { _ in start = nil })
                .onTapGesture(count: 2) { value = neutral; Haptics.select() }
            }
            .frame(height: 24)
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            let delta = span(range) / 20 * (direction == .increment ? 1 : -1)
            value = min(range.upperBound, max(range.lowerBound, ((value + delta) / step).rounded() * step))
        }
    }

    private func span(_ range: ClosedRange<Double>) -> Double { range.upperBound - range.lowerBound }
}

/// A tone curve to bend by hand: points 0…255 both ways, the ends stay at the edges.
private struct CurveEditor: View {
    @Binding var points: [PocketCameraLook.Point]
    let tint: Color
    @State private var dragging: Int?

    private var shown: [PocketCameraLook.Point] {
        points.count >= 2 ? points.sorted { $0.x < $1.x } : [.init(0, 0), .init(255, 255)]
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let curve = PocketCameraLook.spline(shown)
            Canvas { context, size in
                for i in 1...3 {
                    var grid = Path()
                    let x = size.width * CGFloat(i) / 4, y = size.height * CGFloat(i) / 4
                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)
                }
                var diagonal = Path()
                diagonal.move(to: CGPoint(x: 0, y: size.height)); diagonal.addLine(to: CGPoint(x: size.width, y: 0))
                context.stroke(diagonal, with: .color(.white.opacity(0.15)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                var line = Path()
                for step in 0...80 {
                    let x = Double(step) / 80
                    let point = CGPoint(x: size.width * x, y: size.height * (1 - curve(x)))
                    if step == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                context.stroke(line, with: .color(tint), lineWidth: 2)
            }
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, point in
                    Circle().fill(tint).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.black.opacity(0.5), lineWidth: 1))
                        .position(x: size.width * point.x / 255, y: size.height * (1 - point.y / 255))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in move(to: drag.location, in: size, starting: drag.startLocation) }
                .onEnded { _ in dragging = nil })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in remove(near: tap.location, in: size) })
        }
    }

    private func move(to location: CGPoint, in size: CGSize, starting: CGPoint) {
        var list = shown
        if dragging == nil {
            let near = list.indices.min { distance(list[$0], starting, size) < distance(list[$1], starting, size) }
            if let near, distance(list[near], starting, size) < 28 {
                dragging = near
            } else {
                let x = min(250, max(5, Double(starting.x / size.width) * 255))
                list.append(.init(x, Double(curveValue(at: x / 255)) * 255))
                list.sort { $0.x < $1.x }
                dragging = list.firstIndex { $0.x == x }
                Haptics.select()
            }
        }
        guard let index = dragging, list.indices.contains(index) else { return }
        var x = Double(location.x / size.width) * 255
        let y = min(255, max(0, Double(1 - location.y / size.height) * 255))
        if index == 0 { x = 0 } else if index == list.count - 1 { x = 255 } else {
            x = min(list[index + 1].x - 3, max(list[index - 1].x + 3, x))
        }
        list[index] = .init(x.rounded(), y.rounded())
        points = list
    }

    private func remove(near location: CGPoint, in size: CGSize) {
        var list = shown
        guard let near = list.indices.dropFirst().dropLast().min(by: { distance(list[$0], location, size) < distance(list[$1], location, size) }),
              distance(list[near], location, size) < 28 else { return }
        list.remove(at: near)
        points = list.count == 2 && list[0].y == 0 && list[1].y == 255 ? [] : list
        Haptics.select()
    }

    private func curveValue(at x: Double) -> Double { PocketCameraLook.spline(shown)(x) }

    private func distance(_ point: PocketCameraLook.Point, _ location: CGPoint, _ size: CGSize) -> CGFloat {
        hypot(size.width * point.x / 255 - location.x, size.height * (1 - point.y / 255) - location.y)
    }
}
