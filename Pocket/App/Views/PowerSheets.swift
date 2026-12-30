// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AVFoundation
import PhotosUI
import PocketKit
import SwiftUI

/// The camera on the meter: it finds the display, takes its digits one by
/// one, and leaves the number to be corrected before it's kept.
struct ReadMeterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let keep: (PocketMeterReader.Screen, Double, Date) -> Void

    @State private var camera: MeterCamera?
    @State private var denied = false
    @State private var hint = "Hold it steady."
    @State private var found: MeterScan.Found?
    /// The photo has moved in on the display.
    @State private var near = false
    @State private var locked = 0
    @State private var typed = ""
    @State private var picked: PhotosPickerItem?
    @State private var misses = 0
    @FocusState private var typing: Bool

    private var screen: PocketMeterReader.Screen { found?.reading.screen ?? .left }
    private var value: Double? { PocketPowerPresentation.typed(typed) }
    private var whole: Bool { found.map { locked >= $0.reading.boxes.count } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "Read the meter") { dismiss() }
            view.frame(height: 236).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).padding(.top, 6)
            HStack(spacing: 8) {
                if whole { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(K.leaf).transition(.scale.combined(with: .opacity)) }
                Text(whole ? "Got it. Change it if a digit is wrong." : hint).font(K.sans(15)).foregroundStyle(K.muted).contentTransition(.opacity)
            }
            .frame(minHeight: 40).padding(.horizontal, 4).padding(.top, 8)
            .animation(Motion.quick, value: hint).animation(Motion.respecting(reduceMotion, Motion.spring), value: whole)
            Text(["kWh left", "Being used, kW", "Volts", "Amps"][PocketMeterReader.Screen.allCases.firstIndex(of: screen) ?? 0])
                .font(K.sans(14, bold: true)).padding(.horizontal, 4).padding(.top, 6).padding(.bottom, 6)
            TextField("", text: $typed, prompt: Text("Reading").foregroundStyle(K.muted))
                .font(K.sans(17, bold: true)).monospacedDigit().keyboardType(.decimalPad).focused($typing)
                .padding(.horizontal, 18).frame(height: 52).background(K.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(typing ? K.fg.opacity(0.5) : K.border, lineWidth: 1))
                .accessibilityLabel("Reading")
            Button(action: save) { Text("Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                .pressable().disabled(value == nil || (found != nil && !whole)).padding(.top, 16)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.height(516)]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .task { await begin() }
        .onDisappear { camera?.stop() }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { await read(item) }
        }
        // Once someone types, the camera leaves the field alone.
        .onChange(of: typing) { _, on in if on, found == nil { camera?.stop() } }
    }

    // MARK: The viewfinder

    private var view: some View {
        ZStack {
            Color(red: 0.125, green: 0.149, blue: 0.165)
            if let found {
                MeterPhoto(found: found, near: near, locked: locked)
            } else if let camera, !denied {
                MeterPreview(session: camera.session)
            } else if denied {
                VStack(spacing: 10) {
                    Text("Pocket can't use the camera.").font(K.sans(15, bold: true)).foregroundStyle(.white)
                    Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } label: {
                        Text("Open Settings").font(K.sans(14, bold: true)).foregroundStyle(.black).padding(.horizontal, 18).frame(height: 44).background(.white, in: Capsule())
                    }
                    .pressable()
                }
            }
            if !denied { MeterFrame(found: whole, looking: found == nil).padding(whole ? EdgeInsets(top: 34, leading: 26, bottom: 34, trailing: 26) : EdgeInsets(top: 22, leading: 22, bottom: 22, trailing: 22)).animation(Motion.respecting(reduceMotion, Motion.spring), value: whole) }
        }
        .overlay(alignment: .bottomTrailing) {
            if found == nil {
                PhotosPicker(selection: $picked, matching: .images) {
                    Image(systemName: "photo").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .padding(10).accessibilityLabel("Use a photo")
            }
        }
    }

    // MARK: What happens

    private func begin() async {
        #if DEBUG
        if PocketDemo.isOn {
            try? await Task.sleep(for: .seconds(1.1))
            if let demo = MeterPhoto.demo { take(demo) }
            return
        }
        #endif
        guard camera == nil else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { denied = true; return }
        let camera = MeterCamera { outcome in heard(outcome) }
        self.camera = camera
        camera.start()
    }

    private func heard(_ outcome: MeterScan.Outcome) {
        guard found == nil, !typing else { return }
        switch outcome {
        case .success(let result): take(result)
        case .failure(let why):
            // A frame or two always miss; only a while of it is worth saying.
            misses += 1
            guard misses > 3 else { return }
            hint = words(why)
        }
    }

    private func words(_ why: PocketMeterReader.Failure) -> String {
        switch why {
        case .noMeter: "Fit the whole face of the meter, red line and all."
        case .unclear: "Almost. Tilt it away from the light."
        case .otherScreen(let code): "That's screen \(code). Pocket reads the kWh left, 47, 41 and 44."
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        hint = "Reading your photo."
        guard let data = try? await item.loadTransferable(type: Data.self) else { hint = "That photo couldn't be opened."; return }
        switch await MeterScan.read(data) {
        case .success(let result): take(result)
        case .failure(.noMeter): hint = "No meter in that photo. Its red line has to be in it."
        case .failure(.unclear): hint = "Its digits aren't clear in that photo."
        case .failure(let why): hint = words(why)
        }
        if found == nil { misses = 0; Haptics.warning() }
    }

    /// The display comes near, then its digits are taken one by one.
    private func take(_ result: MeterScan.Found) {
        guard found == nil else { return }
        camera?.stop()
        typing = false
        found = result
        Task {
            withAnimation(Motion.respecting(reduceMotion, .spring(response: 0.6, dampingFraction: 0.86))) { near = true }
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.1 : 0.55))
            let text = result.reading.text
            var end = text.startIndex
            for index in 1...max(1, result.reading.boxes.count) {
                if end < text.endIndex, text[end] == "." { end = text.index(after: end) }
                if end < text.endIndex { end = text.index(after: end) }
                withAnimation(Motion.quick) { locked = index }
                typed = String(text[..<end])
                Haptics.select()
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.02 : 0.19))
            }
            typed = text
            Haptics.success()
        }
    }

    private func save() {
        guard let value else { return }
        keep(screen, value, found?.at ?? Date())
        dismiss()
    }
}

