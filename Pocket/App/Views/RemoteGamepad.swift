// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI

// MARK: - Layouts

/// Which Mac keys the gamepad holds: WASD for most PC games, the arrows
/// (with Z X C) for older and browser games.
enum RemoteGamepadLayout: String, CaseIterable, Identifiable {
    case wasd, arrows

    var id: String { rawValue }
    var title: String { self == .wasd ? "WASD" : "Arrows" }

    /// Up, left, down, right.
    var pad: (up: PocketRemoteKey, left: PocketRemoteKey, down: PocketRemoteKey, right: PocketRemoteKey) {
        switch self {
        case .wasd: return (.character("w"), .character("a"), .character("s"), .character("d"))
        case .arrows: return (.up, .left, .down, .right)
        }
    }

    /// The face buttons: bottom, right, left, top.
    var face: [RemoteGamepadButton] {
        switch self {
        case .wasd:
            return [RemoteGamepadButton(key: .space, label: "Space"), RemoteGamepadButton(key: .character("e"), label: "E"),
                    RemoteGamepadButton(key: .character("f"), label: "F"), RemoteGamepadButton(key: .character("r"), label: "R")]
        case .arrows:
            return [RemoteGamepadButton(key: .character("z"), label: "Z"), RemoteGamepadButton(key: .character("x"), label: "X"),
                    RemoteGamepadButton(key: .character("c"), label: "C"), RemoteGamepadButton(key: .space, label: "Space")]
        }
    }

    /// The shoulders: left, right.
    var shoulders: [RemoteGamepadButton] {
        switch self {
        case .wasd:
            return [RemoteGamepadButton(key: .character("q"), label: "Q"), RemoteGamepadButton(key: .tab, label: "Tab")]
        case .arrows:
            return [RemoteGamepadButton(key: .character("a"), label: "A"), RemoteGamepadButton(key: .character("s"), label: "S")]
        }
    }
}

struct RemoteGamepadButton: Hashable {
    let key: PocketRemoteKey
    let label: String
}

/// Which pad keys a finger at `offset` from the pad's middle holds: eight
/// ways, nothing inside the dead zone.
enum RemoteGamepadPad {
    static let deadZone: CGFloat = 16

    struct Held: OptionSet, Hashable {
        let rawValue: UInt8
        static let up = Held(rawValue: 1), left = Held(rawValue: 2), down = Held(rawValue: 4), right = Held(rawValue: 8)
    }

    static func held(_ offset: CGSize) -> Held {
        let distance = hypot(offset.width, offset.height)
        guard distance > deadZone else { return [] }
        // Eight sectors of 45°, starting to the right, y down.
        let angle = atan2(-offset.height, offset.width)
        let sector = Int(((angle + .pi * 2 + .pi / 8).truncatingRemainder(dividingBy: .pi * 2)) / (.pi / 4)) % 8
        switch sector {
        case 0: return .right
        case 1: return [.up, .right]
        case 2: return .up
        case 3: return [.up, .left]
        case 4: return .left
        case 5: return [.down, .left]
        case 6: return .down
        default: return [.down, .right]
        }
    }
}

// MARK: - The mode

/// The Gamepad mode: which keys, then the controller itself, full screen
/// and sideways.
struct GamepadPanel: View {
    @Environment(PocketModel.self) private var model
    let session: RemoteSession
    @AppStorage(RemotePrefs.gamepadLayout) private var layout = RemoteGamepadLayout.wasd
    @State private var playing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "gamecontroller.fill").font(.system(size: 28, weight: .semibold)).foregroundStyle(K.fg)
                Text("Your iPhone as a controller").font(K.sans(20, bold: true))
                Text("A pad on the left, buttons on the right. Each holds a key on your Mac for as long as your finger stays, as games expect.")
                    .font(K.sans(14)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(radius: 22)
            SectionLabel(text: "Keys")
            RemoteSegments(options: RemoteGamepadLayout.allCases.map { ($0, $0.title) }, selection: $layout)
            Text(summary).font(K.mono(11)).foregroundStyle(K.faint).padding(.horizontal, 4)
            Spacer(minLength: 0)
            PillButton(title: "Start", primary: true) {
                session.fullScreen = true
                playing = true
            }
            .disabled(!session.isReady)
        }
        .onChange(of: playing) { _, shown in if !shown { session.fullScreen = false } }
        .fullScreenCover(isPresented: $playing) {
            GamepadFullView(session: session, layout: layout).environment(model)
        }
    }

    private var summary: String {
        let pad = layout.pad
        let keys = [pad.up, pad.left, pad.down, pad.right].map(\.label).joined(separator: " ")
        return "pad " + keys + " · buttons " + (layout.face + layout.shoulders).map(\.label).joined(separator: " ") + " · ⇧"
    }
}

