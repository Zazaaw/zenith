// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// The message for the provider, from the Mac's own tests.
struct WifiTellSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PocketModel.self) private var model
    let network: PocketWifi.Network
    @State private var store = WifiStore.shared
    @State private var plan = ""

    var body: some View {
        let text = PocketWifiPresentation.complaint(network, plan: Int(plan)) ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    SheetHead(title: "Tell the provider") { dismiss() }
                    Text("Written from \(network.days == 1 ? "a day" : "\(network.days) days") of tests.").font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4)
                }
                Text(text).font(K.sans(15)).lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    .background(K.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                    .contentTransition(.opacity).environment(\.locale, Locale(identifier: "id"))
                QuietField(label: "Your plan, in Mbps", prompt: "Leave it empty if you're not sure", text: $plan, keyboard: .numberPad)
                Button {
                    UIPasteboard.general.string = text
                    Haptics.success(); model.show("Copied", ok: true); dismiss()
                } label: {
                    HStack(spacing: 8) { Image(systemName: "doc.on.doc").font(.system(size: 14, weight: .semibold)); Text("Copy it").font(K.sans(15, bold: true)) }.modifier(WideCapsule(primary: true))
                }
                .pressable().disabled(text.isEmpty)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .background(K.bg).presentationDetents([.height(500), .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onAppear { plan = store.plan.map(String.init) ?? "" }
        .onChange(of: plan) { _, next in
            let digits = String(next.filter(\.isNumber).prefix(5))
            if digits != next { plan = digits }
            store.plan = Int(digits)
        }
    }
}

/// Something new on the network, given a name.
struct WifiWhoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let device: PocketWifi.Device
    let now: Date
    let save: (String, Bool) -> Void
    @State private var name = ""
    @State private var mine = false

    var body: some View {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    SheetHead(title: device.fresh ? "Who is this?" : "Rename it") { dismiss() }
                    if device.fresh {
                        Text("\(PocketWifiPresentation.seen(device, now: now)). If nobody here knows it, change the Wi-Fi password.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                }
                QuietField(label: "Name", prompt: "A friend's laptop", text: $name)
                WifiMine(title: "It's mine", on: $mine)
                Button { save(clean, mine); dismiss() } label: { Text("Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable().disabled(clean.isEmpty)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .background(K.bg).presentationDetents([.height(370), .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onAppear { if !device.fresh { name = device.name }; mine = device.mine }
    }
}

/// What a network is called, and whether it's theirs to look around in.
struct WifiNetworkSheet: View {
    @Environment(\.dismiss) private var dismiss
    let network: PocketWifi.Network
    let save: (String, Bool) -> Void
    @State private var name = ""
    @State private var mine = false

    var body: some View {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    SheetHead(title: "This network") { dismiss() }
                    Text("Only say it's yours if you may look around in it. Then your Mac tests the speed once an hour, about 10 MB each, and lists what's connected.")
                        .font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                }
                QuietField(label: "Name", prompt: "The kos", text: $name)
                WifiMine(title: "It's mine", on: $mine)
                Button { save(clean, mine); dismiss() } label: { Text("Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable().disabled(clean.isEmpty)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .background(K.bg).presentationDetents([.height(410), .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onAppear { name = network.name ?? ""; mine = network.mine }
    }
}

private struct WifiMine: View {
    let title: String
    @Binding var on: Bool
    var body: some View { Toggle(isOn: $on) { Text(title).font(K.sans(16, bold: true)) }.tint(K.leafDeep).padding(.horizontal, 4).frame(minHeight: 44) }
}

/// Best spot: the way walked from above, coloured by how well the router
/// answers, a star where it was best.
struct WifiSpotCover: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    let close: () -> Void
    @State private var walk = SpotWalk()

    var body: some View {
        let words = self.words
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text("Best spot").font(K.sans(17, bold: true)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                HStack { Button(action: close) { RoundSymbol(symbol: "xmark") }.pressable().accessibilityLabel("Close"); Spacer() }
            }
            .frame(height: 56)
            VStack(alignment: .leading, spacing: 6) {
                Text(words.0).font(K.sans(32, bold: true)).tracking(-1.1).contentTransition(.opacity)
                Text(words.1).font(K.sans(16)).foregroundStyle(K.muted).contentTransition(.opacity)
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 14)
            .animation(Motion.respecting(reduceMotion, Motion.quick), value: words.0 + words.1)
            .accessibilityElement(children: .combine)
            SpotMap(walk: walk).frame(maxWidth: .infinity, maxHeight: 430)
                .background(K.paper, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                .padding(.top, 22)
            if walk.trouble == .quiet || walk.trouble == .camera {
                QuietButton(title: "Open Settings", symbol: "gearshape") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.padding(.top, 20)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(walk.score.map(String.init) ?? "0").font(K.sans(56, bold: true)).tracking(-2.4).monospacedDigit().contentTransition(.numericText())
                Text("out of 100, how well the router answers here").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
            }
            .opacity(walk.score == nil ? 0 : 1).padding(.horizontal, 4).padding(.top, 20)
            .animation(Motion.respecting(reduceMotion, Motion.quick), value: walk.score)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .foregroundStyle(K.fg).padding(.horizontal, 16).background(K.bg.ignoresSafeArea())
        .onAppear { walk.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { walk.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        // The camera and the map start over once Pocket was left.
        .onChange(of: phase) { _, next in if next == .background { walk.stop() } else if next == .active, walk.isStopped { walk.start() } }
    }

    private var words: (String, String) {
        switch walk.trouble {
        case .wifi: return ("You're not on Wi-Fi.", "Join it first, then walk around.")
        case .quiet: return ("The router keeps quiet.", "Turn on Local Network for Pocket in Settings. If it's on already, this router doesn't answer.")
        case .camera: return (walk.score.map { PocketWifiPresentation.feel($0) + "." } ?? "Listening to the router.", "Allow the camera and the way you walk gets drawn here.")
        case nil: break
        }
        guard let score = walk.score, let best = walk.best else { return ("Listening to the router.", "Hold the iPhone up, as if you're filming.") }
        let line = walk.trail.count < 4 ? "Walk around slowly, with the iPhone up." : best.score - score > 12 ? "The star was better." : "Best so far, keep going."
        return (PocketWifiPresentation.feel(score) + ".", line)
    }
}

/// The room as far as it was walked. A faint dot every metre.
private struct SpotMap: View {
    let walk: SpotWalk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            let view = Frame(walk, box.size)
            ZStack {
                Canvas { context, size in
                    for x in Int((view.middle.x - size.width / 2 / view.scale).rounded(.down))...Int((view.middle.x + size.width / 2 / view.scale).rounded(.up)) {
                        for y in Int((view.middle.y - size.height / 2 / view.scale).rounded(.down))...Int((view.middle.y + size.height / 2 / view.scale).rounded(.up)) {
                            let spot = view.place(Double(x), Double(y))
                            context.fill(Path(ellipseIn: CGRect(x: spot.x - 1.2, y: spot.y - 1.2, width: 2.4, height: 2.4)), with: .color(K.dot))
                        }
                    }
                    for step in walk.trail {
                        let spot = view.place(step.x, step.y), size = 9 + 7 * Double(step.score) / 100
                        context.fill(Path(ellipseIn: CGRect(x: spot.x - size / 2, y: spot.y - size / 2, width: size, height: size)), with: .color(Self.color(step.score)))
                    }
                }
                if let best = walk.best, walk.trail.count > 1 {
                    Image(systemName: "star.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 34, height: 34).background(K.leafDeep, in: Circle())
                        .shadow(color: .black.opacity(0.15), radius: 5, y: 2).position(view.place(best.x, best.y))
                        .animation(Motion.respecting(reduceMotion, Motion.spring), value: best)
                }
                if walk.score != nil {
                    Circle().fill(K.fg).padding(5).background(K.card, in: Circle()).frame(width: 30, height: 30).shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        .position(view.place(walk.here.x, walk.here.y)).animation(Motion.respecting(reduceMotion, .linear(duration: 0.2)), value: walk.here)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement().accessibilityLabel("The way you walked")
        .accessibilityValue(walk.best.map { "Best so far, \($0.score) out of 100" } ?? "Nothing yet")
    }

    static func color(_ score: Int) -> Color { score > 74 ? K.flow : score > 52 ? K.flow.opacity(0.55) : score > 30 ? K.jam : K.slowBar }

    /// Fits the whole walk, never closer than four metres across.
    private struct Frame {
        let middle: CGPoint, scale: Double, size: CGSize
        @MainActor init(_ walk: SpotWalk, _ size: CGSize) {
            let xs = walk.trail.map(\.x) + [walk.here.x], ys = walk.trail.map(\.y) + [walk.here.y]
            let left = xs.min() ?? 0, right = xs.max() ?? 0, top = ys.min() ?? 0, bottom = ys.max() ?? 0
            middle = CGPoint(x: (left + right) / 2, y: (top + bottom) / 2)
            scale = max(1, min((size.width - 70) / max(4, right - left), (size.height - 70) / max(4, bottom - top)))
            self.size = size
        }
        func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: size.width / 2 + (x - middle.x) * scale, y: size.height / 2 + (y - middle.y) * scale) }
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