/// The photo that was read, moving in until the display fills the view, with a box around each digit taken.
private struct MeterPhoto: View {
    let found: MeterScan.Found
    let near: Bool
    let locked: Int

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, wide = CGFloat(found.image.width), tall = CGFloat(found.image.height), fill = max(size.width / wide, size.height / tall)
            let points = found.reading.boxes.flatMap { $0 }, xs = points.map { CGFloat($0.x) }, ys = points.map { CGFloat($0.y) }
            let minX = xs.min() ?? 0, maxX = xs.max() ?? wide, minY = ys.min() ?? 0, maxY = ys.max() ?? tall
            let close = min(size.width * 0.62 / max(1, maxX - minX), size.height * 0.5 / max(1, maxY - minY)), scale = near ? close : fill
            let middle = near ? CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2) : CGPoint(x: wide / 2, y: tall / 2)
            ZStack(alignment: .topLeading) {
                Image(decorative: found.image, scale: 1).resizable().interpolation(.high).frame(width: wide * scale, height: tall * scale)
                ForEach(Array(found.reading.boxes.enumerated()), id: \.offset) { index, box in
                    let on = index < locked
                    Self.outline(box.map { CGPoint(x: CGFloat($0.x) * scale, y: CGFloat($0.y) * scale) })
                    .fill(Color(red: 0.043, green: 0.541, blue: 0.380).opacity(on ? 0.14 : 0))
                    .stroke(Color(red: 0.043, green: 0.541, blue: 0.380).opacity(on ? 1 : 0), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
            .frame(width: wide * scale, height: tall * scale, alignment: .topLeading)
            .offset(x: size.width / 2 - middle.x * scale, y: size.height / 2 - middle.y * scale)
        }
        .clipped()
        .accessibilityHidden(true)
    }

    /// A box around one digit, a little in from its neighbours and round at the corners.
    private static func outline(_ corners: [CGPoint]) -> Path {
        guard corners.count == 4 else { return Path() }
        let points = [(0, 1), (1, 0), (2, 3), (3, 2)].map { one, other -> CGPoint in
            let a = corners[one], b = corners[other], wide = max(1, hypot(b.x - a.x, b.y - a.y)), step = min(3, wide * 0.08) / wide
            return CGPoint(x: a.x + (b.x - a.x) * step, y: a.y + (b.y - a.y) * step)
        }
        let radius = min(6, hypot(points[1].x - points[0].x, points[1].y - points[0].y) * 0.2)
        var path = Path()
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2))
        for index in 1...4 { path.addArc(tangent1End: points[index % 4], tangent2End: points[(index + 1) % 4], radius: radius) }
        path.closeSubpath()
        return path
    }

    #if DEBUG
    /// A drawn meter, so the review shots never point the camera at a room.
    @MainActor static var demo: MeterScan.Found? {
        let text = "41.86", height: CGFloat = 60, glass = CGSize(width: 268, height: 96)
        let renderer = ImageRenderer(content: MeterGlass(text: text, unit: "kWh", digit: height, height: glass.height, radius: 14, small: 14)
            .frame(width: glass.width).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 34)
            .background(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.67)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
            .padding(60).background(Color(red: 0.2, green: 0.24, blue: 0.25)))
        renderer.scale = 3
        guard let image = renderer.cgImage else { return nil }
        let right = 74 + glass.width - 22 - 14 * 2.2 - 10, left = right - SevenSegments.ratio(text) * height, bottom = 74 + glass.height * 0.81
        let boxes = zip(text, SevenSegments.places(text)).filter { $0.0 != "." }.map { _, place -> [PocketMeterReader.Point] in
            let x = left + place.x * height, w = place.width * height
            return [(x + 1, bottom - height - 3), (x + w + 5, bottom - height - 3), (x + w - 1, bottom + 3), (x - 5, bottom + 3)].map { .init(Double($0.0) * 3, Double($0.1) * 3) }
        }
        return .init(reading: .init(screen: .left, value: 41.86, text: text, boxes: boxes), image: image, at: Date())
    }
    #endif
}

