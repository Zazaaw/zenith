// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Power: the day the electricity token runs out, the meter's display with
/// its codes, and the way down to empty. The meter is read with the camera.
struct PowerView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date

    typealias Words = PocketPowerPresentation
    enum Sheet: String, Identifiable { case read, split; var id: String { rawValue } }
    private static let header: CGFloat = 60

    @State private var store = PowerStore.shared
    @State private var sheet: Sheet?
    @State private var screen = PocketMeterReader.Screen.left
    /// The display coming on, bar by bar.
    @State private var lit = 1.0
    @State private var titled = false
    /// The moment a finger points at on the chart.
    @State private var pointed: Date?
    /// Moves on with every blink.
    @State private var clock = Date()
    @State private var flash = false

    private var power: PocketPower { store.power }
    private var left: Double? { store.forecast.map { $0.left(at: pointed ?? max(clock, now)) } }
    private var number: String {
        guard screen == .left else { return power.glance(screen).map { Words.number($0.value, decimals: screen.decimals) } ?? "---" }
        return left.map { Words.number($0, decimals: 2) } ?? "--.--"
    }

    var body: some View {
        ZStack(alignment: .top) { page; bar }
            .task(id: scenePhase) { if scenePhase == .active { await blink() } }
            .onChange(of: store.asked, initial: true) { _, asked in if asked { store.asked = false; sheet = .read } }
            .onDisappear { model.dusk = 0 }
            .sheet(item: $sheet) { sheet in
                Group {
                    switch sheet {
                    case .read: ReadMeterSheet { screen, value, at in keep(screen, value, at) }
                    case .split: SplitSheet(now: now)
                    }
                }
                .environment(model)
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: PocketShots.power)) { note in
                switch note.object as? String {
                case "read": sheet = .read
                case "split": sheet = .split
                case "47": pick(.watts)
                case "left": pick(.left)
                case "scrub": point(store.forecast?.points.dropFirst(180).first?.at)
                case "end": point(store.forecast?.points.dropLast(14).last?.at)
                case "now": point(nil)
                case "empty": store.change { $0 = PocketPower() }
                case "full": store.change { $0 = PocketDemo.power(now: Date()) }
                default: sheet = nil
                }
            }
            #endif
    }

    // MARK: What happens

    /// The meter's light blinks once per watt hour, so here too.
    private func blink() async {
        clock = Date()
        while !Task.isCancelled {
            let watts = power.load(at: Date(), rates: store.forecast?.rates ?? .start) * 1000
            try? await Task.sleep(for: .seconds(min(60, max(1, 3600 / max(watts, 1)))))
            guard !Task.isCancelled, (store.forecast?.left(at: Date()) ?? 0) > 0 else { continue }
            clock = Date()
            flash = true
            try? await Task.sleep(for: .seconds(0.18))
            flash = false
        }
    }

    private func pick(_ next: PocketMeterReader.Screen) {
        guard next != screen else { return }
        Haptics.select()
        screen = next
        guard !reduceMotion else { return }
        lit = 0
        withAnimation(.linear(duration: 0.32)) { lit = 1 }
    }

    private func point(_ date: Date?) {
        pointed = date
        let left = date.flatMap { store.forecast?.left(at: $0) }
        model.dusk = left.map { max(0, min(1, (9 - $0) / 9)) } ?? 0
    }

    private func keep(_ screen: PocketMeterReader.Screen, _ value: Double, _ at: Date) {
        let words = withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.keep(screen, value, at: at) }
        clock = Date()
        pick(screen)
        Haptics.success()
        model.show(words, ok: true)
    }

    // MARK: The page

    private var bar: some View {
        ZStack {
            Text("Power").font(K.sans(17, bold: true)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                .opacity(titled ? 1 : 0).offset(y: titled || reduceMotion ? 0 : 8)
            HStack {
                Button { model.tab = .shelf } label: { RoundSymbol(symbol: "chevron.left") }.pressable().accessibilityLabel("Back")
                Spacer()
            }
        }
        .padding(.horizontal, 16).frame(height: Self.header - 4)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: K.bg, location: 0.8), .init(color: K.bg.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 140).offset(y: -76).allowsHitTesting(false)
        }
    }

    private var page: some View {
        let words = Words.hero(power, store.forecast, now: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(words.bold).font(K.sans(43, bold: true)).tracking(-1.6).lineHeight(.exact(points: 45)).contentTransition(.numericText())
                    Text(words.rest).font(K.sans(16)).foregroundStyle(K.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                .blurFade(index: 0)
                HStack(spacing: 10) {
                    button("Read the meter", "camera", primary: true) { sheet = .read }
                        .containerRelativeFrame(.horizontal) { wide, _ in max(0, wide - 50) * 0.525 }
                    button("Split a top up", "person.2", primary: false) { sheet = .split }
                }
                .padding(.top, 22).blurFade(index: 1)
                display.padding(.top, 30).blurFade(index: 2)
                if let forecast = store.forecast {
                    Text("Until it's empty").font(K.sans(27, bold: true)).tracking(-0.8).padding(.top, 68).padding(.bottom, 16).accessibilityAddTraits(.isHeader)
                    way(forecast).blurFade(index: 3)
                }
            }
            .padding(.horizontal, 20).padding(.top, Self.header + 6).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 70 } action: { _, past in withAnimation(Motion.quick) { titled = past } }
    }

    private func button(_ title: String, _ symbol: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(K.sans(15, bold: true)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .modifier(WideCapsule(primary: primary))
        }
        .pressable()
    }

    private var display: some View {
        VStack(alignment: .leading, spacing: 0) {
            MeterGlass(text: number, unit: Words.unit(screen), lit: lit)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(flash ? Color(red: 1, green: 0.294, blue: 0.243) : Color(red: 0.478, green: 0.137, blue: 0.125)).frame(width: 9, height: 9)
                        .shadow(color: Color(red: 1, green: 0.294, blue: 0.243).opacity(flash ? 0.65 : 0), radius: 6)
                        .animation(.easeOut(duration: flash ? 0.05 : 0.25), value: flash)
                        .padding(.top, 20).padding(.trailing, 22)
                }
                .accessibilityElement().accessibilityLabel(number.contains("-") ? "Not read yet" : "\(number) \(Words.unit(screen))")
            Text(Words.caption(screen, power, now: now)).font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16).contentTransition(.opacity).animation(Motion.quick, value: screen)
            HStack(spacing: 8) {
                ForEach(PocketMeterReader.Screen.allCases, id: \.self) { each in
                    let on = each == screen
                    Button { pick(each) } label: {
                        Text(each == .left ? "Left" : each.rawValue).font(K.sans(14, bold: true)).foregroundStyle(on ? K.inverse : K.fg)
                            .frame(maxWidth: .infinity).frame(height: 44).background(on ? K.fg : K.track, in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle(haptic: false)).accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityLabel(["Left", "Watts, code 47", "Volts, code 41", "Amps, code 44"][PocketMeterReader.Screen.allCases.firstIndex(of: each) ?? 0])
                }
            }
            .padding(.top, 14).animation(Motion.quick, value: screen)
        }
    }

    private func way(_ forecast: PocketPower.Forecast) -> some View {
        let at = pointed ?? max(clock, now)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Words.number(forecast.left(at: at), decimals: 1)) kWh").font(K.sans(27, bold: true)).tracking(-0.8).monospacedDigit().contentTransition(.numericText())
                Spacer(minLength: 12)
                Text(pointed.map { Words.moment($0, now: now) } ?? "now").font(K.sans(14)).foregroundStyle(K.muted).monospacedDigit()
            }
            PowerChart(forecast: forecast, now: max(clock, now), pointed: pointed, point: point).padding(.top, 14)
            VStack(spacing: 4) {
                HStack {
                    Text("AC on").font(K.sans(15))
                    Spacer()
                    Text("\(power.acHours) hours a night").font(K.sans(15, bold: true)).contentTransition(.numericText())
                }
                HourSlider(value: power.acHours, range: PocketPower.acRange) { hours in
                    withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { store.change { $0.acHours = hours } }
                }
            }
            .padding(.top, 22)
        }
    }
}

