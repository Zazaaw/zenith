// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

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
                    .overlay { frameGuide(camera.extras.frame) }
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
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            camera.step(value.translation.width < 0 ? 1 : -1)
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Viewfinder, \(camera.look.name)")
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
                HStack(spacing: 12) {
                    ForEach(camera.looks) { look in
                        LookChip(look: look, picture: camera.thumbnails[look.id], on: look.id == camera.lookID) {
                            camera.choose(look)
                        }
                        .id(look.id)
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

            HStack(spacing: 14) {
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
                Text(title).font(K.mono(9.5))
            }
            .foregroundStyle(on ? Color.white : .white.opacity(0.35))
        }
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// One look in the strip: the view through it, its name, LR when it came from Lightroom.
private struct LookChip: View {
    let look: PocketCameraLook
    let picture: UIImage?
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let picture {
                            Image(uiImage: picture).resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.08)
                        }
                    }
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
