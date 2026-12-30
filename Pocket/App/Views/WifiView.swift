// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

extension K {
    /// What moves freely, and what's stuck.
    static let flow = dynamic(light: Color(red: 0.059, green: 0.482, blue: 0.373), dark: Color(red: 0.235, green: 0.780, blue: 0.604))
    static let jam = dynamic(light: Color(red: 0.851, green: 0.471, blue: 0.043), dark: Color(red: 0.961, green: 0.710, blue: 0.267))
    static let slowBar = dynamic(light: Color(red: 0.725, green: 0.318, blue: 0.035), dark: Color(red: 0.910, green: 0.510, blue: 0.200))
}

/// Wi-Fi: where it jams on the way out, how the day went, and who else is here.
struct WifiView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date

    typealias Words = PocketWifiPresentation
    enum Sheet: Identifiable {
        case tell, who(PocketWifi.Device), network
        var id: String { switch self { case .tell: "tell"; case .who(let device): device.id; case .network: "network" } }
    }
    @State private var store = WifiStore.shared
    @State private var test = WifiSpeedTest()
    @State private var stop: Words.Stop?
    @State private var sheet: Sheet?
    @State private var walking = false

    var body: some View {
        let network = store.network, words = Words.hero(store.wifi, network, now: now)
        QuietPage(title: "Wi-Fi", bold: words.0, rest: words.1, corner: corner(network)) {
            QuietButton(title: "Test the speed", symbol: "bolt", primary: true) { run() }.disabled(test.isRunning)
            QuietButton(title: "Best spot", symbol: "figure.walk") { walking = true }
        } content: {
            if test.phase != .idle {
                WifiSpeedCard(test: test, again: run).padding(.top, 28).transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 12)))
            }
            WifiPipe(network: network, stop: stop ?? network.map(Words.trouble) ?? .provider, fast: test.isRunning) { stop = $0 }
                .padding(.top, 28).blurFade(index: 2)
            chips
            if let network {
                if network.name == nil { ask(network) } else if network.mine { day(network); things(network) } else {
                    Text("Only a network you say is yours gets tested and looked around in, so that stays off here.")
                        .font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 44)
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .tell: if let network { WifiTellSheet(network: network) }
            case .who(let device): if let network { WifiWhoSheet(device: device, now: now) { name, mine in named(device, in: network, name, mine) } }
            case .network: if let network { WifiNetworkSheet(network: network) { called(network, $0, $1) } }
            }
        }
        .fullScreenCover(isPresented: $walking) { WifiSpotCover { walking = false } }
        .task(id: model.link == .live) { store.look(model) }
        .onDisappear { test.stop() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.wifi)) { note in
            switch note.object as? String {
            case "test": run()
            case "walk": walking = true
            case "tell": sheet = .tell
            case "who": sheet = network?.devices.first(where: \.fresh).map { .who($0) }
            case "office": store.picked = "office"; stop = nil
            case "new": store.picked = "new"; stop = nil
            default: sheet = nil; walking = false; store.picked = nil; stop = nil; test.stop()
            }
        }
        #endif
    }

    // MARK: What happens

    private func run() {
        Haptics.press()
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { test.start() }
    }

    private func called(_ network: PocketWifi.Network, _ name: String, _ mine: Bool) {
        guard model.send(.nameNetwork(id: network.id, name: name, mine: mine)) else { return }
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.name(network: network.id, name, mine: mine) }
    }

    private func named(_ device: PocketWifi.Device, in network: PocketWifi.Network, _ name: String, _ mine: Bool) {
        guard model.send(.nameDevice(networkID: network.id, id: device.id, name: name, mine: mine)) else { return }
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { store.name(device: device.id, in: network.id, name, mine: mine) }
    }

    // MARK: The parts

    private func corner(_ network: PocketWifi.Network?) -> AnyView? {
        guard network?.name != nil else { return nil }
        return AnyView(Button { sheet = .network } label: { RoundSymbol(symbol: "pencil") }.pressable().accessibilityLabel("Change this network"))
    }

    @ViewBuilder private var chips: some View {
        let choices = store.choices
        if choices.count > 1 {
            QuietFlow {
                ForEach(choices) { network in
                    QuietChip(title: Words.place(network), on: network.id == store.network?.id) { store.picked = network.id == store.wifi?.here ? nil : network.id; stop = nil }
                }
            }
            .padding(.top, 20).blurFade(index: 3)
        }
    }

    private func ask(_ network: PocketWifi.Network) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeading("What network is this?")
            Text("On one that's yours, your Mac tests the speed once an hour and lists what's connected.").font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, -8)
            QuietFlow {
                QuietButton(title: "The kos", symbol: "house", height: 44) { called(network, "The kos", true) }
                QuietButton(title: "The office", symbol: "building.2", height: 44) { called(network, "The office", false) }
                QuietButton(title: "Another", height: 44) { sheet = .network }
            }
            .padding(.top, 18)
        }
        .blurFade(index: 3)
    }

    @ViewBuilder private func day(_ network: PocketWifi.Network) -> some View {
        QuietHeading(Words.heading(network))
        if network.hours.count >= 4 {
            WifiDay(network: network).id(network.id).blurFade(index: 4)
            if !network.slow.isEmpty {
                Button { sheet = .tell } label: {
                    HStack(spacing: 8) { Image(systemName: "flag").font(.system(size: 14, weight: .semibold)); Text("Tell the provider").font(K.sans(15, bold: true)) }.modifier(WideCapsule(primary: false))
                }
                .pressable().padding(.top, 20)
            }
        } else {
            Text("Your Mac tests once an hour while it's on this network. The day shows up here after four of them.")
                .font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, -8)
        }
    }

    @ViewBuilder private func things(_ network: PocketWifi.Network) -> some View {
        QuietHeading(network.hidden || network.devices.isEmpty ? "What's connected" : Words.connected(network.devices, now: now))
        if network.hidden {
            Text("macOS isn't showing Zenith the others. On your Mac, open System Settings, Privacy & Security, Local Network, and turn on Zenith.")
                .font(K.sans(16)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, -8)
        } else if network.devices.isEmpty {
            Text("Your Mac hasn't looked around yet.").font(K.sans(16)).foregroundStyle(K.muted).padding(.top, -8)
        } else {
            VStack(spacing: 8) { ForEach(network.devices) { row($0) } }
        }
    }

    private func row(_ device: PocketWifi.Device) -> some View {
        HStack(spacing: 14) {
            QuietSign(symbol: Self.symbol(device))
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).font(K.sans(17, bold: true)).tracking(-0.3).lineLimit(1)
                Text(Words.seen(device, now: now)).font(K.sans(14)).foregroundStyle(K.muted).lineLimit(1).minimumScaleFactor(0.85)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if device.fresh { QuietButton(title: "Name it", height: 40) { sheet = .who(device) } }
        }
        .frame(minHeight: 60).contentShape(Rectangle())
        .contextMenu { Button("Rename", systemImage: "pencil") { sheet = .who(device) } }
        .accessibilityAction(named: "Rename") { sheet = .who(device) }
    }

    static func symbol(_ device: PocketWifi.Device) -> String {
        switch device.kind {
        case .laptop: "laptopcomputer"
        case .phone: "iphone"
        case .tablet: "ipad"
        case .watch: "applewatch"
        case .tv: "tv"
        case .printer: "printer"
        case .speaker: "hifispeaker"
        case .unknown: device.fresh ? "questionmark" : "dot.radiowaves.left.and.right"
        }
    }
}