/// From the last readings down to empty. A finger along it reads any moment.
private struct PowerChart: View {
    let forecast: PocketPower.Forecast
    let now: Date
    let pointed: Date?
    let point: (Date?) -> Void
    @State private var size = CGSize.zero

    private var from: Date { forecast.before.first?.at ?? forecast.points.first?.at ?? now }
    /// A little room after the end, so the last dot isn't cut.
    private var to: Date { (forecast.points.last?.at ?? now) + 4 * 3600 }
    private var most: Double { max(10, (forecast.before + forecast.points.prefix(1)).map(\.kwh).max() ?? 10) * 1.04 }


    var body: some View {
        let from = from, to = to, most = most
        return Canvas { context, size in
            let floor = size.height - 30, wide = size.width - 16
            let x = { (date: Date) -> CGFloat in 8 + CGFloat(date.timeIntervalSince(from) / max(1, to.timeIntervalSince(from))) * wide }
            let at = { (date: Date, kwh: Double) -> CGPoint in CGPoint(x: x(date), y: floor - CGFloat(kwh / most) * (floor - 14)) }
            var ground = Path(); ground.move(to: CGPoint(x: 8, y: floor)); ground.addLine(to: CGPoint(x: size.width - 8, y: floor))
            context.stroke(ground, with: .color(K.border), lineWidth: 1)

            let here = at(now, forecast.left(at: now)), ahead = forecast.points.filter { $0.at > now }.map { at($0.at, $0.kwh) }
            var under = Path(); under.move(to: CGPoint(x: here.x, y: floor)); under.addLines([CGPoint(x: here.x, y: floor), here] + ahead + [CGPoint(x: ahead.last?.x ?? here.x, y: floor)]); under.closeSubpath()
            context.fill(under, with: .color(K.fg.opacity(0.06)))
            var past = Path(); past.addLines((forecast.before + forecast.points.filter { $0.at <= now }).map { at($0.at, $0.kwh) } + [here])
            context.stroke(past, with: .color(K.fg), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            var way = Path(); way.addLines([here] + ahead)
            context.stroke(way, with: .color(K.fg), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [2, 5]))

            func dot(_ point: CGPoint, _ color: Color, _ radius: CGFloat = 5) {
                let circle = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                context.fill(circle, with: .color(color)); context.stroke(circle, with: .color(K.bg), lineWidth: 2)
            }
            for day in PocketPowerPresentation.days(from: from, to: to) {
                let label = context.resolve(Text(day.name).font(K.sans(13)).foregroundStyle(K.muted)), wide = label.measure(in: size).width / 2
                let middle = x(day.at)
                if middle - wide > 4, middle + wide < size.width { context.draw(label, at: CGPoint(x: middle, y: size.height - 8)) }
            }
            if let end = ahead.last, forecast.empty != nil { dot(end, Self.hot) }
            dot(here, K.fg)
            if let pointed {
                let spot = at(pointed, forecast.left(at: pointed))
                var line = Path(); line.move(to: CGPoint(x: spot.x, y: 8)); line.addLine(to: CGPoint(x: spot.x, y: floor))
                context.stroke(line, with: .color(K.muted), lineWidth: 1)
                dot(spot, K.fg, 6)
            }
        }
        .frame(height: 152)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 8).onChanged { touch($0.location.x) }.onEnded { _ in point(nil) })
        .accessibilityElement()
        .accessibilityLabel("\(PocketPowerPresentation.number(forecast.left(at: now), decimals: 1)) kilowatt hours now")
        .accessibilityValue(forecast.empty.map { "empty \(PocketPowerPresentation.when($0, now: now))" } ?? "good for three weeks")
    }

    private static let hot = K.dynamic(light: Color(red: 0.722, green: 0.325, blue: 0.055), dark: Color(red: 0.961, green: 0.620, blue: 0.310))

    private func touch(_ x: CGFloat) {
        guard size.width > 16, let last = forecast.points.last?.at else { return }
        let date = from + Double((x - 8) / (size.width - 16)) * to.timeIntervalSince(from), next = min(max(date, now), last)
        // A tap for every hour passed.
        if let pointed, Calendar.current.component(.hour, from: pointed) != Calendar.current.component(.hour, from: next) { Haptics.select() }
        point(next)
    }
}

/// Whole hours on a line, with a knob of ink.
private struct HourSlider: View {
    let value: Int
    let range: ClosedRange<Int>
    let set: (Int) -> Void
    @State private var held = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size.width - 28, step = room / CGFloat(range.count - 1)
            ZStack(alignment: .leading) {
                Capsule().fill(K.track).frame(height: 5)
                Circle().fill(K.fg).overlay(Circle().strokeBorder(K.card, lineWidth: 5)).frame(width: 28, height: 28)
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                    .scaleEffect(held ? 1.15 : 1)
                    .offset(x: CGFloat(value - range.lowerBound) * step)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .animation(Motion.respecting(reduceMotion, Motion.spring), value: value).animation(Motion.quick, value: held)
            .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                held = true
                let next = min(max(range.lowerBound + Int(((drag.location.x - 14) / step).rounded()), range.lowerBound), range.upperBound)
                if next != value { Haptics.select(); set(next) }
            }.onEnded { _ in held = false })
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel("AC hours a night").accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            let next = value + (direction == .increment ? 1 : -1)
            if range.contains(next) { set(next) }
        }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
