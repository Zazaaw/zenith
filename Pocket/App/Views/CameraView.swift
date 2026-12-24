// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AVKit
import CoreMotion
import PocketKit
import SwiftUI

/// Pocket Camera, photos only and always dark, laid out like the iPhone's
/// own: quick controls along the top, the viewfinder with rounded corners,
/// the shutter between macro and the ⋯ panel, then the last shot, the modes
/// (Portrait, Photo) and the flip. Looks live in their own panel; a swipe
/// across the viewfinder steps through them. Every shot lands on the Mac.
struct CameraView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var addingLook = false
    @State private var settings = false
    @State private var showingLooks = false
    @State private var showingOptions = false
    /// The ruler under the picture: exposure, or portrait's f-number.
    @State private var ruler: Ruler?
    /// Which way the finger on the viewfinder is going: across changes the look, up and down the exposure.
    @State private var dragAxis: Axis?
    @State private var dragStartBias: Float = 0
    /// The look's name, big for a moment after it changes.
    @State private var lookToast = false
    @State private var showingGallery = false
    /// The last shot reached the Mac (true) or couldn't (false), for a moment.
    @State private var landedBadge: Bool?
    /// Held on the viewfinder: the picture without the look, to compare.
    @GestureState private var comparing = false
    private var camera: CameraModel { CameraModel.shared }

    enum Ruler { case exposure, aperture, iso, shutter, white, focus }

    var body: some View {
        let camera = camera
        VStack(spacing: 0) {
            top(camera)
            picture(camera)
                .padding(.horizontal, 4)
            framingLine(camera)
            Spacer(minLength: 6)
            shutterRow(camera)
            Spacer(minLength: 6)
            modeRow(camera)
                .padding(.bottom, 6)
        }
        .background(Color.black.ignoresSafeArea())
        // The volume buttons take the photo, as in the iPhone's camera.
        .background(VolumeShutter { if camera.status == .running, !showingGallery { camera.shutter(model) } })
        .environment(\.colorScheme, .dark)
        .statusBarHidden(false)
        .fullScreenCover(isPresented: $showingGallery) { GalleryView().environment(model) }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .onChange(of: phase) { _, phase in
            if phase == .active { camera.start() } else if phase == .background { camera.stop() }
        }
        .onChange(of: camera.lookID) { _, _ in
            lookToast = true
        }
        .task(id: camera.lookID) {
            try? await Task.sleep(for: .seconds(1.1))
            withAnimation(.easeOut(duration: 0.35)) { lookToast = false }
        }
        .onChange(of: camera.mode) { _, mode in
            if mode != .portrait, ruler == .aperture { ruler = nil }
        }
        .sheet(isPresented: $showingLooks) {
            LooksPanel(addLook: { showingLooks = false; addingLook = true })
                .presentationDetents([.height(400), .large])
                .presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(34)
                .presentationBackgroundInteraction(.enabled(upThrough: .height(400)))
        }
        .sheet(isPresented: $showingOptions) {
            OptionsPanel(openSettings: { showingOptions = false; settings = true })
                .presentationDetents([.height(560)])
                .presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(34)
        }
        .sheet(isPresented: $addingLook) { AddLookSheet().environment(model) }
        .sheet(isPresented: $settings) { CameraSettingsSheet() }
    }

    // MARK: Top

    private func top(_ camera: CameraModel) -> some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                    .frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Close the camera")
            Spacer()
            Button {
                camera.flash.toggle()
                Haptics.select()
            } label: {
                Image(systemName: camera.flash ? "bolt.fill" : "bolt.slash.fill").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(camera.flash ? Color.yellow : .white).frame(width: 36, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .opacity(camera.flashAvailable ? 1 : 0.3)
            .disabled(!camera.flashAvailable)
            .accessibilityLabel(camera.flash ? "Flash on" : "Flash off")
            Spacer()
            Button { camera.frame(model) } label: {
                Image(systemName: Self.framingSymbol(camera.framing)).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(camera.framing == nil ? Color.white : Color.yellow)
                    .frame(width: 36, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(camera.status != .running)
            .accessibilityLabel(camera.framing == nil ? "Find the best frame" : "Frame again")
            Spacer()
            Button { showingLooks = true; Haptics.select() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.down.right.fill").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.yellow)
                    // A long preset's name shrinks a little, then loses its middle, so its end still shows.
                    Text(camera.look.name).font(K.sans(14, bold: true)).lineLimit(1)
                        .minimumScaleFactor(0.75).truncationMode(.middle)
                        .contentTransition(.opacity)
                        .animation(Motion.spring, value: camera.lookID)
                }
                .padding(.horizontal, 12).frame(height: 32)
                .background(.white.opacity(0.12), in: Capsule())
                .frame(maxWidth: 170)
            }
            .accessibilityLabel("Looks, \(camera.look.name)")
            Spacer()
            Button {
                withAnimation(Motion.spring) { ruler = ruler == .exposure ? nil : .exposure }
                Haptics.select()
            } label: {
                VStack(spacing: 0) {
                    Text(String(format: "%.1f", abs(camera.bias)))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                    Text("EV").font(.system(size: 8, weight: .heavy))
                }
                .foregroundStyle(camera.bias != 0 || ruler == .exposure ? Color.yellow : .white)
                .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Exposure \(String(format: "%+.1f", camera.bias))")
            Spacer()
            Button { camera.setAspect(camera.aspect.next) } label: {
                Text(camera.aspect.rawValue).font(.system(size: 11, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 6).frame(height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 1.4))
                    .frame(width: 40, height: 36)
            }
            .accessibilityLabel("Shape \(camera.aspect.rawValue)")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    // MARK: The picture

    private func picture(_ camera: CameraModel) -> some View {
        ZStack {
            Color(white: 0.04)
            switch camera.status {
            case .denied:
                note("Pocket can't see through the camera.", action: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            case .unavailable:
                note("This iPhone has no camera Pocket can use.", action: nil, perform: {})
            default:
                CameraPreview(engine: camera.engine, look: comparing ? .natural : camera.look,
                              grain: camera.extras.grain && !comparing,
                              aperture: camera.mode == .portrait ? camera.aperture : nil,
                              strength: camera.strength,
                              peaking: camera.pro && camera.manual.lens != nil,
                              leak: camera.extras.leak && !comparing, dust: camera.extras.dust && !comparing)
                    .overlay { touches(camera) }
                    .overlay { if camera.grid { GridGuide() } }
                    .overlay {
                        if case .found = camera.framing, !comparing, camera.countdown == nil {
                            FrameGuide(box: camera.guide, ready: camera.ready).transition(.opacity)
                        }
                    }
                    .overlay { FocusMark(point: camera.focusPoint, count: camera.focusCount, bias: camera.bias) }
                    .overlay { frameGuide(camera.extras.frame) }
                    .overlay(alignment: .bottomTrailing) { dateStamp(camera) }
                    .overlay { Color.black.opacity(0).modifier(Blink(count: camera.blink)) }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .aspectRatio(camera.aspect.upright, contentMode: .fit)
                    .animation(Motion.spring, value: camera.aspect)
            }
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .top) { topBadges(camera) }
        .overlay(alignment: .topLeading) {
            if camera.showHistogram, !camera.histogram.isEmpty {
                Histogram(values: camera.histogram)
                    .frame(width: 84, height: 40)
                    .padding(8)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .overlay { centre(camera) }
        .overlay(alignment: .bottom) { bottomControls(camera) }
        .overlay(alignment: .top) {
            if let framing = camera.framing, FramingChip.shows(framing) {
                FramingChip(framing: framing, ready: camera.ready, current: camera.look.name,
                            use: camera.useSuggestion, close: camera.endFraming)
                    .padding(.horizontal, 10)
                    // Under the portrait, macro and timer badges.
                    .padding(.top, 44)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: camera.framing)
        .animation(Motion.spring, value: camera.ready)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Viewfinder, \(camera.look.name)")
    }

    /// Tap to focus there; slide up or down for exposure; swipe across for the next look.
    private func touches(_ camera: CameraModel) -> some View {
        GeometryReader { geometry in
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        if dragAxis == nil {
                            dragAxis = abs(value.translation.width) > abs(value.translation.height) ? .horizontal : .vertical
                            dragStartBias = camera.bias
                        }
                        if dragAxis == .vertical {
                            camera.setBias(dragStartBias - Float(value.translation.height / (geometry.size.height * 0.45) * 2))
                        }
                    }
                    .onEnded { value in
                        if dragAxis == .horizontal, abs(value.translation.width) > 30 {
                            camera.step(value.translation.width < 0 ? 1 : -1)
                        }
                        dragAxis = nil
                    })
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .updating($comparing) { value, state, _ in
                        if case .second(true, _) = value { state = true }
                    })
                .simultaneousGesture(SpatialTapGesture().onEnded { value in
                    guard geometry.size.width > 0, geometry.size.height > 0 else { return }
                    if ruler != nil { withAnimation(Motion.spring) { ruler = nil } }
                    camera.focus(at: CGPoint(x: value.location.x / geometry.size.width, y: value.location.y / geometry.size.height))
                })
        }
        .accessibilityHidden(true)
    }

    /// Portrait's label, macro, the timer: small and yellow along the top, as the iPhone does.
    private func topBadges(_ camera: CameraModel) -> some View {
        HStack(spacing: 8) {
            if comparing {
                badge("ORIGINAL", symbol: "eye")
            } else if let landedBadge {
                badge(landedBadge ? "ON YOUR MAC" : "NOT SENT", symbol: landedBadge ? "checkmark" : "exclamationmark.triangle.fill")
            }
            if camera.mode == .portrait {
                badge("PORTRAIT", symbol: "person.crop.circle")
            }
            if camera.macro {
                badge("MACRO", symbol: "camera.macro")
            }
            if camera.timer > 0 {
                badge("\(camera.timer)S", symbol: "timer")
            }
        }
        .padding(.top, 12)
        .animation(Motion.spring, value: camera.mode)
        .animation(Motion.spring, value: camera.macro)
        .animation(Motion.spring, value: camera.timer)
        .animation(Motion.spring, value: comparing)
        .animation(Motion.spring, value: landedBadge)
        .allowsHitTesting(false)
        .onChange(of: landed(camera)?.ok) { _, ok in
            if let ok { landedBadge = ok }
        }
        .task(id: landedBadge) {
            guard landedBadge != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            landedBadge = nil
        }
    }

    /// The last shot's trip to the Mac, for a few seconds after it ends.
    private func landed(_ camera: CameraModel) -> (ok: Bool, at: Date)? {
        guard let name = camera.landing,
              let transfer = FilesStore.shared.transfers.first(where: { $0.name == name && $0.direction == .toMac }) else { return nil }
        switch transfer.phase {
        case .done: return (true, .now)
        case .failed: return (false, .now)
        default: return nil
        }
    }

    private func badge(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            Text(title).font(.system(size: 10, weight: .heavy)).tracking(0.6)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.yellow, in: Capsule())
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    /// The countdown, or the look's name for a moment after it changes.
    @ViewBuilder
    private func centre(_ camera: CameraModel) -> some View {
        if case .holding(let left) = camera.framing {
            Text("\(left)")
                .font(.system(size: 84, weight: .thin, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 12)
                .contentTransition(.numericText(countsDown: true))
                .animation(Motion.spring, value: left)
                .allowsHitTesting(false)
        } else if let left = camera.countdown {
            Text("\(left)")
                .font(.system(size: 120, weight: .thin, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 12)
                .contentTransition(.numericText(countsDown: true))
                .animation(Motion.spring, value: left)
                .allowsHitTesting(false)
        } else if lookToast {
            Text(camera.look.name)
                .font(K.sans(26, bold: true))
                .foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(.black.opacity(0.35), in: Capsule())
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .allowsHitTesting(false)
        }
    }

    /// Along the bottom of the picture: a ruler when one is open, the f-number in portrait, then zoom.
    private func bottomControls(_ camera: CameraModel) -> some View {
        VStack(spacing: 10) {
            switch ruler {
            case .exposure:
                CameraRuler(value: Double(camera.bias), range: -2...2, step: 0.1, label: { String(format: "%+.1f", $0) }) {
                    camera.setBias(Float($0))
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            case .aperture:
                CameraRuler(value: camera.aperture, range: 1.4...16, step: nil, label: { "ƒ" + Self.fNumber($0) },
                            stops: [1.4, 2, 2.8, 4, 5.6, 8, 11, 16]) { camera.setAperture($0) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            case .iso, .shutter, .white, .focus:
                proRuler(camera)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            case nil:
                EmptyView()
            }
            if camera.pro { proChips(camera).transition(.opacity) }
            HStack(spacing: 10) {
                if camera.mode == .portrait {
                    Button {
                        withAnimation(Motion.spring) { ruler = ruler == .aperture ? nil : .aperture }
                        Haptics.select()
                    } label: {
                        Text("ƒ " + Self.fNumber(camera.aperture))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(ruler == .aperture ? Color.black : .yellow)
                            .frame(width: 44, height: 34)
                            .background(ruler == .aperture ? Color.yellow : .black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("Depth, f \(Self.fNumber(camera.aperture))")
                }
                zoomChips(camera)
            }
        }
        .padding(.bottom, 12)
        .animation(Motion.spring, value: ruler)
    }

    // MARK: Pro

    static let isoStops: [Double] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250,
                                     1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800]
    static let shutterStops: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500, 400, 320,
                                         250, 200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4, 3, 2.5, 2,
                                         1.6, 1.3, 1].map { 1 / $0 }

    static func shutterText(_ seconds: Double) -> String {
        seconds >= 1 ? String(format: "%.0fs", seconds) : "1/\(Int((1 / seconds).rounded()))"
    }

    /// ISO, shutter, white balance and focus: each says AUTO until it's set by hand.
    private func proChips(_ camera: CameraModel) -> some View {
        HStack(spacing: 6) {
            proChip("ISO", camera.manual.iso.map { "\(Int($0))" }, ruler: .iso, enabled: camera.isoRange != nil)
            proChip("S", camera.manual.shutter.map(Self.shutterText), ruler: .shutter, enabled: camera.shutterRange != nil)
            proChip("WB", camera.manual.kelvin.map { "\(Int($0))K" }, ruler: .white, enabled: camera.manualWhiteAvailable)
            proChip("MF", camera.manual.lens.map { "\(Int(($0 * 100).rounded()))" }, ruler: .focus, enabled: camera.manualFocusAvailable)
        }
    }

    private func proChip(_ title: String, _ value: String?, ruler which: Ruler, enabled: Bool) -> some View {
        let open = ruler == which
        return Button {
            withAnimation(Motion.spring) { ruler = open ? nil : which }
            Haptics.select()
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 9, weight: .heavy)).opacity(0.7)
                Text(value ?? "AUTO").font(.system(size: 11, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(open ? Color.black : value != nil ? .yellow : .white)
            .padding(.horizontal, 9).frame(height: 28)
            .background(open ? Color.yellow : .black.opacity(0.5), in: Capsule())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel("\(title) \(value ?? "auto")")
    }

    @ViewBuilder
    private func proRuler(_ camera: CameraModel) -> some View {
        VStack(spacing: 6) {
            switch ruler {
            case .iso:
                let range = camera.isoRange ?? 50...3200
                let stops = Self.isoStops.filter { range.contains(Float($0)) }
                CameraRuler(value: Double(camera.manual.iso ?? 100), range: 0...1, step: nil, label: { "ISO \(Int($0))" },
                            stops: stops) { value in camera.setManual { $0.iso = Float(value) } }
            case .shutter:
                let range = camera.shutterRange ?? (1.0 / 8000)...1
                let stops = Self.shutterStops.filter { range.contains($0) }
                CameraRuler(value: camera.manual.shutter ?? 1.0 / 125, range: 0...1, step: nil, label: Self.shutterText,
                            stops: stops) { value in camera.setManual { $0.shutter = value } }
            case .white:
                CameraRuler(value: Double(camera.manual.kelvin ?? 5500), range: 2500...8000, step: 100, label: { "\(Int($0))K" }) { value in
                    camera.setManual { $0.kelvin = Float(value) }
                }
            case .focus:
                CameraRuler(value: Double(camera.manual.lens ?? 0.5), range: 0...1, step: 0.02,
                            label: { "Focus \(Int(($0 * 100).rounded())) · near ← → far" }) { value in
                    camera.setManual { $0.lens = Float(value) }
                }
            default:
                EmptyView()
            }
            Button {
                camera.setManual { manual in
                    switch ruler {
                    case .iso: manual.iso = nil
                    case .shutter: manual.shutter = nil
                    case .white: manual.kelvin = nil
                    case .focus: manual.lens = nil
                    default: break
                    }
                }
                Haptics.select()
            } label: {
                Text("AUTO").font(.system(size: 10, weight: .heavy)).tracking(0.8)
                    .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 24)
                    .background(.black.opacity(0.5), in: Capsule())
            }
        }
    }

    static func fNumber(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    @ViewBuilder
    private func dateStamp(_ camera: CameraModel) -> some View {
        if camera.extras.date {
            Text(Darkroom.stampText(Date()))
                .font(.system(size: 17, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(Darkroom.stampColour))
                .shadow(color: Color(Darkroom.stampColour).opacity(0.8), radius: 5)
                .padding(.trailing, 16).padding(.bottom, camera.extras.frame ? 70 : 64)
                .allowsHitTesting(false)
        }
    }

    private func frameGuide(_ on: Bool) -> some View {
        GeometryReader { geometry in
            let side = geometry.size.width * 0.045, bottom = geometry.size.width * 0.16
            Path { path in
                path.addRect(CGRect(origin: .zero, size: geometry.size))
                path.addRect(CGRect(x: side, y: side, width: geometry.size.width - side * 2,
                                    height: geometry.size.height - side - bottom))
            }
            .fill(Color(red: 0.97, green: 0.96, blue: 0.94).opacity(on ? 0.92 : 0), style: FillStyle(eoFill: true))
            .animation(Motion.spring, value: on)
        }
        .allowsHitTesting(false)
    }

    private func zoomChips(_ camera: CameraModel) -> some View {
        HStack(spacing: 4) {
            let current = camera.zooms.last { $0 <= camera.zoom + 0.01 } ?? camera.zooms.first
            ForEach(camera.zooms, id: \.self) { zoom in
                let on = zoom == current && !camera.macro
                Button { camera.setZoom(zoom) } label: {
                    Text(Self.zoomLabel(on ? camera.zoom : zoom, on: on))
                        .font(.system(size: on ? 13 : 11, weight: .bold, design: .rounded))
                        .foregroundStyle(on ? Color.yellow : .white)
                        .frame(width: on ? 38 : 30, height: on ? 38 : 30)
                        .background(.black.opacity(on ? 0.6 : 0.35), in: Circle())
                }
                .accessibilityLabel("\(Self.zoomLabel(zoom, on: true)) zoom")
            }
        }
        .padding(4)
        .background(.black.opacity(0.25), in: Capsule())
        .animation(Motion.spring, value: camera.zoom)
        .opacity(camera.zooms.count > 1 ? 1 : 0)
    }

    static func zoomLabel(_ zoom: CGFloat, on: Bool) -> String {
        let text: String
        if zoom == zoom.rounded() {
            text = String(Int(zoom))
        } else if zoom < 1 {
            text = "." + String(Int((zoom * 10).rounded()))
        } else {
            text = String(format: "%.1f", Double(zoom))
        }
        return on ? text + "×" : text
    }

    private func note(_ line: String, action: String?, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "camera").font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            Text(line).font(K.sans(16, bold: true)).foregroundStyle(.white).multilineTextAlignment(.center)
            if let action {
                Button(action, action: perform).font(K.sans(14, bold: true)).foregroundStyle(.black)
                    .padding(.horizontal, 18).padding(.vertical, 10).background(.white, in: Capsule())
            }
        }
        .padding(30)
    }

    // MARK: Framing

    static func framingSymbol(_ framing: CameraModel.Framing?) -> String {
        switch framing {
        case nil, .failed?: "sparkles"
        case .holding?, .asking?: "xmark"
        case .found?: "arrow.clockwise"
        }
    }

    /// Under the viewfinder: hold still, looking, then the one thing to do.
    private func framingLine(_ camera: CameraModel) -> some View {
        let text: String = switch camera.framing {
        case .holding?: "Hold still…"
        case .asking?: "Finding your shot…"
        case .found(let answer)?: answer.line ?? (answer.crop == nil ? "It's already the shot." : "Bring the box to the middle.")
        case .failed?, nil: ""
        }
        return Text(text)
            .font(K.sans(12, bold: camera.framing == .asking))
            .foregroundStyle(camera.framing == .asking ? Color.yellow : .white.opacity(0.8))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 20)
            .frame(height: 22)
            .contentTransition(.opacity)
            .animation(Motion.spring, value: text)
    }

    // MARK: Shutter

    private func shutterRow(_ camera: CameraModel) -> some View {
        HStack {
            round(camera.macro ? "camera.macro.circle.fill" : "camera.macro", on: camera.macro, size: 50) {
                camera.setMacro(!camera.macro)
            }
            .opacity(camera.macroAvailable && !camera.front ? 1 : 0)
            .disabled(!camera.macroAvailable || camera.front)
            .accessibilityLabel(camera.macro ? "Macro on" : "Macro off")
            .frame(maxWidth: .infinity)

            Button { camera.shutter(model) } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 80, height: 80)
                    if camera.countdown != nil {
                        RoundedRectangle(cornerRadius: 8).fill(Color.red).frame(width: 30, height: 30)
                    } else {
                        Circle().fill(.white).frame(width: 66, height: 66)
                    }
                }
                .animation(Motion.spring, value: camera.countdown == nil)
            }
            .buttonStyle(PressStyle())
            .disabled(camera.status != .running)
            .accessibilityLabel(camera.countdown != nil ? "Stop the timer" : "Take a photo")

            round("ellipsis", on: false, size: 50) {
                showingOptions = true
            }
            .accessibilityLabel("Camera options")
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
    }

    private func round(_ symbol: String, on: Bool, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            action()
            Haptics.select()
        } label: {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .foregroundStyle(on ? Color.yellow : .white)
                .frame(width: size, height: size)
                .background(.white.opacity(0.1), in: Circle())
                .contentTransition(.symbolEffect(.replace))
        }
    }

    // MARK: Modes

    private func modeRow(_ camera: CameraModel) -> some View {
        HStack {
            Button { showingGallery = true } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.08))
                    if let last = camera.lastShot {
                        // Each new shot flies down into the corner.
                        Image(uiImage: last).resizable().scaledToFill()
                            .frame(width: 50, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .id(camera.shotCount)
                            .transition(.asymmetric(insertion: .offset(x: 110, y: -330).combined(with: .scale(scale: 4)),
                                                    removal: .opacity))
                    } else {
                        Image(systemName: "photo.stack").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    }
                    if camera.developing > 0 {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.35))
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: 50, height: 50)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .animation(.spring(response: 0.55, dampingFraction: 0.8), value: camera.shotCount)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(camera.developing > 0 ? "Developing" : "Gallery")
            .frame(maxWidth: .infinity)

            HStack(spacing: 2) {
                ForEach(CameraModel.Mode.allCases, id: \.self) { mode in
                    let on = camera.mode == mode
                    Button { withAnimation(Motion.spring) { camera.setMode(mode) } } label: {
                        Text(mode == .portrait ? "PORTRAIT" : "PHOTO")
                            .font(.system(size: 13, weight: .semibold)).tracking(1)
                            .foregroundStyle(on ? Color.yellow : .white.opacity(0.75))
                            .padding(.horizontal, 14).frame(height: 38)
                            .background { if on { Capsule().fill(.white.opacity(0.14)) } }
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(.white.opacity(0.07), in: Capsule())
            .fixedSize()
            .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                withAnimation(Motion.spring) { camera.setMode(value.translation.width < 0 ? .photo : .portrait) }
            })

            round("arrow.triangle.2.circlepath", on: false, size: 50) { camera.flip() }
                .opacity(camera.frontAvailable ? 1 : 0.3)
                .disabled(!camera.frontAvailable)
                .accessibilityLabel(camera.front ? "Use the back camera" : "Use the front camera")
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
    }
}

// MARK: Panels

/// Every look, live, four to a row: tap to use one, hold and drag to reorder
/// (the first is the one the camera opens with), or add one from Lightroom.
private struct LooksPanel: View {
    let addLook: () -> Void
    private var camera: CameraModel { CameraModel.shared }

    var body: some View {
        let camera = camera
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Looks").font(K.sans(20, bold: true))
                    Text("Hold & drag to reorder · first one opens")
                        .font(K.mono(10)).foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer()
                Button(action: addLook) {
                    Label("Add", systemImage: "plus").font(K.sans(13, bold: true)).foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 32).background(.white, in: Capsule())
                }
                .accessibilityLabel("Add a Lightroom look")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("STRENGTH").font(.system(size: 10, weight: .heavy)).tracking(1).foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    if camera.strength != 1 {
                        Button("Reset") { camera.setStrength(1) }.font(K.sans(11, bold: true)).foregroundStyle(Color.yellow)
                    }
                }
                CameraRuler(value: camera.strength * 100, range: 0...200, step: 5, label: { "\(camera.look.name) · \(Int($0))%" }) {
                    camera.setStrength($0 / 100)
                }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 16) {
                    ForEach(camera.looks) { look in
                        LookChip(look: look, engine: camera.engine, strength: camera.strengths[look.id] ?? 1,
                                 on: look.id == camera.lookID) {
                            camera.choose(look)
                        }
                        .draggable(look.id) {
                            Text(look.name).font(K.sans(13, bold: true)).foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 8).background(.black, in: Capsule())
                        }
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first else { return false }
                            withAnimation(Motion.spring) { camera.move(id, to: look.id) }
                            return true
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// The ⋯ panel: every switch the iPhone keeps there, as round buttons.
private struct OptionsPanel: View {
    let openSettings: () -> Void
    private var camera: CameraModel { CameraModel.shared }

    var body: some View {
        let camera = camera
        VStack(spacing: 20) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 18) {
                option("FLASH", camera.flash ? "bolt.fill" : "bolt.slash.fill", on: camera.flash, enabled: camera.flashAvailable) {
                    camera.flash.toggle()
                }
                option(camera.timer == 0 ? "TIMER" : "\(camera.timer)S", camera.timer == 0 ? "timer" : "timer.circle.fill",
                       on: camera.timer > 0) {
                    camera.setTimer(camera.timer == 0 ? 3 : camera.timer == 3 ? 10 : 0)
                }
                option(camera.aspect.rawValue, "aspectratio", on: camera.aspect != .standard) {
                    camera.setAspect(camera.aspect.next)
                }
                option("GRID", "grid", on: camera.grid) { camera.setGrid(!camera.grid) }
                option("GRAIN", "circle.dotted", on: camera.extras.grain) { camera.setExtras { $0.grain.toggle() } }
                option("DATE", "calendar", on: camera.extras.date) { camera.setExtras { $0.date.toggle() } }
                option("FRAME", "square.dashed", on: camera.extras.frame) { camera.setExtras { $0.frame.toggle() } }
                option("RAW", camera.raw ? "r.square.fill" : "r.square", on: camera.raw, enabled: camera.rawAvailable) {
                    camera.setRaw(!camera.raw)
                }
                option("PRO", "dial.medium", on: camera.pro) { camera.setPro(!camera.pro) }
                option("LEAK", "sun.haze.fill", on: camera.extras.leak) { camera.setExtras { $0.leak.toggle() } }
                option("DUST", "aqi.low", on: camera.extras.dust) { camera.setExtras { $0.dust.toggle() } }
                option("INFO", "text.below.photo", on: camera.extras.info) { camera.setExtras { $0.info.toggle() } }
                option("HISTO", "chart.bar.xaxis", on: camera.showHistogram) { camera.setHistogram(!camera.showHistogram) }
                option("PHOTOS", camera.keepInPhotos ? "photo.on.rectangle.angled" : "photo", on: camera.keepInPhotos) {
                    camera.setKeepInPhotos(!camera.keepInPhotos)
                }
                option("LOOKS", "slider.horizontal.3", on: false, action: openSettings)
            }
            Text("Every shot lands on the Mac in Pictures › Pocket Camera")
                .font(K.mono(10)).foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 18)
        .padding(.top, 34)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func option(_ title: String, _ symbol: String, on: Bool, enabled: Bool = true,
                        action: @escaping () -> Void) -> some View {
        Button {
            action()
            Haptics.select()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(on ? Color.yellow : .white)
                    .frame(width: 62, height: 62)
                    .background(.white.opacity(on ? 0.18 : 0.09), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(.system(size: 10, weight: .semibold)).tracking(0.8)
                    .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// A ruler that slides under the finger: exposure in tenths of a stop, or
/// f-numbers; the value under the yellow mark is the one in use.
private struct CameraRuler: View {
    let value: Double
    let range: ClosedRange<Double>
    /// Even steps, or nil to walk `stops` instead.
    let step: Double?
    let label: (Double) -> String
    var stops: [Double] = []
    let change: (Double) -> Void
    @State private var start: Double?

    private var marks: [Double] {
        if let step { return Array(stride(from: range.lowerBound, through: range.upperBound + step / 2, by: step)) }
        return stops
    }
    private let spacing: CGFloat = 9

    private func index(of value: Double) -> Double {
        let marks = self.marks
        guard let nearest = marks.indices.min(by: { abs(marks[$0] - value) < abs(marks[$1] - value) }) else { return 0 }
        return Double(nearest)
    }

    var body: some View {
        let marks = self.marks
        let current = index(of: value)
        let tickGap = step == nil ? spacing * 4 : spacing
        VStack(spacing: 6) {
            Text(label(value)).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Color.yellow)
            // The ticks hang in an overlay, so however many there are they never widen what holds them.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .overlay {
                    ZStack {
                        HStack(spacing: tickGap - 1.5) {
                            ForEach(marks.indices, id: \.self) { i in
                                let major = step == nil || i % 5 == 0
                                Capsule().fill(.white.opacity(major ? 0.9 : 0.45)).frame(width: 1.5, height: major ? 16 : 9)
                            }
                        }
                        .fixedSize()
                        .offset(x: (Double(marks.count - 1) / 2 - current) * tickGap)
                        .animation(.interactiveSpring, value: current)
                        Capsule().fill(Color.yellow).frame(width: 2.5, height: 24)
                    }
                }
                .clipped()
            .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
        }
        .padding(.vertical, 8)
        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let from = start ?? current
                if start == nil { start = current }
                let moved = (from - drag.translation.width / tickGap).rounded()
                let i = Int(min(Double(marks.count - 1), max(0, moved)))
                change(marks[i])
            }
            .onEnded { _ in start = nil })
        .accessibilityElement()
        .accessibilityLabel(label(value))
        .accessibilityAdjustableAction { direction in
            let i = Int(current) + (direction == .increment ? 1 : -1)
            if marks.indices.contains(i) { change(marks[i]) }
        }
    }
}

/// One look: the live view through it, its name, LR when it came from Lightroom.
private struct LookChip: View {
    let look: PocketCameraLook
    let engine: CameraEngine
    var strength = 1.0
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    // A clear square sets the size; the live view only fills it (a Metal view would ask for more).
                    Color.white.opacity(0.08)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            CameraPreview(engine: engine, look: look, grain: false, framesPerSecond: 20, strength: strength)
                                .allowsHitTesting(false)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    if look.origin == .lightroom {
                        Text("LR").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                            .padding(5)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.yellow, lineWidth: on ? 2.5 : 0)
                }
                Text(look.name).font(K.sans(11, bold: on)).foregroundStyle(on ? .yellow : .white.opacity(0.7))
                    .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity)
            }
        }
        .accessibilityLabel(look.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A quick black blink each time `count` changes.
private struct Blink: ViewModifier {
    let count: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        Color.black.opacity(shown ? 0.85 : 0)
            .allowsHitTesting(false)
            .onChange(of: count) { _, _ in
                shown = true
                withAnimation(.easeOut(duration: 0.25)) { shown = false }
            }
    }
}

