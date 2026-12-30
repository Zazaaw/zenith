// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// Alarm: a sky that takes the colour of the hour you drag the bell to, the
/// days, and what it takes to stop it.
struct AlarmView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    let now: Date

    typealias Words = PocketAlarmPresentation
    @State private var store = AlarmStore.shared
    @State private var learning = false

    private var alarm: PocketAlarm { store.alarm }
    private var shade: Int { alarm.on ? alarm.minute : 1380 }
    private var bright: Bool { Words.bright(shade) }
    /// The words' colour on the sky.
    private var ink: Color { bright ? Color(red: 0.075, green: 0.125, blue: 0.17) : .white }
    private var inverse: Color { bright ? .white : Color(red: 0.075, green: 0.10, blue: 0.22) }

    var body: some View {
        let words = store.denied ? ("iOS won't let it ring.", "Allow alarms for Pocket in Settings.") : Words.hero(alarm, now: now)
        QuietPage(title: "Alarm", bold: words.0, rest: words.1, clear: true, ink: ink, backdrop: AnyView(AlarmSky(minute: shade).animation(Motion.respecting(reduceMotion, .easeInOut(duration: 0.5)), value: alarm.on)),
                  corner: AnyView(Toggle("Alarm", isOn: Binding(get: { alarm.on }, set: { on in Haptics.select(); store.change { $0.on = on } })).labelsHidden().tint(K.leafDeep).environment(\.colorScheme, bright ? .light : .dark))) {
            if store.denied { QuietButton(title: "Open Settings", symbol: "gearshape", primary: true) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } }
        } content: {
            AlarmDial(minute: alarm.minute, now: now, on: alarm.on, ink: ink, inverse: inverse) { minute in store.change { $0.minute = minute; $0.on = true } }
                .frame(maxWidth: .infinity).padding(.top, 14).blurFade(index: 2)
            week.padding(.top, 44).blurFade(index: 3)
            QuietHeading("It only stops when you")
            VStack(spacing: 6) { ForEach(PocketAlarm.Mission.allCases, id: \.self) { row($0) } }.blurFade(index: 4)
            Button { store.cover = .trying } label: { HStack(spacing: 8) { Image(systemName: "bell").font(.system(size: 15, weight: .semibold)); Text("Try it now").font(K.sans(15, bold: true)) }.modifier(WideCapsule(primary: true)) }.pressable().padding(.top, 18)
            VStack(alignment: .leading, spacing: 10) {
                if let warning = Words.warning(alarm, appExpiresAt: PhoneBattery.appExpiresAt, now: now) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(K.fg)
                }
                if alarm.mornings.count < 10 { Text("Keep the iPhone's own alarm at \(Words.hour((alarm.minute + 15) % 1440)) for the first two weeks, just in case.").foregroundStyle(K.muted) }
            }
            .font(K.sans(14)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 16)
        }
        .sheet(isPresented: $learning) { SinkSheet { data in store.learned(data); store.change { $0.mission = .sink }; model.show("It knows your sink now", ok: true) } }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.alarm)) { ask in
            switch ask.object as? String {
            case "off": store.change { $0.on = false }
            case "night": store.change { $0.minute = 270 }
            case "full": store.change { $0 = PocketDemo.alarm(now: Date()) }
            case "ring": store.cover = .trying
            case "sink": learning = true
            default: store.cover = nil; learning = false
            }
        }
        #endif
    }

    private var week: some View {
        HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { day in
                let on = alarm.days.contains(day)
                Button { Haptics.select(); store.change { if on { $0.days.remove(day) } else { $0.days.insert(day) } } } label: {
                    Text(["M", "T", "W", "T", "F", "S", "S"][day - 1]).font(K.sans(15, bold: true)).foregroundStyle(on ? inverse : ink).frame(width: 44, height: 44).background(on ? ink : ink.opacity(0.13), in: Circle())
                }
                .pressable(haptic: false).accessibilityLabel(["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][day - 1]).accessibilityAddTraits(on ? .isSelected : [])
                if day < 7 { Spacer(minLength: 0) }
            }
        }
        .opacity(alarm.on ? 1 : 0.55)
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: alarm.days)
    }

    private func row(_ mission: PocketAlarm.Mission) -> some View {
        let words = Words.words(mission), on = alarm.mission == mission
        return Button {
            Haptics.select()
            // The sink has to be seen once, and picking it again looks again.
            if mission == .sink, store.sink == nil || on { learning = true } else { store.change { $0.mission = mission } }
        } label: {
            HStack(spacing: 12) {
                QuietSign(symbol: mission.symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.title).font(K.sans(16, bold: true))
                    Text(mission == .sink && store.sink != nil && on ? "Tap to show it another view" : words.detail).font(K.sans(14)).foregroundStyle(K.muted)
                }
                Spacer(minLength: 0)
                Circle().strokeBorder(on ? K.fg : K.faint, lineWidth: on ? 7 : 2).frame(width: 24, height: 24)
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(haptic: false)).accessibilityAddTraits(on ? .isSelected : [])
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: on)
    }
}

