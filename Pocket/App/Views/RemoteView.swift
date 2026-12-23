// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

/// The Remote tab: the phone as the Mac's remote ("Your Mac is in reach,
/// over Wi‑Fi."), in the modes the Mac offers: Buttons, Trackpad, Keyboard
/// and Screen. Unlike the other tabs it doesn't scroll as a page, since the
/// trackpad and the screen want every finger; the hero stays on top and the
/// mode fills the rest.
///
/// The local link (`RemoteSession`) runs only while this tab shows and the
/// app is in front.
struct RemoteView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let now: Date
    @AppStorage(RemotePrefs.lastMode) private var lastMode = RemoteMode.buttons
    @AppStorage(RemotePrefs.startMode) private var startMode = RemotePrefs.lastUsed
    @State private var mode: RemoteMode?
    @State private var visible = false

    private var session: RemoteSession { .shared }

    var body: some View {
        let offer = session.isReady ? session.welcome ?? model.state?.remote : model.state?.remote
        let modes = RemoteMode.offered(by: offer)
        let current = resolved(modes)
        let reachable = model.freshness(now: now).isReachable
        VStack(alignment: .leading, spacing: 0) {
            Hero(eyebrow: "Remote",
                 badge: RemotePresentation.badge(offer: offer, link: session.link, internet: session.overInternet, reachable: reachable, known: model.state != nil),
                 sentence: RemotePresentation.sentence(offer: offer, link: session.link, internet: session.overInternet, reachable: reachable, known: model.state != nil),
                 footnote: RemotePresentation.footnote(link: session.link, internet: session.overInternet, latency: session.latency),
                 onSettings: { model.showingSettings = true })
                .animation(Motion.spring, value: session.link)
                .blurFade()
            if session.isReady ? session.macLocked : reachable && model.state?.locked == true, let offer, offer.unlock != nil {
                RemoteUnlockCard(available: offer.unlock == true, unlocking: session.unlocking) { session.unlockMac() }
                    .padding(.horizontal, 20).padding(.top, 16)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if !reachable, model.state != nil, model.state?.remote?.wake != nil {
                RemoteWakeCard { session.wakeMac() }
                    .padding(.horizontal, 20).padding(.top, 16)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if modes.isEmpty {
                RemoteOff(known: model.state != nil, reachable: reachable)
                    .padding(.horizontal, 20).padding(.top, 22)
                    .blurFade(index: 2)
                Spacer(minLength: 0)
            } else {
                if modes.count > 1 {
                    RemoteSegments(options: modes.map { ($0, modes.count > 4 ? $0.short : $0.title) },
                                   selection: Binding(get: { current }, set: { choose($0) }))
                        .padding(.horizontal, 20).padding(.top, 20)
                        .blurFade(index: 2)
                }
                panel(current, offer: offer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
                    .id(current)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .blurFade(index: 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .remoteDictation(session)
        .animation(Motion.spring, value: current)
        .animation(Motion.spring, value: modes)
        .animation(Motion.spring, value: session.macLocked)
        .onAppear { visible = true; sync() }
        .onDisappear {
            // A full-screen cover hides the tab, but the stream goes on.
            guard !session.fullScreen else { return }
            visible = false
            sync()
        }
        .onChange(of: scenePhase) { sync() }
        .onChange(of: model.state?.remote) { sync() }
        .onChange(of: model.pairing) { sync() }
    }

    @ViewBuilder
    private func panel(_ mode: RemoteMode, offer: PocketRemoteOffer?) -> some View {
        switch mode {
        case .buttons:
            ButtonsPanel(session: session)
        case .trackpad:
            local(offer) { TrackpadPanel(session: session) }
        case .keyboard:
            local(offer) { KeyboardPanel(session: session) }
        case .screen:
            local(offer) { ScreenPanel(session: session) }
        case .gamepad:
            local(offer) { GamepadPanel(session: session) }
        }
    }

    /// A mode that needs the link: until it's up, why not stands in its
    /// place (the mode stays underneath, unseen, ready to go).
    private func local(_ offer: PocketRemoteOffer?, @ViewBuilder _ panel: () -> some View) -> some View {
        panel()
            .opacity(session.isReady ? 1 : 0)
            .accessibilityHidden(!session.isReady)
            .overlay {
                if !session.isReady {
                    RemoteWaiting(link: session.link, far: session.far, canConnectFar: offer?.far != nil,
                                  buttons: offer?.buttons ?? false,
                                  connectFar: { session.connectFar() }, useButtons: { choose(.buttons) })
                        .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: session.isReady)
    }

    /// The mode picked here, else the one Settings opens on, else the last.
    private func resolved(_ modes: [RemoteMode]) -> RemoteMode {
        if let mode, modes.contains(mode) { return mode }
        if let start = RemoteMode(rawValue: startMode), modes.contains(start) { return start }
        if modes.contains(lastMode) { return lastMode }
        return modes.first ?? .buttons
    }

    private func choose(_ next: RemoteMode) {
        if next != mode { session.showKeyboard(false) }
        mode = next
        lastMode = next
    }

    private func sync() {
        session.sync(model: model, visible: visible, active: scenePhase != .background)
    }
}

/// What the Remote tab's hero says.
enum RemotePresentation {
    static func sentence(offer: PocketRemoteOffer?, link: RemoteSession.Link, internet: Bool = false, reachable: Bool, known: Bool) -> PocketSentence {
        guard known else { return PocketSentence(lead: "Reading ", value: "your Mac", after: "…", rest: "", tone: .quiet) }
        guard let offer, offer.buttons || offer.wantsLocal else {
            return PocketSentence(lead: "Remote is ", value: "off", after: ",", rest: "turn it on in Zenith.", tone: .quiet)
        }
        if link == .ready {
            return PocketSentence(lead: "Your Mac is ", value: "in reach", after: ",", rest: internet ? "over the internet." : "over Wi‑Fi.", tone: .good)
        }
        guard reachable else {
            return PocketSentence(lead: "Your Mac is ", value: "out of reach", after: ".",
                                  rest: "Remote works again once Zenith is back.", tone: .quiet)
        }
        guard offer.wantsLocal else {
            return PocketSentence(lead: "Your Mac is ", value: "in reach", after: ",", rest: "through the relay.", tone: .good)
        }
        switch link {
        case .unavailable:
            return PocketSentence(lead: "Your Mac is ", value: "on another network", after: ",",
                                  rest: offer.far != nil ? "but the internet reaches it." : offer.buttons ? "so buttons go through the relay." : "or Local Network is off for Pocket.",
                                  tone: .attention)
        case .connecting:
            return PocketSentence(lead: "Your Mac is ", value: "answering", after: ",", rest: "almost ready.", tone: .info)
        case .off, .searching, .ready:
            return PocketSentence(lead: "Pocket is ", value: "looking", after: ",", rest: "for your Mac on this network.", tone: .info)
        }
    }

    static func badge(offer: PocketRemoteOffer?, link: RemoteSession.Link, internet: Bool = false, reachable: Bool, known: Bool) -> PocketBadge? {
        guard known else { return nil }
        guard let offer, offer.buttons || offer.wantsLocal else { return PocketBadge("Off", .quiet) }
        if link == .ready { return PocketBadge(internet ? "Internet" : "Local", .good) }
        guard reachable else { return PocketBadge("Offline", .quiet) }
        guard offer.wantsLocal else { return PocketBadge("Relay", .info) }
        switch link {
        case .unavailable: return PocketBadge(offer.buttons ? "Relay" : "Away", .attention)
        case .connecting: return PocketBadge("Connecting", .info)
        case .off, .searching, .ready: return PocketBadge("Searching", .info)
        }
    }

    static func footnote(link: RemoteSession.Link, internet: Bool = false, latency: Int?) -> String? {
        guard link == .ready else { return nil }
        let way = internet ? "your relay · sealed" : "local link · sealed"
        return latency.map { way + " · \($0) ms" } ?? way
    }
}

/// Over a local mode while the link isn't up: finding the Mac, or why not.
private struct RemoteWaiting: View {
    let link: RemoteSession.Link
    let far: RemoteSession.Far
    let canConnectFar: Bool
    let buttons: Bool
    let connectFar: () -> Void
    let useButtons: () -> Void

    private var title: String {
        if far == .connecting { return "Connecting over the internet…" }
        if far == .failed { return "Your Mac didn't answer" }
        if link == .unavailable { return "Your Mac isn't on this network" }
        return link == .connecting ? "Connecting to your Mac…" : "Finding your Mac…"
    }

    private var line: String {
        if far == .connecting { return "Your Mac is joining you on your relay." }
        if far == .failed { return "It may have gone to sleep, or lost its connection. Try again in a moment." }
        guard link == .unavailable else { return "Pocket looks for your Mac on this Wi‑Fi." }
        if canConnectFar {
            return "Reach it over the internet instead, sealed all the way. The screen uses up to 400 MB an hour."
        }
        return "The trackpad, keyboard and screen need this iPhone on the same Wi‑Fi as your Mac, or Away from Wi‑Fi turned on in Zenith. If iOS asked, allow Local Network in Settings → Privacy & Security."
    }

    var body: some View {
        let away = link == .unavailable && far != .connecting
        VStack(spacing: 12) {
            if away {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(K.amber)
            } else {
                ProgressView().tint(K.muted)
            }
            Text(title)
                .font(K.sans(17, bold: true)).multilineTextAlignment(.center)
            Text(line)
                .font(K.sans(13)).foregroundStyle(K.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if away && canConnectFar {
                PillButton(title: far == .failed ? "Try Again" : "Connect", primary: true, compact: true, action: connectFar)
                    .frame(maxWidth: 180)
                    .padding(.top, 4)
            }
            if away && buttons {
                PillButton(title: "Use Buttons", compact: true, action: useButtons)
                    .frame(maxWidth: 180)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(K.bg, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(K.border, lineWidth: 1))
        .contentShape(Rectangle())
        .animation(Motion.quick, value: link)
        .animation(Motion.quick, value: far)
    }
}

/// The Mac is locked and the link is up: Face ID here, then Zenith types
/// Face Unlock's password. Off in Zenith, it says where to turn it on.
private struct RemoteUnlockCard: View {
    let available: Bool
    let unlocking: Bool
    let unlock: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(K.amber)
                .frame(width: 36, height: 36)
                .background(K.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Mac is locked").font(K.sans(15, bold: true))
                Text(available ? "Unlock it with Face ID on this iPhone."
                               : "Turn on Unlock from iPhone in Zenith on your Mac (iPhone & Watch, Remote), with a Face Unlock password saved.")
                    .font(K.sans(12)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if available {
                PillButton(title: unlocking ? "Unlocking" : "Unlock", primary: true, compact: true, action: unlock)
                    .frame(width: 104)
                    .disabled(unlocking)
            }
        }
        .padding(14)
        .surface(radius: 20)
    }
}

/// The Mac is out of reach, maybe asleep: a Wake-on-LAN packet from here.
private struct RemoteWakeCard: View {
    let wake: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.zzz.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(K.purple)
                .frame(width: 36, height: 36)
                .background(K.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Mac may be asleep").font(K.sans(15, bold: true))
                Text("Wake it from this Wi‑Fi. It needs Wake for network access in its Battery settings.")
                    .font(K.sans(12)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            PillButton(title: "Wake", compact: true, action: wake)
                .frame(width: 84)
        }
        .padding(14)
        .surface(radius: 20)
    }
}

/// Remote is off in Zenith (or an older Zenith): what to turn on.
private struct RemoteOff: View {
    let known: Bool
    let reachable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "av.remote").font(.system(size: 15, weight: .semibold)).foregroundStyle(K.muted)
                    .frame(width: 32, height: 32)
                    .background(K.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                Text(known ? "Turn on Remote in Zenith" : "Waiting for your Mac").font(K.sans(15, bold: true))
            }
            Text(known
                 ? "On your Mac, open Zenith → iPhone & Watch and turn on Remote. Choose what this iPhone may do: buttons, trackpad and keyboard, or the screen."
                 : "Pocket shows Remote once it has heard from Zenith.")
                .font(K.sans(13)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
            if known && !reachable {
                Text("Your Mac is out of reach right now, so this may be out of date.")
                    .font(K.mono(11)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
        .macCard()
    }
}

/// A capsule of choices whose ink pill slides to the selected one, like
/// Settings' appearance picker.
struct RemoteSegments<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var compact = false
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let selected = value == selection
                Button {
                    guard !selected else { return }
                    Haptics.select()
                    withAnimation(Motion.spring) { selection = value }
                } label: {
                    Text(title).font(K.sans(compact ? 13 : 14, bold: true)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? K.inverse : K.muted)
                        .frame(maxWidth: .infinity).frame(height: compact ? 36 : 38)
                        .background {
                            if selected { Capsule().fill(K.fg).matchedGeometryEffect(id: "segment", in: pill) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .surface(radius: compact ? 22 : 23)
    }
}

// MARK: - Settings

/// Settings' Remote section: how the trackpad feels, what the screen asks
/// for, which mode the tab opens on, and the Buttons grid.
struct RemoteSettingsSection: View {
    @AppStorage(RemotePrefs.speed) private var speed = RemotePrefs.defaultSpeed
    @AppStorage(RemotePrefs.naturalScrolling) private var natural = true
    @AppStorage(RemotePrefs.tapToClick) private var tapToClick = true
    @AppStorage(RemotePrefs.quality) private var quality = PocketScreenQuality.balanced
    @AppStorage(RemotePrefs.fps) private var fps = 30
    @AppStorage(RemotePrefs.startMode) private var startMode = RemotePrefs.lastUsed
    @AppStorage(RemotePrefs.buttons) private var buttons = ""
    @AppStorage(RemotePrefs.autoKeyboard) private var autoKeyboard = true
    @AppStorage(RemotePrefs.railsLeft) private var railsLeft = ""
    @AppStorage(RemotePrefs.railsRight) private var railsRight = ""
    @State private var editing = false
    @State private var editingRails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Remote").padding(.top, 22)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Pointer speed").font(K.sans(15, bold: true))
                    Spacer()
                    Text(String(format: "%.1f×", speed)).font(K.mono(11)).foregroundStyle(K.muted)
                        .contentTransition(.numericText(value: speed))
                }
                Slider(value: $speed, in: RemotePrefs.speedRange, step: 0.1).tint(K.fg)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .surface(radius: 18)
            Rows {
                Row(symbol: "arrow.up.and.down", title: "Natural scrolling", meta: "content moves with your fingers") {
                    Toggle("Natural scrolling", isOn: $natural).labelsHidden().tint(K.emerald)
                }
                Row(symbol: "hand.tap", title: "Tap to click", meta: tapToClick ? "on the trackpad" : "click with its buttons") {
                    Toggle("Tap to click", isOn: $tapToClick).labelsHidden().tint(K.emerald)
                }
                Row(symbol: "keyboard", title: "Keyboard for text fields", meta: "rises when you click one on the Mac") {
                    Toggle("Keyboard for text fields", isOn: $autoKeyboard).labelsHidden().tint(K.emerald)
                }
                Row(symbol: "rectangle.on.rectangle", title: "Opens on", meta: "the Remote tab's first mode") {
                    Menu {
                        Picker("Opens on", selection: $startMode) {
                            Text("Last used").tag(RemotePrefs.lastUsed)
                            ForEach(RemoteMode.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(RemoteMode(rawValue: startMode)?.title ?? "Last used").font(K.sans(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(K.fg)
                    }
                }
                Button { editing = true } label: {
                    Row(symbol: "square.grid.3x3", title: "Edit buttons",
                        meta: "\(RemoteButtons.decode(buttons).count) on the grid") {
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(K.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                Button { editingRails = true } label: {
                    Row(symbol: "sidebar.squares.leading", title: "Side controls",
                        meta: railsMeta, divider: false) {
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(K.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            SectionLabel(text: "Screen quality", trailing: "asked of your Mac").padding(.top, 8)
            RemoteSegments(options: PocketScreenQuality.allCases.map { ($0, $0.rawValue.capitalized) }, selection: $quality)
            RemoteSegments(options: RemotePrefs.frameRates.map { ($0, "\($0) fps") }, selection: $fps)
            Text("Remote works once it's on in Zenith → iPhone & Watch. The trackpad, keyboard and screen need the same Wi‑Fi as your Mac; buttons also work away, through the relay. Sharp and 60 fps use more of the network and battery.")
                .font(K.sans(13)).foregroundStyle(K.faint).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .sheet(isPresented: $editing) { RemoteButtonsEditor() }
        .sheet(isPresented: $editingRails) { RemoteRailsEditor() }
        .onChange(of: autoKeyboard) { RemoteSession.shared.autoKeyboardChanged() }
    }

    private var railsMeta: String {
        let left = RemoteRails.decode(railsLeft, side: .left).count, right = RemoteRails.decode(railsRight, side: .right).count
        return "\(left) \(left == 1 ? "page" : "pages") left, \(right) right, in full screen"
    }
}