/// Thirds, and a level across the middle that turns yellow when the phone is straight.
private struct GridGuide: View {
    @State private var level = Level()

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            Path { path in
                for i in 1...2 {
                    path.move(to: CGPoint(x: w * CGFloat(i) / 3, y: 0)); path.addLine(to: CGPoint(x: w * CGFloat(i) / 3, y: h))
                    path.move(to: CGPoint(x: 0, y: h * CGFloat(i) / 3)); path.addLine(to: CGPoint(x: w, y: h * CGFloat(i) / 3))
                }
            }
            .stroke(.white.opacity(0.35), lineWidth: 0.6)
            if let tilt = level.tilt {
                let straight = abs(tilt) < 1
                HStack(spacing: 0) {
                    Rectangle().frame(width: 34, height: 1.4)
                    Spacer().frame(width: 30)
                    Rectangle().frame(width: 34, height: 1.4)
                }
                .foregroundStyle(straight ? Color.yellow : .white.opacity(0.85))
                .rotationEffect(.degrees(straight ? 0 : -tilt))
                .position(x: w / 2, y: h / 2)
                .animation(.easeOut(duration: 0.12), value: tilt)
                .sensoryFeedback(.selection, trigger: straight) { _, now in now }
            }
        }
        .allowsHitTesting(false)
        .onAppear { level.start() }
        .onDisappear { level.stop() }
    }
}

