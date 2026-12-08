// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UIKit

/// The Keyboard mode: the iOS keyboard types on the Mac, and a row of the
/// keys it lacks (esc, tab, the arrows) with ⌘ ⌥ ⌃ ⇧ that hold for the next
/// key or character. The row also rides on top of the keyboard while it's up.
struct KeyboardPanel: View {
    let session: RemoteSession

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("TYPED").font(K.sans(10, bold: true)).tracking(1).foregroundStyle(K.faint)
                    Spacer()
                    if !session.typed.isEmpty {
                        Button("Clear") { session.clearEcho() }
                            .font(K.sans(12, bold: true)).foregroundStyle(K.muted)
                            .buttonStyle(PressStyle(haptic: true))
                    }
                }
                .frame(height: 20)
                Group {
                    if session.typed.isEmpty {
                        Text("What you type goes to the app in front on your Mac.")
                            .font(K.sans(15)).foregroundStyle(K.muted)
                    } else {
                        Text(session.typed).font(K.mono(17, .medium)).foregroundStyle(K.fg)
                            .lineLimit(4).truncationMode(.head)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture { session.showKeyboard(true) }
                Button {
                    session.showKeyboard(!session.keyboardUp)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: session.keyboardUp ? "keyboard.chevron.compact.down" : "keyboard")
                            .font(.system(size: 14, weight: .semibold))
                        Text(session.keyboardUp ? "Hide keyboard" : "Show keyboard").font(K.sans(15, bold: true))
                    }
                    .foregroundStyle(K.inverse)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(K.fg, in: Capsule())
                    .contentShape(Capsule())
                }
                .pressable()
                .disabled(!session.isReady)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .surface(radius: 22)
            HStack(spacing: 8) {
                RemoteToolButton(symbol: session.dictation.listening ? "stop.fill" : "mic.fill",
                                 title: session.dictation.listening ? "Stop" : "Dictate",
                                 on: session.dictation.listening) { session.toggleDictation() }
                RemoteToolButton(symbol: "arrow.up.doc.on.clipboard", title: "To Mac", on: false) { session.sendClipboard() }
                RemoteToolButton(symbol: "arrow.down.doc", title: "From Mac", on: false) { session.fetchClipboard() }
            }
            .disabled(!session.isReady)
            RemoteKeyRows(session: session)
        }
        .remoteKeyboard(session, active: !session.fullScreen)
        .onDisappear { if !session.fullScreen { session.showKeyboard(false) } }
    }
}

/// esc, tab and the arrows on top, the modifiers under them.
struct RemoteKeyRows: View {
    let session: RemoteSession

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                RemoteKeyCap(session: session, key: .escape, title: "esc")
                RemoteKeyCap(session: session, key: .tab, title: "⇥")
                RemoteKeyCap(session: session, key: .delete, title: "⌫")
                RemoteKeyCap(session: session, key: .return, title: "↩")
            }
            HStack(spacing: 8) {
                RemoteKeyCap(session: session, key: .left, title: "←")
                RemoteKeyCap(session: session, key: .up, title: "↑")
                RemoteKeyCap(session: session, key: .down, title: "↓")
                RemoteKeyCap(session: session, key: .right, title: "→")
            }
            HStack(spacing: 8) {
                ForEach(RemoteModifierCap.order, id: \.title) { item in
                    RemoteModifierCap(session: session, modifier: item.modifier, title: item.title, name: item.name)
                }
            }
        }
    }
}

/// The row on top of the iOS keyboard: modifiers first, then the keys.
struct RemoteKeyAccessory: View {
    let session: RemoteSession

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(RemoteModifierCap.order, id: \.title) { item in
                    RemoteModifierCap(session: session, modifier: item.modifier, title: item.title, name: item.name, compact: true)
                }
                Rectangle().fill(K.border).frame(width: 1, height: 22).padding(.horizontal, 2)
                RemoteKeyCap(session: session, key: .escape, title: "esc", compact: true)
                RemoteKeyCap(session: session, key: .tab, title: "⇥", compact: true)
                RemoteKeyCap(session: session, key: .left, title: "←", compact: true)
                RemoteKeyCap(session: session, key: .up, title: "↑", compact: true)
                RemoteKeyCap(session: session, key: .down, title: "↓", compact: true)
                RemoteKeyCap(session: session, key: .right, title: "→", compact: true)
                Button {
                    Haptics.tap()
                    session.toggleDictation()
                } label: {
                    Image(systemName: session.dictation.listening ? "stop.fill" : "mic.fill").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(session.dictation.listening ? K.red : K.fg)
                        .frame(width: 44, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityLabel(session.dictation.listening ? "Stop dictation" : "Dictate")
                Button {
                    Haptics.tap()
                    session.showKeyboard(false)
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(K.fg)
                        .frame(width: 44, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityLabel("Hide keyboard")
            }
            .padding(.horizontal, 10)
        }
        .scrollIndicators(.hidden)
        .frame(height: 52)
        .foregroundStyle(K.fg)
    }
}

struct RemoteKeyCap: View {
    let session: RemoteSession
    let key: PocketRemoteKey
    let title: String
    var compact = false

