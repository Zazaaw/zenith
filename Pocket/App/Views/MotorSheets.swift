// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AVFoundation
import PocketKit
import SwiftUI

/// The camera on the odometer: fit the numbers in the frame, or type them.
struct OdometerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let last: Int?
    let note: String?
    let keep: (Int) -> Void

    @State private var camera: OdometerCamera?
    @State private var denied = false
    @State private var typed = ""
    @State private var seen: CGImage?
    @State private var strip = CGRect.zero
    private nonisolated static let tall: CGFloat = 236, frame: CGFloat = 92

    private var value: Int? { PocketMotorPresentation.typed(typed) }
    private var odd: String? {
        guard let value, let last else { return nil }
        if value < last { return "That's lower than \(PocketMotorPresentation.number(last)) km, the last reading. Saving corrects it." }
        return value > last + 6000 ? "That's \(PocketMotorPresentation.number(value - last)) km more than last time. Is it right?" : nil
    }
    private var line: String {
        if let odd { return odd }
        if seen != nil { return "Got it. Change it if a digit is wrong." }
        return note ?? "Fit the numbers in the frame and hold it steady."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "Read the odometer") { dismiss() }
            view.frame(height: Self.tall).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).padding(.top, 6)
            HStack(alignment: .top, spacing: 8) {
                if seen != nil, odd == nil { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(K.leaf).padding(.top, 3).transition(.scale.combined(with: .opacity)) }
                Text(line).font(K.sans(15)).foregroundStyle(K.muted).contentTransition(.opacity).fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 40).padding(.horizontal, 4).padding(.top, 8).animation(Motion.quick, value: line)
            QuietField(label: "Kilometres", prompt: "48,215", text: $typed, keyboard: .numberPad).padding(.top, 6)
            Button {
                guard let value else { return }
                keep(value)
                dismiss()
            } label: { Text("Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                .pressable().disabled(value == nil).padding(.top, 16)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.height(532)]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .task(id: strip) { await begin() }
        .onDisappear { camera?.stop() }
    }

    private var view: some View {
        ZStack {
            Color(red: 0.125, green: 0.149, blue: 0.165)
            if let camera, !denied { MeterPreview(session: camera.session) }
            if let seen {
                Color.black.opacity(0.55)
                Image(decorative: seen, scale: 1).resizable().scaledToFit().frame(height: Self.frame).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if denied {
                VStack(spacing: 10) {
                    Text("Pocket can't use the camera.").font(K.sans(15, bold: true)).foregroundStyle(.white)
                    Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } label: {
                        Text("Open Settings").font(K.sans(14, bold: true)).foregroundStyle(.black).padding(.horizontal, 18).frame(height: 44).background(.white, in: Capsule())
                    }
                    .pressable()
                }
            } else { MeterFrame(found: seen != nil, looking: seen == nil).frame(height: Self.frame).padding(.horizontal, 22) }
        }
        // The frame as a part of the camera's picture, which fills the view and is cut at the top and bottom.
        .onGeometryChange(for: CGRect.self) { proxy in
            let size = proxy.size, tall = size.width * 16 / 9
            guard size.width > 0 else { return .zero }
            return CGRect(x: 22 / size.width, y: 0.5 - Self.frame / 2 / tall, width: 1 - 44 / size.width, height: Self.frame / tall)
        } action: { strip = $0 }
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: seen != nil)
    }

    private func begin() async {
        #if DEBUG
        if PocketDemo.isOn { try? await Task.sleep(for: .seconds(0.4)); typed = PocketMotorPresentation.number((last ?? 21_000) + 128); return }
        #endif
        guard camera == nil, strip.width > 0 else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { denied = true; return }
        let camera = OdometerCamera(strip: strip, last: last) { km, image in
            guard typed.isEmpty else { return }
            typed = PocketMotorPresentation.number(km); seen = image
            self.camera?.stop()
            Haptics.success()
        }
        self.camera = camera
        camera.start()
    }
}

/// The month the plate is due.
struct PlateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plate: Date?
    let keep: (Date) -> Void
    @State private var month = 1
    @State private var year = 2027

    var body: some View {
        let this = Calendar.current.component(.year, from: Date())
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "When is the plate due?") { dismiss() }
            Text("The month and year are on the plate, under the number.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            HStack(spacing: 0) {
                Picker("Month", selection: $month) { ForEach(1...12, id: \.self) { Text(verbatim: Self.names[$0 - 1]).font(K.sans(18)).tag($0) } }.pickerStyle(.wheel)
                Picker("Year", selection: $year) { ForEach(this...this + 5, id: \.self) { Text(verbatim: "\($0)").font(K.sans(18)).tag($0) } }.pickerStyle(.wheel)
            }
            .frame(height: 170).padding(.top, 6)
            Button {
                guard let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1)) else { return }
                keep(date)
                dismiss()
            } label: { Text("Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable().padding(.top, 10)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 18)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.height(390)]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onAppear {
            let c = Calendar.current.dateComponents([.year, .month], from: plate ?? Date())
            month = c.month ?? 1; year = max(this, c.year ?? this)
        }
    }

    private static let names: [String] = { var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: "en_GB"); return c.monthSymbols }()
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