/// How far the phone leans from straight (upright or on its side), in
/// degrees; nil while it points at the floor or the sky.
@MainActor
@Observable
private final class Level {
    private(set) var tilt: Double?
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            MainActor.assumeIsolated {
                guard abs(gravity.z) < 0.85 else { self?.tilt = nil; return }
                let roll = atan2(gravity.x, -gravity.y) * 180 / .pi
                let off = roll - (roll / 90).rounded() * 90
                self?.tilt = (off * 10).rounded() / 10
            }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

/// Where focus was put: a square that dims after a moment, with the sun and the bias beside it.
private struct FocusMark: View {
    let point: CGPoint?
    let count: Int
    let bias: Float
    @State private var dim = false

    var body: some View {
        GeometryReader { geometry in
            if let point {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Color.yellow, lineWidth: 1.2).frame(width: 72, height: 72)
                    VStack(spacing: 3) {
                        Image(systemName: "sun.max.fill").font(.system(size: 13, weight: .bold))
                        if bias != 0 { Text(String(format: "%+.1f", bias)).font(.system(size: 9, weight: .bold, design: .monospaced)) }
                    }
                    .foregroundStyle(Color.yellow)
                    .frame(width: 26)
                }
                .offset(x: 16)
                .position(x: point.x * geometry.size.width, y: point.y * geometry.size.height)
                .opacity(dim ? 0.45 : 1)
                .transition(.scale(scale: 1.25).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: count)
        .task(id: "\(count) \(bias)") {
            dim = false
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.4)) { dim = true }
        }
    }
}