// MARK: The way out

/// The four stops, and what flows between them. It queues where it jams.
struct WifiPipe: View {
    let network: PocketWifi.Network?
    let stop: PocketWifiPresentation.Stop
    let fast: Bool
    let pick: (PocketWifiPresentation.Stop) -> Void
    typealias Words = PocketWifiPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var seen = true
    private static let spots: [Double] = [0.125, 0.375, 0.625, 0.875]
    private static let line: CGFloat = 172

    var body: some View {
        let words = network.map { Words.words(stop, $0) } ?? ("Not looked at yet", "Your Mac checks every 15 minutes.")
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 5) {
                Text(words.0).font(K.sans(25, bold: true)).tracking(-0.8)
                Text(words.1).font(K.sans(15)).foregroundStyle(K.muted)
            }
            .fixedSize(horizontal: false, vertical: true).id(words.0 + words.1).transition(.blurReplace)
            .padding(.horizontal, 20).padding(.top, 20)
            .accessibilityElement(children: .combine)
            .animation(Motion.respecting(reduceMotion, Motion.spring), value: words.0 + words.1)
            GeometryReader { box in
                ForEach(Words.Stop.allCases, id: \.self) { stop in node(stop).position(x: box.size.width * Self.spots[stop.rawValue], y: Self.line + 15) }
            }
        }
        .frame(height: 292)
        .background { Lane(jam: jam, fast: fast, moving: seen && !reduceMotion && jam != .still, line: Self.line, spots: Self.spots).transaction { $0.animation = nil } }
        .background(K.paper).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.05), radius: 16, y: 8)
        .onScrollVisibilityChange(threshold: 0.05) { seen = $0 }
    }

    enum Jam: Equatable { case still, none, before(Int), shut(Int) }
    private var jam: Jam {
        guard let network else { return .still }
        switch Words.verdict(network) {
        case .unknown: return .still
        case .fine: return .none
        case .router: return .before(1)
        case .provider: return .before(2)
        case .internet: return .before(3)
        case .out: return .shut(network.look?.router == nil ? 1 : 2)
        }
    }

    private func node(_ stop: Words.Stop) -> some View {
        let on = stop == self.stop
        return Button { Haptics.select(); pick(stop) } label: {
            VStack(spacing: 10) {
                Image(systemName: ["laptopcomputer", "wifi", "antenna.radiowaves.left.and.right", "globe"][stop.rawValue]).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(on ? K.inverse : K.fg).frame(width: 50, height: 50)
                    .background(on ? K.fg : K.card, in: Circle()).overlay(Circle().strokeBorder(on ? .clear : K.border, lineWidth: 1))
                Text(Words.name(stop, mine: network?.mine ?? true)).font(K.sans(13)).foregroundStyle(K.fg).fixedSize()
            }
            .frame(width: 76).contentShape(Rectangle())
        }
        .pressable(haptic: false).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Drawn apart from the words, so their animations never move it.
    private struct Lane: View {
        let jam: Jam, fast: Bool, moving: Bool, line: CGFloat, spots: [Double]
        @State private var packets = Packets()
        var body: some View {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !moving)) { time in
                Canvas { context, size in packets.draw(&context, size, at: time.date, jam: jam, fast: fast, line: line, spots: spots) }
            }
            .accessibilityHidden(true)
        }
    }

    /// Every dash is a packet.
    @MainActor final class Packets {
        private struct Packet { var x: Double, y: Double, pace: Double }
        private var all: [Packet] = []
        private var last: Date?
        private var boost = 0.0

        func draw(_ context: inout GraphicsContext, _ size: CGSize, at now: Date, jam: Jam, fast: Bool, line: CGFloat, spots: [Double]) {
            let width = Double(size.width)
            if all.isEmpty { all = (0..<90).map { _ in Packet(x: .random(in: -30...width + 30), y: .random(in: -1...1), pace: .random(in: 0.7...1.3)) } }
            let step = min(40, max(0, now.timeIntervalSince(last ?? now) * 1000)) / 16
            last = now
            boost += ((fast ? 1 : 0) - boost) * 0.05 * step
            let stops = spots.map { $0 * width }
            var end: Double?, shut = false
            switch jam {
            case .before(let index): end = stops[index] - 12
            case .shut(let index): end = stops[index] - 12; shut = true
            case .none, .still: break
            }
            for index in all.indices {
                var packet = all[index]
                let stuck = end.map { packet.x > $0 - 62 && packet.x < $0 } ?? false
                let speed = (stuck ? 0.28 : 1.9) * packet.pace * (1 + boost * 2.4)
                packet.x += speed * step
                // Nothing gets past a line that's out.
                if packet.x > width + 30 || (shut && packet.x >= (end ?? 0)) { packet.x = shut ? .random(in: -60 ... -10) : -30; packet.y = .random(in: -1...1) }
                all[index] = packet
                let near = stops.map { abs($0 - packet.x) }.min() ?? 0, spread = 7 + min(1, near / 40) * (stuck ? 40 : 17)
                let y = Double(line) - 1 + packet.y * spread, length = stuck ? 0 : 3 + 1.9 * packet.pace * (1 + boost * 2.4) * 3.2
                var path = Path()
                path.move(to: CGPoint(x: packet.x - length, y: y)); path.addLine(to: CGPoint(x: packet.x + 0.1, y: y))
                context.stroke(path, with: .color((jam == .still ? K.faint : stuck ? K.jam : K.flow).opacity(0.35 + packet.pace * 0.45)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
            }
        }
    }
}

// MARK: The day

/// Each hour's speed over the days kept. Drag to read one.
struct WifiDay: View {
    let network: PocketWifi.Network
    typealias Words = PocketWifiPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var held: Int?
    @State private var grown = false

    var body: some View {
        let hours = Words.span(network.hours), known = Dictionary(uniqueKeysWithValues: network.hours.map { ($0.hour, $0) })
        let top = network.hours.map(\.mbps).max() ?? 1
        let shown = held.flatMap { known[$0] } ?? network.slow.min { $0.mbps < $1.mbps } ?? network.hours.min { $0.mbps < $1.mbps }
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int((shown?.mbps ?? 0).rounded())) Mbps").font(K.sans(27, bold: true)).tracking(-0.8).monospacedDigit().contentTransition(.numericText())
                Spacer()
                Text("at \(Words.clock(shown?.hour ?? 0))").font(K.sans(14)).foregroundStyle(K.muted).monospacedDigit()
            }
            .animation(Motion.respecting(reduceMotion, Motion.quick), value: shown)
            GeometryReader { box in
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(hours.enumerated()), id: \.element) { index, hour in
                        let value = known[hour]
                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
                            .fill(value.map { network.isSlow($0) ? K.slowBar : K.fg.opacity(0.2) } ?? K.track)
                            .overlay { if held == hour, value != nil { UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous).fill(K.fg.opacity(0.35)) } }
                            .frame(height: value.map { max(4, box.size.height * $0.mbps / top) } ?? 2)
                            .scaleEffect(y: grown || reduceMotion ? 1 : 0.02, anchor: .bottom)
                            .animation(Motion.respecting(reduceMotion, Motion.spring.delay(Double(index) * 0.018)), value: grown)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 6).onChanged { drag in
                    let index = min(hours.count - 1, max(0, Int(drag.location.x / box.size.width * CGFloat(hours.count)))), hour = hours[index]
                    guard known[hour] != nil, hour != held else { return }
                    held = hour; Haptics.select()
                }.onEnded { _ in held = nil })
            }
            .frame(height: 92).padding(.top, 14)
            HStack { Text(Words.clock(hours.first ?? 0)); Spacer(); Text(Words.clock(hours.last ?? 0)) }.font(K.sans(13)).foregroundStyle(K.muted).monospacedDigit().padding(.top, 8)
        }
        .onScrollVisibilityChange(threshold: 0.2) { if $0 { grown = true } }
        .accessibilityElement().accessibilityLabel("Speed by the hour")
        .accessibilityValue(network.hours.map { "\(Words.clock($0.hour)), \(Words.speed($0.mbps)) megabits" }.joined(separator: ". "))
    }
}