/// The controller, filling the phone sideways: the pad, the face buttons,
/// the shoulders, Shift to run, and Esc and Return between them. Every
/// key let go when it leaves.
struct GamepadFullView: View {
    let session: RemoteSession
    let layout: RemoteGamepadLayout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var held: RemoteGamepadPad.Held = []
    @State private var thumb: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let pad = min(190, size.height * 0.56)
            ZStack {
                K.bg.ignoresSafeArea()
                HStack(alignment: .center, spacing: 0) {
                    VStack(spacing: 16) {
                        GamepadKey(session: session, button: layout.shoulders[0], wide: true)
                        dpad(size: pad)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            GlassIcon(symbol: "xmark", label: "Close") { close() }
                            Text(layout.title).font(K.sans(13, bold: true)).foregroundStyle(K.muted)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {
                            GamepadKey(session: session, button: RemoteGamepadButton(key: .escape, label: "esc"), small: true)
                            GamepadKey(session: session, button: RemoteGamepadButton(key: .return, label: "↩"), small: true)
                        }
                        GamepadModifierKey(session: session, modifier: .shift, label: "⇧ Shift")
                    }
                    .padding(.vertical, 18)
                    .frame(width: 150)
                    VStack(spacing: 16) {
                        GamepadKey(session: session, button: layout.shoulders[1], wide: true)
                        face(size: pad)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .remoteFullScreen(.landscape)
        .onDisappear { release() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { release() } }
    }

    // MARK: The pad

    private func dpad(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(K.card).overlay(Circle().strokeBorder(K.border, lineWidth: 1))
            ForEach(Array(arrows.enumerated()), id: \.offset) { _, arrow in
                Image(systemName: arrow.symbol).font(.system(size: 18, weight: .bold))
                    .foregroundStyle(held.contains(arrow.held) ? K.fg : K.faint)
                    .offset(x: arrow.x * size * 0.34, y: arrow.y * size * 0.34)
            }
            Circle().fill(K.fg.opacity(0.12)).frame(width: size * 0.36, height: size * 0.36)
                .offset(thumb)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let offset = CGSize(width: value.location.x - size / 2, height: value.location.y - size / 2)
                    let reach = size * 0.32, distance = hypot(offset.width, offset.height)
                    thumb = distance > reach ? CGSize(width: offset.width / distance * reach, height: offset.height / distance * reach) : offset
                    set(RemoteGamepadPad.held(offset))
                }
                .onEnded { _ in
                    withAnimation(Motion.spring) { thumb = .zero }
                    set([])
                }
        )
        .accessibilityLabel("Pad")
    }

    private var arrows: [(symbol: String, held: RemoteGamepadPad.Held, x: CGFloat, y: CGFloat)] {
        [("chevron.up", .up, 0, -1), ("chevron.left", .left, -1, 0), ("chevron.down", .down, 0, 1), ("chevron.right", .right, 1, 0)]
    }

    private func set(_ next: RemoteGamepadPad.Held) {
        guard next != held else { return }
        let pad = layout.pad
        let keys: [(RemoteGamepadPad.Held, PocketRemoteKey)] = [(.up, pad.up), (.left, pad.left), (.down, pad.down), (.right, pad.right)]
        for (direction, key) in keys where held.contains(direction) && !next.contains(direction) {
            session.hold(key, down: false)
        }
        for (direction, key) in keys where next.contains(direction) && !held.contains(direction) {
            session.hold(key, down: true)
        }
        if !next.isEmpty { Haptics.select() }
        held = next
    }

    // MARK: The buttons

    private func face(size: CGFloat) -> some View {
        let buttons = layout.face
        let step = size * 0.33
        return ZStack {
            GamepadKey(session: session, button: buttons[0]).offset(y: step)
            GamepadKey(session: session, button: buttons[1]).offset(x: step)
            GamepadKey(session: session, button: buttons[2]).offset(x: -step)
            GamepadKey(session: session, button: buttons[3]).offset(y: -step)
        }
        .frame(width: size, height: size)
    }

    private func release() {
        set([])
        session.releaseHeld()
    }

    private func close() {
        release()
        RemoteOrientation.allow(.portrait)
        dismiss()
    }
}

/// A round key held for as long as a finger stays on it.
private struct GamepadKey: View {
    let session: RemoteSession
    let button: RemoteGamepadButton
    var wide = false
    var small = false
    @State private var down = false

    var body: some View {
        let width: CGFloat = wide ? 120 : small ? 56 : 62, height: CGFloat = wide ? 44 : small ? 40 : 62
        let shape = RoundedRectangle(cornerRadius: height / 2, style: .continuous)
        Text(button.label).font(K.sans(button.label.count > 2 ? 13 : 17, bold: true))
            .foregroundStyle(down ? K.inverse : K.fg)
            .frame(width: width, height: height)
            .background(down ? K.fg : K.card, in: shape)
            .overlay(shape.strokeBorder(down ? .clear : K.border, lineWidth: 1))
            .scaleEffect(down ? 0.94 : 1)
            .animation(Motion.quick, value: down)
            .contentShape(shape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        Haptics.tap()
                        session.hold(button.key, down: true)
                    }
                    .onEnded { _ in
                        down = false
                        session.hold(button.key, down: false)
                    }
            )
            .onDisappear { if down { down = false; session.hold(button.key, down: false) } }
            .accessibilityLabel(button.label)
            .accessibilityAddTraits(.isButton)
    }
}

/// Shift (or another modifier) held while a finger stays on it.
private struct GamepadModifierKey: View {
    let session: RemoteSession
    let modifier: PocketModifiers
    let label: String
    @State private var down = false

    var body: some View {
        let shape = Capsule()
        Text(label).font(K.sans(14, bold: true))
            .foregroundStyle(down ? K.inverse : K.fg)
            .frame(width: 120, height: 44)
            .background(down ? K.fg : K.card, in: shape)
            .overlay(shape.strokeBorder(down ? .clear : K.border, lineWidth: 1))
            .contentShape(shape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        Haptics.tap()
                        session.holdModifier(modifier, down: true)
                    }
                    .onEnded { _ in
                        down = false
                        session.holdModifier(modifier, down: false)
                    }
            )
            .onDisappear { if down { down = false; session.holdModifier(modifier, down: false) } }
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
    }
}
