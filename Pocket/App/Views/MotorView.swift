// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PhotosUI
import PocketKit
import SwiftUI

/// Motor: how far it is to new oil, the bike itself with a spot on every
/// part that wears, and what comes next.
struct MotorView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date

    typealias Words = PocketMotorPresentation
    enum Sheet: String, Identifiable { case odometer, oilFirst, plate; var id: String { rawValue } }

    @State private var store = MotorStore.shared
    @State private var sheet: Sheet?
    @State private var part: PocketMotor.Part?
    @State private var pouring: Double?
    @State private var photo: PhotosPickerItem?
    @State private var cutting = false

    private var motor: PocketMotor { store.motor }
    private var fuel: Double? { pouring.map { max(motor.fuel(now: now) ?? 0, $0 / motor.usual) } ?? motor.fuel(now: now) }

    var body: some View {
        let words = Words.hero(motor, now: now)
        ScrollViewReader { reader in
            QuietPage(title: "Motor", bold: words.bold, rest: words.rest) {
                FillButton(usual: motor.usual, litres: $pouring, filled: filled)
                QuietButton(title: "Odometer", symbol: "camera", primary: true) { sheet = .odometer }
            } content: {
                BikeStage(picture: store.picture, part: $part).padding(.horizontal, -20).padding(.top, 12)
                if let part { card(part).id("card").transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 18)), removal: .opacity)).padding(.top, 12) }
                dash.padding(.top, 26).blurFade(index: 3)
                QuietHeading("What comes next")
                road.blurFade(index: 4)
                picker.padding(.top, 40)
            }
            .animation(Motion.respecting(reduceMotion, Motion.spring), value: part)
            .onChange(of: part) { _, next in if next != nil { withAnimation(Motion.respecting(reduceMotion, Motion.reveal)) { reader.scrollTo("card", anchor: .center) } } }
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .odometer: OdometerSheet(last: motor.km, note: nil) { read($0) }
                case .oilFirst: OdometerSheet(last: motor.km, note: "The new oil counts from what it says now.") { read($0); oil() }
                case .plate: PlateSheet(plate: motor.plate) { month in store.change { $0.plate = month }; model.show("Saved", ok: true) }
                }
            }
            .environment(model)
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await use(item) }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.motor)) { note in
            switch note.object as? String {
            case "odometer": sheet = .odometer
            case "plate": sheet = .plate
            case "close": sheet = nil
            case "none": store.change { $0 = PocketMotor() }
            case "full": store.change { $0 = PocketDemo.motor(now: Date()) }
            case let name?: part = PocketMotor.Part(rawValue: name)
            default: part = nil
            }
        }
        #endif
    }

    // MARK: What happens

    private func filled(_ litres: Double) {
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.change { $0.filled(litres, at: Date()) } }
        Haptics.success()
        model.show("\(litres.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))) litres in", ok: true)
    }

    private func read(_ km: Int) {
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.change { $0.read(km, at: Date()) } }
        model.show("Saved", ok: true)
    }

    private func oil() {
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.change { $0.changedOil(at: Date()) } }
        Haptics.success()
        model.show("New oil, counting from here", ok: true)
    }

    private func press(_ part: PocketMotor.Part) {
        switch part {
        case .oil:
            // The count starts at the last reading, so that one has to be fresh.
            if let last = motor.readings.last, now.timeIntervalSince(last.at) < 86_400 { oil() } else { sheet = .oilFirst }
        case .fuel: filled(motor.usual)
        case .tyres: store.change { $0.air = Date() }; Haptics.success(); model.show("Asked again in a month", ok: true)
        case .battery: store.change { $0.battery = Date() }; Haptics.success(); model.show("Counting from today", ok: true)
        case .plate:
            guard motor.plate != nil else { sheet = .plate; return }
            store.change { $0.plateEarly.toggle() }
            Haptics.success()
            model.show(motor.plateEarly ? "Two months before, then" : "A month before, then", ok: true)
        }
    }

    private func use(_ item: PhotosPickerItem) async {
        cutting = true
        defer { cutting = false }
        guard let data = try? await item.loadTransferable(type: Data.self), await store.use(data) else {
            Haptics.warning(); model.show("No bike stood out in that photo", ok: false)
            return
        }
        Haptics.success()
    }

    // MARK: The parts

    private func card(_ part: PocketMotor.Part) -> some View {
        let words = Words.card(part, motor, now: now)
        let button: (String, String) = switch part {
        case .oil: ("Oil changed", "checkmark")
        case .fuel: ("Filled up", "fuelpump")
        case .tyres: ("Air is fine", "checkmark")
        case .battery: ("New battery", "checkmark")
        case .plate: motor.plate == nil ? ("Pick the month", "calendar") : motor.plateEarly ? ("A month is enough", "bell") : ("Remind me sooner", "bell")
        }
        return VStack(alignment: .leading, spacing: 0) {
            Text(["Plate", "Fuel", "Battery", "Oil", "Tyres"][PocketMotor.Part.allCases.firstIndex(of: part) ?? 0]).font(K.sans(15)).foregroundStyle(K.muted)
            Text(words.bold).font(K.sans(24, bold: true)).tracking(-0.5).padding(.top, 2).contentTransition(.numericText())
            Text(words.rest).font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            HStack(spacing: 8) {
                QuietButton(title: button.0, symbol: button.1, primary: true, height: 44) { press(part) }
                if part == .plate, motor.plate != nil { QuietButton(title: "Month", height: 44) { sheet = .plate } }
                if part == .fuel, let last = motor.fills.last, now.timeIntervalSince(last.at) < 3600 {
                    QuietButton(title: "Take it back", height: 44) { withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.change { $0.undoFill() } } }
                }
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        .background(K.paper, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(K.border, lineWidth: 1))
    }

    private var dash: some View {
        HStack(alignment: .bottom, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Fuel").font(K.sans(15)).foregroundStyle(K.muted)
                HStack(alignment: .bottom, spacing: 4) {
                    let lit = Words.bars(fuel)
                    ForEach(0..<6) { index in
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(index < lit ? K.fg : K.track)
                            .frame(height: 40 * (0.38 + CGFloat(index) * 0.12)).animation(Motion.quick, value: lit)
                    }
                }
                .frame(height: 40, alignment: .bottom)
            }
            .accessibilityElement().accessibilityLabel("Fuel").accessibilityValue(Words.card(.fuel, motor, now: now).bold)
            VStack(alignment: .leading, spacing: 6) {
                Text("Kilometres").font(K.sans(15)).foregroundStyle(K.muted)
                RollingOdometer(km: motor.km).frame(height: 40)
            }
            .fixedSize()
        }
    }

    private var road: some View {
        let next = Words.next(motor, now: now)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(next.enumerated()), id: \.element.id) { index, each in
                Button { part = each.part } label: {
                    HStack(alignment: .top, spacing: 15) {
                        Circle().fill(index == 0 ? K.fg : K.bg).overlay(Circle().strokeBorder(K.fg, lineWidth: 2)).frame(width: 12, height: 12).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(each.title).font(K.sans(16, bold: true)).foregroundStyle(K.fg)
                            Text(each.when).font(K.sans(14)).foregroundStyle(K.muted).contentTransition(.numericText())
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 7).padding(.bottom, 20)
                    .background(alignment: .topLeading) {
                        if index < next.count - 1 {
                            Path { $0.move(to: CGPoint(x: 13, y: 20)); $0.addLine(to: CGPoint(x: 13, y: 64)) }.stroke(K.border, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private var picker: some View {
        let cutting = cutting, hasPicture = store.picture != nil
        return PhotosPicker(selection: $photo, matching: .images) {
            HStack(spacing: 8) {
                if cutting { ProgressView().controlSize(.small) } else { Image(systemName: "photo").font(.system(size: 15, weight: .semibold)) }
                Text(cutting ? "Cutting it out" : hasPicture ? "Use another photo" : "Use a photo of your bike")
            }
            .modifier(QuietPill())
        }
        .buttonStyle(PressStyle()).disabled(cutting)
    }
}

/// The bike with a spot on every part. Picking one brings that part near.
private struct BikeStage: View {
    let picture: UIImage?
    @Binding var part: PocketMotor.Part?
    @State private var arrived = false
    @State private var spots = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let places: [(PocketMotor.Part, CGFloat, CGFloat, String, String)] = [
        (.plate, 0.20, 0.41, "person.text.rectangle", "Plate"), (.fuel, 0.66, 0.40, "fuelpump", "Fuel"), (.battery, 0.44, 0.73, "minus.plus.batteryblock", "Battery"),
        (.oil, 0.78, 0.65, "drop", "Oil"), (.tyres, 0.10, 0.85, "tire", "Tyres"),
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: geometry.size.width - 28, height: 297)
            let near = Self.places.first { $0.0 == part }
            ZStack(alignment: .topLeading) {
                Ellipse().fill(RadialGradient(colors: [K.dynamic(light: .black.opacity(0.24), dark: .black.opacity(0.6)), .clear], center: .center, startRadius: 0, endRadius: 130))
                    .frame(height: 34).padding(.leading, 34).padding(.trailing, 26).blur(radius: 5).offset(y: 276)
                ZStack(alignment: .topLeading) {
                    Group {
                        if let picture { Image(uiImage: picture).resizable().interpolation(.high).scaledToFit() }
                        else { Image(systemName: "moped.fill").resizable().scaledToFit().foregroundStyle(K.fg).padding(30) }
                    }
                    .frame(width: size.width, height: size.height).accessibilityHidden(true)
                    ForEach(Array(Self.places.enumerated()), id: \.element.0) { index, place in
                        spot(place).scaleEffect(spots ? 1 / (near == nil ? 1 : 1.35) : 0.01)
                            .animation(Motion.respecting(reduceMotion, Motion.spring).delay(part == nil && !spots ? Double(index) * 0.05 : 0), value: spots)
                            .position(x: size.width * place.1, y: size.height * place.2)
                    }
                }
                .frame(width: size.width, height: size.height)
                .offset(near.map { CGSize(width: min(0.21, max(-0.21, 0.5 - $0.1)) * size.width, height: min(0.18, max(-0.18, 0.5 - $0.2)) * size.height) } ?? .zero)
                .scaleEffect(near == nil ? 1 : 1.75)
                .rotationEffect(.degrees(arrived ? 0 : -4)).offset(x: 14 + (arrived ? 0 : 430), y: 8)
            }
        }
        .frame(height: 316).clipped()
        .overlay(alignment: .topTrailing) {
            if part != nil { Button { part = nil } label: { RoundSymbol(symbol: "xmark") }.pressable().padding(.trailing, 16).padding(.top, 8).transition(.scale.combined(with: .opacity)).accessibilityLabel("Whole bike") }
        }
        .animation(Motion.respecting(reduceMotion, Motion.reveal.speed(0.8)), value: part)
        .onAppear {
            guard !arrived else { return }
            guard !reduceMotion else { arrived = true; spots = true; return }
            withAnimation(.spring(response: 0.9, dampingFraction: 0.82)) { arrived = true }
            Task { try? await Task.sleep(for: .seconds(0.75)); spots = true }
        }
    }

    private func spot(_ place: (PocketMotor.Part, CGFloat, CGFloat, String, String)) -> some View {
        let on = part == place.0
        return Button { Haptics.select(); part = on ? nil : place.0 } label: {
            Image(systemName: place.3).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? .white : K.inverse)
                .frame(width: 34, height: 34).background(on ? K.leafDeep : K.fg, in: Circle())
                .background(Circle().fill(K.bg).padding(-3).shadow(color: .black.opacity(0.2), radius: 6, y: 4))
                .scaleEffect(on ? 1.12 : 1).frame(width: 46, height: 46).contentShape(Circle())
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(place.4).accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension K {
    /// Green that carries white words in either theme.
    static let leafDeep = Color(red: 0.043, green: 0.490, blue: 0.357)
}

/// Hold it while the pump runs; a quick tap pours the usual amount.
private struct FillButton: View {
    let usual: Double
    @Binding var litres: Double?
    let filled: (Double) -> Void
    @State private var pour: Task<Void, Never>?
    @State private var resting = false

    var body: some View {
        Button(action: tapped) {
            HStack(spacing: 8) {
                Image(systemName: "fuelpump").font(.system(size: 15, weight: .semibold))
                ZStack {
                    Text("Hold to fill").opacity(litres == nil ? 1 : 0)
                    if let litres { Text("\(litres.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))) litres").monospacedDigit() }
                }
                .fixedSize()
            }
            .modifier(QuietPill())
            .overlay(alignment: .leading) {
                GeometryReader { geometry in Rectangle().fill(K.emerald.opacity(0.3)).frame(width: geometry.size.width * min(1, (litres ?? 0) / usual)) }
                    .clipShape(Capsule()).allowsHitTesting(false)
            }
        }
        .buttonStyle(HoldStyle(changed: held))
        .accessibilityHint("Notes \(usual.formatted()) litres. Hold to choose how many.")
    }

    private func held(_ down: Bool) {
        if down {
            guard litres == nil, !resting else { return }
            run(after: 0.26, rate: 2.1)
        } else if litres != nil, pour != nil, !resting { finish() } else if litres == nil { pour?.cancel(); pour = nil }
    }

    private func tapped() {
        guard litres == nil, !resting else { return }
        run(after: 0, rate: 5)
    }

    private func run(after wait: Double, rate: Double) {
        pour?.cancel()
        pour = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            let start = Date()
            var whole = 0
            while !Task.isCancelled {
                let now = min(usual, Date().timeIntervalSince(start) * rate)
                litres = now
                if Int(now * 2) != whole { whole = Int(now * 2); Haptics.select() }
                if now >= usual { finish(); return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func finish() {
        pour?.cancel(); pour = nil
        guard let amount = litres, amount >= 0.1 else { litres = nil; return }
        resting = true
        filled(amount)
        Task { try? await Task.sleep(for: .seconds(1.3)); withAnimation(Motion.toggle) { litres = nil }; resting = false }
    }

    private struct HoldStyle: ButtonStyle {
        let changed: (Bool) -> Void
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(Motion.spring, value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, down in changed(down) }
        }
    }
}

/// Six digits that roll up to the last reading.
private struct RollingOdometer: View {
    let km: Int?
    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            let digits = Array(String(repeating: "0", count: max(0, 6 - String(shown).count)) + String(shown))
            ForEach(Array(digits.enumerated()), id: \.offset) { index, digit in
                Color.clear.frame(width: 24, height: 34).overlay(alignment: .top) {
                    VStack(spacing: 0) { ForEach(0..<10) { Text("\($0)").font(K.sans(21, bold: true)).frame(width: 24, height: 34) } }
                        .offset(y: -34 * CGFloat(digit.wholeNumberValue ?? 0))
                        .animation(Motion.respecting(reduceMotion, .timingCurve(0.16, 1, 0.3, 1, duration: 1.1 + Double(index) * 0.16)), value: digit)
                }
                .clipped()
            }
        }
        .opacity(km == nil ? 0.35 : 1)
        .onAppear { shown = km ?? 0 }.onChange(of: km) { _, next in shown = next ?? 0 }
        .accessibilityElement().accessibilityLabel(km.map { "\($0) kilometres" } ?? "Not read yet")
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