extension PocketAlarm.Mission {
    var symbol: String { switch self { case .meter: "camera"; case .walk: "figure.walk"; case .sink: "drop" } }
}

/// The sky at that minute, with stars while the sun is down.
private struct AlarmSky: View {
    let minute: Int
    var body: some View {
        let sky = PocketAlarmPresentation.sky(minute), up = PocketAlarmPresentation.sunUp(minute)
        func color(_ c: [Double]) -> Color { Color(red: c[0], green: c[1], blue: c[2]) }
        return LinearGradient(stops: [.init(color: color(sky.top), location: 0), .init(color: color(sky.bottom), location: 0.86), .init(color: color(sky.bottom).opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
            .overlay {
                GeometryReader { box in
                    ForEach(0..<34, id: \.self) { star in
                        Circle().fill(.white.opacity(0.35 + Double(star % 5) * 0.12)).frame(width: 1.5 + Double(star % 3) * 0.6)
                            .position(x: box.size.width * Double(star * 61 % 100) / 100, y: box.size.height * 0.74 * Double(star * 37 % 88) / 88)
                    }
                }
                .opacity(up ? 0 : 1).animation(.easeInOut(duration: 0.6), value: up)
            }
            .frame(height: 690).accessibilityHidden(true)
    }
}

/// Twelve hours round. The arc is the sleep between now and the bell.
private struct AlarmDial: View {
    let minute: Int
    let now: Date
    let on: Bool
    let ink: Color, inverse: Color
    let set: (Int) -> Void
    @State private var turned: Double?
    @State private var last = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let size: CGFloat = 264, ring: CGFloat = 27
    private var radius: CGFloat { (Self.size - Self.ring) / 2 }

    var body: some View {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: now), start = (clock.hour ?? 0) * 60 + (clock.minute ?? 0), sleep = Double((minute - start + 1440) % 1440)
        let from = Double(start % 720) / 720, sun = PocketAlarmPresentation.sunUp(minute)
        ZStack {
            Circle().stroke(ink.opacity(0.18), lineWidth: Self.ring).padding(Self.ring / 2)
            if on { Circle().trim(from: 0, to: min(1, sleep / 720)).stroke(ink, style: StrokeStyle(lineWidth: Self.ring, lineCap: .round)).padding(Self.ring / 2).rotationEffect(.degrees(from * 360 - 90)) }
            ForEach(0..<12, id: \.self) { hour in
                let a = Double(hour) / 12 * 2 * .pi
                Text(verbatim: "\(hour == 0 ? 12 : hour)").font(K.sans(14)).foregroundStyle(ink.opacity(0.85)).offset(x: sin(a) * (radius - 30), y: -cos(a) * (radius - 30))
            }
            VStack(spacing: 2) {
                Text(PocketAlarmPresentation.hour(minute)).font(K.sans(40, bold: true)).tracking(-1.4).monospacedDigit().contentTransition(.numericText())
                Text(on ? "Drag the bell" : "Off").font(K.sans(14)).opacity(0.85)
            }
            .foregroundStyle(ink)
            let a = Double(minute % 720) / 720 * 2 * .pi
            Image(systemName: "bell.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(Color(red: 0.16, green: 0.13, blue: 0.05))
                .frame(width: 44, height: 44).background(sun ? Color(red: 1, green: 0.855, blue: 0.46) : Color(red: 0.90, green: 0.92, blue: 0.98), in: Circle())
                .shadow(color: (sun ? Color.yellow : .white).opacity(0.35), radius: 10)
                .scaleEffect(turned == nil ? 1 : 1.12).padding(14).contentShape(Circle())
                .offset(x: sin(a) * radius, y: -cos(a) * radius)
                .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("dial")).onChanged(drag).onEnded { _ in withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { turned = nil } })
                .accessibilityElement().accessibilityLabel("Wake up at").accessibilityValue(PocketAlarmPresentation.hour(minute))
                .accessibilityAdjustableAction { set(PocketAlarmPresentation.snapped(Double(minute + ($0 == .increment ? 5 : -5)))) }
        }
        .frame(width: Self.size, height: Self.size).coordinateSpace(.named("dial"))
    }

    private func drag(_ value: DragGesture.Value) {
        let angle = atan2(value.location.x - Self.size / 2, Self.size / 2 - value.location.y) * 180 / .pi
        guard let so = turned else { last = angle; withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { turned = Double(minute) }; return }
        var by = angle - last
        if by > 180 { by -= 360 } else if by < -180 { by += 360 }
        last = angle
        let next = PocketAlarmPresentation.turn(0, by: by) + so
        turned = next
        let snapped = PocketAlarmPresentation.snapped(next)
        if snapped != minute { Haptics.select(); set(snapped) }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