/// Brightness, step by step, as a soft white hill.
private struct Histogram: View {
    let values: [Float]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            for (i, value) in values.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(values.count - 1)
                path.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(min(1, value)))))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(.white.opacity(0.75)))
        }
        .animation(.easeOut(duration: 0.2), value: values)
    }
}

/// Takes the photo when a volume button (or the Camera Control) is pressed, while the camera is on screen.
private struct VolumeShutter: UIViewRepresentable {
    let action: @MainActor () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = true
        let interaction = AVCaptureEventInteraction { event in
            if event.phase == .ended { context.coordinator.action() }
        }
        view.addInteraction(interaction)
        context.coordinator.action = action
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.action = action }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var action: @MainActor () -> Void = {}
    }
}

// MARK: - Framing

/// The framing guide on the viewfinder: GPT's best picture as a box pinned
/// to the scene, a line from the cross in the middle to its centre. Bring
/// the box to the middle and the camera zooms in on it; green once it's
/// the whole viewfinder.
struct FrameGuide: View {
    let box: CGRect?
    let ready: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let tint = ready ? Color.green : Color.yellow
            ZStack {
                if let box, !ready {
                    let rect = CGRect(x: box.minX * size.width, y: box.minY * size.height,
                                      width: box.width * size.width, height: box.height * size.height)
                    let guide = PocketFraming.guide(box)
                    if !guide.centred {
                        // To the box's centre, or the edge it lies past.
                        let target = CGPoint(x: min(max(rect.midX, 8), size.width - 8), y: min(max(rect.midY, 8), size.height - 8))
                        Path { path in
                            path.move(to: centre)
                            path.addLine(to: target)
                        }
                        .stroke(tint.opacity(0.85), lineWidth: 1.5)
                        Circle().fill(tint).frame(width: 7, height: 7).position(target)
                    }
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(tint, lineWidth: 2.5)
                        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
                        .position(x: rect.midX, y: rect.midY)
                        .shadow(color: .black.opacity(0.35), radius: 3)
                }
                if ready {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(tint.opacity(0.9), lineWidth: 3)
                        .transition(.opacity)
                }
                // The middle of the viewfinder, where the box goes.
                Image(systemName: "plus").font(.system(size: 22, weight: .light))
                    .foregroundStyle(ready || box.map { PocketFraming.guide($0).centred } == true ? tint : .white.opacity(0.85))
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .position(centre)
            }
        }
        .animation(Motion.spring, value: ready)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The frame GPT found

