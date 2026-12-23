// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreMotion
import PocketKit
import SwiftUI

/// Pocket Camera, full screen and always dark: the live picture through the
/// look in use, the looks as a strip of film (swipe the picture to change),
/// zoom, the shutter, and grain, date stamp and frame. Every shot is
/// developed here and lands on the Mac.
struct CameraView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var addingLook = false
    @State private var settings = false
    /// Which way the finger on the viewfinder is going: across changes the look, up and down the exposure.
    @State private var dragAxis: Axis?
    @State private var dragStartBias: Float = 0
    private var camera: CameraModel { CameraModel.shared }

    var body: some View {
        let camera = camera
        VStack(spacing: 0) {
            top(camera)
            picture(camera)
            strip(camera)
                .padding(.top, 14)
            Spacer(minLength: 8)
            controls(camera)
                .padding(.bottom, 10)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden(false)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .onChange(of: phase) { _, phase in
            if phase == .active { camera.start() } else if phase == .background { camera.stop() }
        }
        .sheet(isPresented: $addingLook) { AddLookSheet().environment(model) }
        .sheet(isPresented: $settings) { CameraSettingsSheet() }
    }

    // MARK: Top

    private func top(_ camera: CameraModel) -> some View {
        HStack(spacing: 14) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold)).frame(width: 36, height: 36)
            }
            .accessibilityLabel("Close the camera")
            Button {
                camera.flash.toggle()
                Haptics.select()
            } label: {
                Image(systemName: camera.flash ? "bolt.fill" : "bolt.slash").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(camera.flash ? Color.yellow : .white).frame(width: 36, height: 36)
            }
            .opacity(camera.flashAvailable ? 1 : 0.3)
            .disabled(!camera.flashAvailable)
            .accessibilityLabel(camera.flash ? "Flash on" : "Flash off")
            Spacer()
            HStack(spacing: 8) {
                if camera.rawAvailable {
                    Button { camera.setRaw(!camera.raw); Haptics.select() } label: {
                        Text("RAW").font(.system(size: 10, weight: .heavy)).tracking(0.5)
                            .foregroundStyle(camera.raw ? Color.black : .white.opacity(0.5))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(camera.raw ? Color.orange : .white.opacity(0.12), in: Capsule())
                    }
                    .accessibilityLabel(camera.raw ? "RAW on" : "RAW off")
                }
                Text(camera.look.name).font(K.sans(15, bold: true)).lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(Motion.spring, value: camera.lookID)
            }
            Spacer()
            Button { settings = true } label: {
                Image(systemName: "gearshape").font(.system(size: 16, weight: .medium)).frame(width: 36, height: 36)
            }
            .accessibilityLabel("Camera settings")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 48)
    }

    // MARK: The picture

    private func picture(_ camera: CameraModel) -> some View {
        ZStack {
            Color.black
            switch camera.status {
            case .denied:
                note("Pocket can't see through the camera.", action: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            case .unavailable:
                note("This iPhone has no back camera Pocket can use.", action: nil, perform: {})
            default:
                CameraPreview(engine: camera.engine, look: camera.look, grain: camera.extras.grain)
                    .overlay { touches(camera) }
                    .overlay { if camera.grid { GridGuide() } }
                    .overlay { FocusMark(point: camera.focusPoint, count: camera.focusCount, bias: camera.bias) }
                    .overlay { frameGuide(camera.extras.frame) }
                    .overlay(alignment: .top) { biasBadge(camera) }
                    .overlay(alignment: .bottom) { zoomChips(camera) }
                    .overlay(alignment: .bottomTrailing) {
                        if camera.extras.date {
                            Text(Darkroom.stampText(Date()))
                                .font(.system(size: 17, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(Darkroom.stampColour))
                                .shadow(color: Color(Darkroom.stampColour).opacity(0.8), radius: 5)
                                .padding(.trailing, 16).padding(.bottom, 18)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        // The shutter's blink.
                        Color.black.opacity(0).modifier(Blink(count: camera.blink))
                    }
            }
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .clipped()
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
                .simultaneousGesture(SpatialTapGesture().onEnded { value in
                    guard geometry.size.width > 0, geometry.size.height > 0 else { return }
                    camera.focus(at: CGPoint(x: value.location.x / geometry.size.width, y: value.location.y / geometry.size.height))
                })
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func biasBadge(_ camera: CameraModel) -> some View {
        if camera.bias != 0 {
            Button { camera.setBias(0) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sun.max.fill").font(.system(size: 11, weight: .bold))
                    Text(String(format: "%+.1f", camera.bias)).font(.system(size: 12, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(Color.yellow)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.black.opacity(0.5), in: Capsule())
            }
            .padding(.top, 12)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .accessibilityLabel("Exposure \(String(format: "%+.1f", camera.bias)), tap to reset")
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
        HStack(spacing: 8) {
            ForEach(camera.zooms, id: \.self) { zoom in
                let on = zoom == camera.zoom
                Button { camera.setZoom(zoom) } label: {
                    Text(Self.zoomLabel(zoom, on: on))
                        .font(.system(size: on ? 13 : 12, weight: .bold))
                        .foregroundStyle(on ? Color.black : .white)
                        .frame(width: on ? 40 : 34, height: on ? 40 : 34)
                        .background(on ? Color.white : .black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("\(Self.zoomLabel(zoom, on: true)) zoom")
            }
        }
        .padding(.bottom, 14)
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

    // MARK: The looks

    private func strip(_ camera: CameraModel) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(camera.looks) { look in
                        LookChip(look: look, engine: camera.engine, on: look.id == camera.lookID) {
                            camera.choose(look)
                        }
                        .id(look.id)
                        // Hold and drag a look to move it; the first is the one the camera opens with.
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
                    Button { addingLook = true } label: {
                        VStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                                .frame(width: 60, height: 60)
                                .overlay(Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white))
                            Text("Add look").font(K.sans(11)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .accessibilityLabel("Add a Lightroom look")
                }
                .padding(.horizontal, 16)
            }
            // A lazy row takes all the height it's offered; the strip is only as tall as a chip.
            .frame(height: 92)
            .onChange(of: camera.lookID) { _, id in
                withAnimation(Motion.spring) { reader.scrollTo(id, anchor: .center) }
            }
        }
    }

    // MARK: Bottom

    private func controls(_ camera: CameraModel) -> some View {
        HStack {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [K.purple, Color.pink.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if let last = camera.lastShot {
                    Image(uiImage: last).resizable().scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if camera.developing > 0 {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: 50, height: 50)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(camera.developing > 0 ? "Developing" : "Last shot")

            Button { camera.shoot(model) } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                    Circle().fill(.white).frame(width: 64, height: 64)
                }
            }
            .buttonStyle(PressStyle())
            .disabled(camera.status != .running)
            .accessibilityLabel("Take a photo")

            HStack(spacing: 10) {
                extra("grid", "grid", on: camera.grid) { camera.setGrid(!camera.grid) }
                extra("circle.dotted", "grain", on: camera.extras.grain) { camera.setExtras { $0.grain.toggle() } }
                extra("calendar", "date", on: camera.extras.date) { camera.setExtras { $0.date.toggle() } }
                extra("square.dashed", "frame", on: camera.extras.frame) { camera.setExtras { $0.frame.toggle() } }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
    }

    private func extra(_ symbol: String, _ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(K.mono(9.5)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? Color.white : .white.opacity(0.35))
        }
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// One look in the strip: the live view through it, its name, LR when it came from Lightroom.
private struct LookChip: View {
    let look: PocketCameraLook
    let engine: CameraEngine
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    CameraPreview(engine: engine, look: look, grain: false, framesPerSecond: 20)
                        .background(Color.white.opacity(0.08))
                        .allowsHitTesting(false)
                        .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if look.origin == .lightroom {
                        Text("LR").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                            .padding(5)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white, lineWidth: on ? 2.5 : 0)
                }
                Text(look.name).font(K.sans(11, bold: on)).foregroundStyle(on ? .white : .white.opacity(0.6))
                    .lineLimit(1).frame(maxWidth: 72)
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