    var body: some View {
        Button {
            session.key(key)
        } label: {
            Text(title).font(key == .escape ? K.sans(14, bold: true) : .system(size: 17, weight: .semibold))
                .foregroundStyle(K.fg)
                .frame(minWidth: compact ? 44 : nil, maxWidth: compact ? nil : .infinity)
                .frame(height: compact ? 38 : 46)
                .background(K.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(K.border, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .pressable()
        .disabled(!session.isReady)
        .accessibilityLabel(session.armed.isEmpty ? key.name : session.armed.label + " " + key.name)
    }
}

/// ⌘ ⌥ ⌃ ⇧: a tap arms it for the next key or character, a second tap lets go.
struct RemoteModifierCap: View {
    static let order = RemoteModifierKeys.order

    let session: RemoteSession
    let modifier: PocketModifiers
    let title: String
    let name: String
    var compact = false

    var body: some View {
        let on = session.armed.contains(modifier)
        Button {
            Haptics.select()
            if on { session.armed.remove(modifier) } else { session.armed.insert(modifier) }
        } label: {
            Text(title).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? K.inverse : K.fg)
                .frame(minWidth: compact ? 44 : nil, maxWidth: compact ? nil : .infinity)
                .frame(height: compact ? 38 : 46)
                .background(on ? K.fg : K.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? .clear : K.border, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .animation(Motion.quick, value: on)
        }
        .buttonStyle(PressStyle(haptic: false))
        .disabled(!session.isReady)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The keyboard itself

/// A view that takes the iOS keyboard's keystrokes without holding any text:
/// each character goes to the Mac as it's typed, and delete always reaches
/// the Mac (there is always "text" to delete).
final class KeyCatcherView: UIView, UIKeyInput {
    var session: RemoteSession?
    /// Only the catcher of the view in front takes the keyboard; one under a
    /// full-screen cover lets it go without saying it went.
    var active = true
    var onFocus: ((Bool) -> Void)?
    private var accessory: UIView?
    private var host: UIHostingController<RemoteKeyAccessory>?

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default
    var returnKeyType: UIReturnKeyType = .default
    /// A password field on the Mac: the keyboard neither suggests nor learns.
    var isSecureTextEntry = false

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }

    func insertText(_ text: String) { session?.type(text) }
    func deleteBackward() { session?.deleteBackward() }

    override var inputAccessoryView: UIView? {
        if accessory == nil, let session {
            let host = UIHostingController(rootView: RemoteKeyAccessory(session: session))
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            let container = UIView(frame: CGRect(x: 0, y: 0, width: bounds.width, height: 56))
            container.autoresizingMask = .flexibleWidth
            container.backgroundColor = .clear
            container.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: container.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            self.host = host
            accessory = container
        }
        // The keyboard's window doesn't follow the app's Light or Dark.
        accessory?.overrideUserInterfaceStyle = traitCollection.userInterfaceStyle
        return accessory
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocus?(false) }
        return resigned
    }
}

/// Takes the iOS keyboard while `session.keyboardUp` and `active`.
struct KeyCatcher: UIViewRepresentable {
    let session: RemoteSession
    var active = true

    func makeUIView(context: Context) -> KeyCatcherView {
        let view = KeyCatcherView()
        view.session = session
        return view
    }

    func updateUIView(_ view: KeyCatcherView, context: Context) {
        let session = session
        view.active = active
        view.onFocus = { [weak view] focused in
            guard let view, view.active, !focused, session.keyboardUp else { return }
            session.keyboardDismissed()
        }
        let secure = session.typingFocus?.secure ?? false
        if view.isSecureTextEntry != secure {
            view.isSecureTextEntry = secure
            if view.isFirstResponder { view.reloadInputViews() }
        }
        let wanted = active && session.keyboardUp
        if wanted, !view.isFirstResponder {
            Task { if view.window != nil, view.active, session.keyboardUp, !view.isFirstResponder { _ = view.becomeFirstResponder() } }
        } else if !wanted, view.isFirstResponder {
            _ = view.resignFirstResponder()
        }
    }

    static func dismantleUIView(_ view: KeyCatcherView, coordinator: ()) {
        view.onFocus = nil
        if view.isFirstResponder { _ = view.resignFirstResponder() }
    }
}

extension View {
    /// The Remote keyboard's catcher behind this view: the iOS keyboard
    /// rises over it while `session.keyboardUp` and `active`.
    func remoteKeyboard(_ session: RemoteSession, active: Bool) -> some View {
        background { KeyCatcher(session: session, active: active).frame(width: 1, height: 1).opacity(0.01) }
    }
}

/// A wide key under the typed text: dictation and the clipboard.
struct RemoteToolButton: View {
    let symbol: String
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(title).font(K.sans(13, bold: true)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? K.inverse : K.fg)
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(on ? K.fg : K.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? .clear : K.border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .animation(Motion.quick, value: on)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(title)
    }
}

/// While dictating into the Mac: what's heard so far, at the top.
struct RemoteDictationBadge: View {
    let session: RemoteSession

    var body: some View {
        if session.dictation.listening {
            HStack(spacing: 8) {
                Circle().fill(K.red).frame(width: 8, height: 8)
                    .symbolEffect(.pulse)
                Text(session.dictation.transcript.isEmpty ? "Listening… it's typed on your Mac when you stop."
                     : session.dictation.transcript)
                    .font(K.sans(13, bold: true)).foregroundStyle(K.fg)
                    .lineLimit(2).truncationMode(.head)
                Button {
                    Haptics.tap()
                    session.toggleDictation()
                } label: {
                    Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(K.red)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityLabel("Stop dictation")
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
            .glassEffect(.regular, in: Capsule())
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

extension View {
    /// What's heard while dictating into the Mac, over the top of this view.
    func remoteDictation(_ session: RemoteSession) -> some View {
        overlay(alignment: .top) {
            RemoteDictationBadge(session: session)
                .animation(Motion.spring, value: session.dictation.listening)
        }
    }
}