/// Along the top of the viewfinder while framing: what the picture is of,
/// Ready once it's lined up, the look and exposure GPT picked to take, and
/// a way out. A problem says itself here too.
struct FramingChip: View {
    let framing: CameraModel.Framing
    let ready: Bool
    /// The look in use, so GPT picking the same one offers nothing.
    let current: String
    let use: () -> Void
    let close: () -> Void

    static func shows(_ framing: CameraModel.Framing) -> Bool {
        switch framing {
        case .found, .failed: true
        case .holding, .asking: false
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            switch framing {
            case .found(let answer):
                Text(answer.subject ?? "your shot").font(K.sans(13, bold: true)).lineLimit(1)
                if ready {
                    Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 14)
                    Text("Ready").font(K.sans(13, bold: true)).foregroundStyle(Color.yellow)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                if let label = Self.useLabel(answer, current: current) {
                    Button(action: use) {
                        Text(label).font(K.sans(12, bold: true)).foregroundStyle(.black).lineLimit(1)
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Color.yellow, in: Capsule())
                    }
                    .accessibilityLabel(label)
                }
            case .failed(let line):
                Text(line).font(K.sans(12)).foregroundStyle(Color.orange).lineLimit(2)
            case .holding, .asking:
                EmptyView()
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: 24, height: 24).background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Stop framing")
        }
        .foregroundStyle(.white)
        .padding(.leading, 14).padding(.trailing, 5).padding(.vertical, 5)
        .frame(minHeight: 34)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    /// "Use Classic Chrome · −⅓ EV", from what GPT picked; nil when it would change nothing.
    static func useLabel(_ answer: PocketAnswer, current: String) -> String? {
        var parts: [String] = []
        if let look = answer.look, look != current { parts.append(look) }
        if let stops = answer.exposure, stops != 0 { parts.append(Self.stops(stops) + " EV") }
        return parts.isEmpty ? nil : "Use " + parts.joined(separator: " · ")
    }

    static func stops(_ value: Double) -> String {
        let thirds = Int((value * 3).rounded())
        let sign = thirds < 0 ? "\u{2212}" : "+"
        let whole = abs(thirds) / 3, rest = abs(thirds) % 3
        let fraction = rest == 0 ? "" : rest == 1 ? "\u{2153}" : "\u{2154}"
        return sign + (whole == 0 && !fraction.isEmpty ? "" : "\(whole)") + fraction
    }
}