// MARK: The test

struct WifiSpeedCard: View {
    let test: WifiSpeedTest
    let again: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(K.sans(15)).foregroundStyle(K.muted).contentTransition(.opacity)
            if test.phase == .failed {
                Text("The test didn't get through").font(K.sans(25, bold: true)).tracking(-0.8).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                Text("Either there's no internet here, or this network blocks speed tests.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(PocketWifiPresentation.speed(test.now)).font(K.sans(56, bold: true)).tracking(-2.4).monospacedDigit()
                    Text("Mbps").font(K.sans(16)).foregroundStyle(K.muted)
                }
                WifiCurve(points: test.points).frame(height: 84).padding(.top, 4)
            }
            if let result = test.result {
                HStack(spacing: 34) {
                    fact("Upload", PocketWifiPresentation.speed(result.up) + " Mbps")
                    if let answers = result.answers { fact("Answers in", "\(answers) ms") }
                }
                .padding(.top, 18)
                Text(PocketWifiPresentation.meaning(down: result.down, answers: result.answers)).font(K.sans(16)).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            }
            if !test.isRunning { QuietButton(title: "Test again", symbol: "arrow.clockwise", height: 44, action: again).padding(.top, 18).transition(.opacity) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background(K.paper, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: test.phase)
    }

    private var label: String {
        switch test.phase {
        case .idle, .down: "Downloading"
        case .up: "Uploading"
        case .failed: "No answer"
        case .done: test.result?.mobile == true ? "Download, over mobile data" : "Download, on this iPhone"
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(K.sans(14)).foregroundStyle(K.muted)
            Text(value).font(K.sans(18, bold: true)).tracking(-0.3).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The way down as it came in.
private struct WifiCurve: View {
    let points: [Double]
    var body: some View {
        Canvas { context, size in
            guard points.count > 1 else { return }
            let top = max(10, (points.max() ?? 0) * 1.12), step = size.width / CGFloat(max(59, points.count - 1))
            var line = Path()
            for (index, value) in points.enumerated() {
                let spot = CGPoint(x: CGFloat(index) * step, y: size.height - 2 - (size.height - 6) * value / top)
                if index == 0 { line.move(to: spot) } else { line.addLine(to: spot) }
            }
            var area = line
            area.addLine(to: CGPoint(x: CGFloat(points.count - 1) * step, y: size.height)); area.addLine(to: CGPoint(x: 0, y: size.height)); area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [K.flow.opacity(0.22), K.flow.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(K.flow), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