/// Corners around where to look, and a light going up and down until there's a number.
private struct MeterFrame: View {
    let found: Bool, looking: Bool
    @State private var low = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MeterCorners().stroke(found ? Color(red: 0.271, green: 0.843, blue: 0.624) : .white.opacity(0.75), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .background {
                if looking, !reduceMotion {
                    GeometryReader { geometry in
                        LinearGradient(colors: [.clear, .white.opacity(0.2)], startPoint: .top, endPoint: .bottom).frame(height: 60)
                            .offset(y: low ? geometry.size.height - 60 : 0)
                            .onAppear { withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) { low = true } }
                    }
                    .transition(.opacity)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct MeterCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm: CGFloat = 34, r: CGFloat = 22
        var path = Path()
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1, 1), (rect.maxX, rect.maxY, -1, -1), (rect.minX, rect.maxY, 1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            path.move(to: CGPoint(x: x, y: y + dy * arm))
            path.addLine(to: CGPoint(x: x, y: y + dy * r))
            path.addQuadCurve(to: CGPoint(x: x + dx * r, y: y), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + dx * arm, y: y))
        }
        return path
    }
}

/// What the camera sees.
private struct MeterPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class Screen: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.preview?.videoGravity = .resizeAspectFill
        view.preview?.session = session
        return view
    }
    func updateUIView(_ view: Screen, context: Context) {}
}

/// The next top up, divided, and handed to Celengan.
struct SplitSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let now: Date
    @State private var store = PowerStore.shared

    var body: some View {
        let people = store.power.people
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "The next Rp100.000") { dismiss() }
            Text(PocketPowerPresentation.buys(store.power, now: now)).font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PocketPowerPresentation.each(people)).font(K.sans(34, bold: true)).tracking(-1).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
                    Text("each").font(K.sans(14)).foregroundStyle(K.muted)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                step("minus", "Fewer people", people - 1)
                Text("\(people) people").font(K.sans(14, bold: true)).contentTransition(.numericText()).frame(minWidth: 62).fixedSize()
                step("plus", "More people", people + 1)
            }
            .padding(.horizontal, 4).padding(.top, 24)
            Button(action: send) { Text("Split it in Celengan").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable().padding(.top, 20)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.height(272)]).presentationDragIndicator(.visible).presentationCornerRadius(32)
    }

    private func step(_ symbol: String, _ label: String, _ next: Int) -> some View {
        Button { Haptics.select(); withAnimation(Motion.quick) { store.change { $0.people = next } } } label: { RoundSymbol(symbol: symbol) }
            .buttonStyle(PressStyle(haptic: false)).disabled(!PocketPower.peopleRange.contains(next)).opacity(PocketPower.peopleRange.contains(next) ? 1 : 0.4)
            .accessibilityLabel(label)
    }

    private func send() {
        guard let url = PocketPowerPresentation.celengan(store.power.people) else { return }
        dismiss()
        UIApplication.shared.open(url) { opened in
            Task { @MainActor in if !opened { model.show("Celengan isn't on this iPhone.", ok: false) } }
        }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
