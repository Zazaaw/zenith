// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

// Zenith fork: the shield App Lock draws over a locked app's windows, and
// nothing else. One borderless pane exactly over each of the app's windows
// on the current Space, on that window's own level and ordered just above
// it, so another app's window that covers it still covers the pane; the
// pane blurs and dims what is under it and takes the clicks meant for the
// window. One card (the app's icon with a padlock, its name, Cancel and
// Unlock) in its own small panel, centred in the app's frontmost window,
// or alone in the middle of the screen when the app shows none. The card
// takes the keyboard without bringing Zenith forward (a non-activating
// panel), so typing never reaches the locked app; the menu bar, the Dock,
// the system's Touch ID and password prompt and Zenith's island all sit on
// higher levels and stay above. AppLockWindowTracker says when to look at
// the windows again; AppLockShieldPlacement decides where everything goes;
// AppLockService decides when the shield shows.

/// What the shield's card shows.
@MainActor
final class AppLockShieldModel: ObservableObject {
    /// Zenith's Face Unlock on the shield.
    enum Face: Equatable {
        case off, scanning, matched, missed

        var media: FaceUnlockIslandMedia {
            switch self {
            case .off, .scanning: return .idle
            case .matched: return .success
            case .missed: return .failure
            }
        }
    }

    /// Touch ID (or a Watch) on the shield.
    enum Touch: Equatable {
        case unavailable, ready, retry, lockedOut, paused
    }

    /// The line under the password field.
    enum Note: Equatable {
        case lookingForFace, faceMissed, touchRetry, touchLocked, wrongPassword
    }

    let name: String
    let icon: NSImage
    @Published var face: Face = .off
    @Published var touch: Touch = .unavailable
    /// The fingerprint LocalAuthentication draws for the round under way.
    @Published var touchView: NSView?
    @Published var note: Note?
    @Published var password = ""
    @Published var checking = false
    /// Waiting out the pause after a few wrong passwords.
    @Published var passwordPaused = false
    /// Bumped by each wrong password: the field shakes.
    @Published var wrongPasswords = 0
    /// Bumped when the field should take the keyboard again.
    @Published var focusRequest = 0
    @Published var unlocked = false
    /// macOS's own prompt is open (the shield couldn't check the password itself).
    @Published var systemPrompting = false
    /// Stills instead of video (the catalog).
    var stills = false

    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onRetryFace: (() -> Void)?
    /// The card took the keyboard.
    var onKeyboard: (() -> Void)?

    init(name: String, icon: NSImage) {
        self.name = name
        self.icon = icon
    }

    var touchReady: Bool { touch == .ready || touch == .retry }

    func hint(_ text: ZenithAppLockStrings) -> String {
        if unlocked { return text.unlockedHint }
        if face == .scanning { return touchReady ? text.hintFaceTouch : text.hintFace }
        return touchReady ? text.hintTouch : text.hintPassword
    }

    func noteLine(_ text: ZenithAppLockStrings) -> String? {
        switch note {
        case .lookingForFace: return text.lookingForFace
        case .faceMissed: return text.faceNotRecognized
        case .touchRetry: return text.touchRetry
        case .touchLocked: return text.touchLocked
        case .wrongPassword: return text.wrongPassword
        case nil: return nil
        }
    }
}

@MainActor
final class AppLockShieldController {
    private(set) var model: AppLockShieldModel?
    private var pid: pid_t?
    private var panes: [CGWindowID: AppLockPane] = [:]
    private var card: AppLockCardPanel?
    /// The window the card sits in, nil while it stands alone.
    private var cardHost: CGWindowID?
    private var cardMisses = 0
    private let tracker = AppLockWindowTracker()
    private var resignObserver: NSObjectProtocol?
    /// Bumped by every show and dismiss, so a late refresh of an earlier
    /// shield changes nothing.
    private var generation = 0
    private var refreshPending = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func show(_ model: AppLockShieldModel, coveringProcess pid: pid_t) {
        dismiss()
        guard !ZenithQuiet.isOn else { return } // never a pane, a card or an observer in tests or the catalog
        self.model = model
        self.pid = pid
        let card = AppLockCardPanel(model: model)
        self.card = card
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: card, queue: .main) { [weak self] _ in
            // Something took the keyboard: if the locked app put its window
            // back over a pane, the next look takes the keyboard back.
            MainActor.assumeIsolated { self?.refreshSoon() }
        }
        tracker.start(pid: pid) { [weak self] event in self?.handle(event) }
        refresh()
        takeKeyboard()
    }

    /// Takes the keyboard: typing goes to the shield, not the app under it.
    /// Never while macOS asks for Touch ID or the password: that prompt has it.
    func focus() {
        guard card != nil else { return }
        refresh()
        takeKeyboard()
    }

    func dismiss() {
        generation &+= 1
        tracker.stop()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        panes.values.forEach { $0.close() }
        panes.removeAll()
        card?.orderOut(nil)
        card?.close()
        card = nil
        cardHost = nil
        cardMisses = 0
        model = nil
        pid = nil
    }

    // MARK: Following the windows

    private func handle(_ event: AppLockWindowTracker.Event) {
        switch event {
        case .moved, .tick:
            refresh()
        case .changed:
            refreshSoon()
        case .focus:
            // The locked app focused one of its windows: the keyboard comes back.
            refreshSoon()
            takeKeyboard()
        }
    }

    /// A look now and again just after, for changes the window server
    /// finishes after it tells (coming forward, a Space, a window coming back).
    private func refreshSoon() {
        let current = generation
        if !refreshPending {
            refreshPending = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.refreshPending = false
                    guard self?.generation == current else { return }
                    self?.refresh()
                }
            }
        }
        for delay in [0.08, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard self?.generation == current else { return }
                    self?.refresh()
                }
            }
        }
    }

    /// Reads the window list once and makes the panes and the card match it.
    private func refresh() {
        guard let pid, let card, !ZenithQuiet.isOn else { return }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = AppLockShieldPlacement.windows(from: info)
        let targets = AppLockShieldPlacement.targets(in: windows, pid: pid)
        let wanted = Set(targets.map(\.id))
        for (id, pane) in panes where !wanted.contains(id) {
            pane.close()
            panes[id] = nil
        }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let host = AppLockShieldPlacement.cardHost(among: targets)
        var raised = false
        var hostReordered = false
        // Back to front, so each pane lands above its own window in turn.
        for target in targets.reversed() {
            let pane = panes[target.id] ?? AppLockPane()
            panes[target.id] = pane
            pane.update(frame: AppLockShieldPlacement.flipped(target.frame, mainDisplayHeight: mainHeight),
                        layer: target.layer, showsPadlock: target.id != host)
            // Up but missing from this Space's list twice running: the pane
            // stayed on the Space its window left (full screen, a moved
            // window). Out and in again brings it to the current one.
            pane.misses = AppLockShieldPlacement.misses(after: pane.misses, isUp: pane.isOnScreen,
                                                        isListed: Self.isListed(pane.windowNumber, in: windows))
            if pane.misses >= AppLockShieldPlacement.strandedAfter {
                pane.hide()
                pane.misses = 0
            }
            let number = pane.isOnScreen ? pane.windowNumber : nil
            if AppLockShieldPlacement.wasRaisedOver(pane: number, above: target, in: windows) { raised = true }
            if AppLockShieldPlacement.needsOrdering(pane: number, above: target, ownPID: ownPID, in: windows) {
                pane.order(above: target.id)
                if target.id == host { hostReordered = true }
            }
        }
        place(card, host: targets.first { $0.id == host }, hostReordered: hostReordered, windows: windows,
              mainHeight: mainHeight)
        // The locked app came back over its pane and took the keyboard with it.
        if raised { takeKeyboard() }
    }

    private func place(_ card: AppLockCardPanel, host: AppLockWindow?, hostReordered: Bool, windows: [AppLockWindow],
                       mainHeight: CGFloat) {
        let flip = { (rect: CGRect) in AppLockShieldPlacement.flipped(rect, mainDisplayHeight: mainHeight) }
        let screens = NSScreen.screens
        let mouse = NSEvent.mouseLocation
        // Standing alone, the card keeps its screen; it first shows where the pointer is.
        let kept = host == nil && cardHost == nil && card.isVisible ? card.screen : nil
        let around = kept ?? screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? screens.first
        let fallback = around.map { flip($0.visibleFrame) } ?? CGRect(origin: .zero, size: AppLockCardPanel.size)
        let frame = AppLockShieldPlacement.cardFrame(size: AppLockCardPanel.size, host: host?.frame,
                                                     screens: screens.map { flip($0.visibleFrame) }, fallback: fallback)
        card.place(frame: flip(frame), layer: host?.layer ?? 0)
        cardMisses = AppLockShieldPlacement.misses(after: cardMisses, isUp: card.isVisible,
                                                   isListed: Self.isListed(card.number, in: windows))
        if cardMisses >= AppLockShieldPlacement.strandedAfter {
            card.orderOut(nil)
            cardMisses = 0
        }
        let hostChanged = host?.id != cardHost
        cardHost = host?.id
        if let host, let hostPane = panes[host.id], let paneNumber = hostPane.windowNumber, hostPane.isOnScreen {
            // Just above the host's pane, with nothing but Zenith's own between.
            let paneEntry = AppLockWindow(id: paneNumber, pid: ownPID, frame: host.frame, layer: host.layer, alpha: 1)
            if hostChanged || hostReordered || !card.isVisible
                || AppLockShieldPlacement.needsOrdering(pane: card.number, above: paneEntry, ownPID: ownPID, in: windows) {
                card.order(.above, relativeTo: Int(paneNumber))
            }
        } else if host == nil, hostChanged || !card.isVisible {
            card.orderFrontRegardless()
        }
    }

    private static func isListed(_ number: CGWindowID?, in windows: [AppLockWindow]) -> Bool {
        guard let number else { return false }
        return windows.contains { $0.id == number }
    }

    /// The card becomes the key window without Zenith coming forward. If
    /// macOS will not hand a background app's panel the keyboard, Zenith
    /// comes forward for it, which still leaves the locked app's windows
    /// under their panes.
    private func takeKeyboard() {
        guard let card, card.isVisible, model?.systemPrompting != true else { return }
        card.makeKey()
        model?.focusRequest += 1
        model?.onKeyboard?()
        let current = generation
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == current, let card = self.card, card.isVisible,
                      self.model?.systemPrompting != true, !card.isKeyWindow else { return }
                NSApp.activate(ignoringOtherApps: true)
                card.makeKey()
            }
        }
    }
}

// MARK: - A pane over one window

/// The pane's window: borderless, clear and never key, so a click on it
/// leaves the keyboard with the card and does not bring Zenith forward. It
/// takes the clicks meant for the window under it.
final class AppLockPanePanel: OverlayPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // A window partly off screen keeps its frame; AppKit would pull the pane back on screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// No Space flag: the pane stays on the Space it was ordered on, with its
    /// window, and may join a full-screen app's Space.
    static let behavior: NSWindow.CollectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        AppLockPanePanel.configure(self)
    }

    /// What the panes and the card share.
    static func configure(_ panel: NSPanel) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .normal
        panel.collectionBehavior = behavior
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.isMovable = false
    }
}

/// One pane, kept by the controller while its window is on screen.
@MainActor
final class AppLockPane {
    private let panel = AppLockPanePanel()
    private let content = AppLockPaneView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    /// Refreshes in a row the pane was up but not in the on-screen list.
    var misses = 0

    init() {
        content.autoresizingMask = [.width, .height]
        panel.contentView = content
    }

    var windowNumber: CGWindowID? { panel.windowNumber > 0 ? CGWindowID(panel.windowNumber) : nil }
    var isOnScreen: Bool { panel.isVisible }

    /// Cheap when nothing changed: called on every refresh.
    func update(frame: CGRect, layer: Int, showsPadlock: Bool) {
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let level = NSWindow.Level(rawValue: layer)
        if panel.level != level { panel.level = level }
        content.showsPadlock = showsPadlock
    }

    /// Just above its window: under anything that covers it.
    func order(above target: CGWindowID) {
        panel.order(.above, relativeTo: Int(target))
    }

    func hide() {
        panel.orderOut(nil)
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }
}

/// The pane's picture: the system's behind-window blur, a frost and a dim
/// over it so even large text stays unreadable, and a small padlock on
/// every window but the one holding the card. Corners a little inside the
/// window's own.
final class AppLockPaneView: NSView {
    private let effect = NSVisualEffectView()
    private let tint = NSView()
    private let padlock = NSHostingView(rootView: AppLockPadlockBadge(size: 40))

    var showsPadlock = true {
        didSet { if showsPadlock != oldValue { padlock.isHidden = !showsPadlock } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let radius = AppLockShieldPlacement.cornerRadius
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        effect.material = .fullScreenUI
        effect.blendingMode = .behindWindow
        effect.state = .active // the app in front is the locked one, never Zenith
        effect.maskImage = Self.roundedMask(radius: radius)
        effect.frame = bounds
        effect.autoresizingMask = [.width, .height]
        addSubview(effect)
        tint.wantsLayer = true
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
        let side: CGFloat = 52
        padlock.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        padlock.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        addSubview(padlock)
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    /// The window's background colour as a frost, darkened: the old
    /// full-screen shield's dim, now on the window alone.
    private func updateTint() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var color = NSColor.black.withAlphaComponent(0.4).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let base = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? (dark ? .black : .white)
            let dimmed = base.blended(withFraction: dark ? 0.45 : 0.2, of: .black) ?? base
            color = dimmed.withAlphaComponent(dark ? 0.55 : 0.45).cgColor
        }
        tint.layer?.backgroundColor = color
    }

    /// A stretchable rounded rectangle, the way NSVisualEffectView rounds a
    /// behind-window blur.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

// MARK: - The card

/// The card's own panel: borderless, clear around the card, and able to be
/// the key window without making Zenith the active app. Every key goes
/// here, none to the locked app: Esc cancels, Return unlocks, Tab moves
/// between the buttons, and the rest (shortcuts included) is dropped.
final class AppLockCardPanel: OverlayPanel {
    /// Room for the card at its tallest and its shadow.
    static let size = CGSize(width: 440, height: 540)

    private let onKey: @MainActor (AppLockShieldKey) -> Void

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    @MainActor
    init(model: AppLockShieldModel) {
        onKey = { [weak model] key in
            switch key {
            case .cancel: model?.onCancel?()
            case .unlock: model?.onSubmit?()
            case .pass, .swallow: break
            }
        }
        super.init(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        AppLockPanePanel.configure(self)
        becomesKeyOnlyIfNeeded = false
        let hosting = NSHostingView(rootView: AppLockShieldCard(model: model, text: ZenithStrings.appLock(.enUS))
            .frame(maxWidth: .infinity, maxHeight: .infinity))
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        hosting.autoresizingMask = [.width, .height]
        contentView = hosting
    }

    var number: CGWindowID? { windowNumber > 0 ? CGWindowID(windowNumber) : nil }

    func place(frame: CGRect, layer: Int) {
        if self.frame != frame { setFrame(frame, display: false) }
        let level = NSWindow.Level(rawValue: layer)
        if self.level != level { self.level = level }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true } // the card's own buttons
        // Zenith has no Edit menu: the field's paste and select all, by hand.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, firstResponder is NSText,
           let action = Self.editAction(event.charactersIgnoringModifiers) {
            NSApp.sendAction(action, to: nil, from: self)
            return true
        }
        let key = AppLockShieldKey.action(keyCode: event.keyCode)
        guard key != .pass else { return false }
        onKey(key)
        return true
    }

    private static func editAction(_ key: String?) -> Selector? {
        switch key {
        case "v": return #selector(NSText.paste(_:))
        case "a": return #selector(NSText.selectAll(_:))
        case "x": return #selector(NSText.cut(_:))
        case "z": return Selector(("undo:"))
        default: return nil
        }
    }

    override func keyDown(with event: NSEvent) {
        let key = AppLockShieldKey.action(keyCode: event.keyCode)
        if key == .pass { return super.keyDown(with: event) }
        onKey(key)
    }

    override func cancelOperation(_ sender: Any?) {
        onKey(.cancel)
    }
}

/// The card, as Apple's own apps lock: the app's icon with a padlock, "Name
/// Is Locked", a line on how to unlock, Glance's Face ID animation while
/// Face Unlock looks, and the password field with the Touch ID fingerprint
/// at its end (touch the sensor, no prompt). Cancel hides the app.
struct AppLockShieldCard: View {
    @ObservedObject var model: AppLockShieldModel
    let text: ZenithAppLockStrings
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 340

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: model.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 72, height: 72)
                AppLockPadlockBadge(size: 28, open: model.unlocked)
                    .offset(x: 5, y: 4)
            }
            .accessibilityHidden(true)
            Text(text.lockedTitle(model.name))
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 14)
            Text(model.hint(text))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .contentTransition(.opacity)
            if model.face != .off {
                faceTile
                    .padding(.top, 18)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
            passwordField
                .padding(.top, 18)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: model.wrongPasswords) { field, x in
                    field.offset(x: x)
                } keyframes: { [travel = reduceMotion ? CGFloat(0) : 1] _ in
                    // A wrong password: side to side, as macOS's login does.
                    KeyframeTrack {
                        for x in [-8, 7, -5, 4, -2, 0] as [CGFloat] { CubicKeyframe(x * travel, duration: 0.065) }
                    }
                }
            Text(model.noteLine(text) ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(model.note == .wrongPassword ? ZenithStatus.warning : .secondary)
                .lineLimit(1)
                .frame(height: 16)
                .padding(.top, 8)
                .contentTransition(.opacity)
                .accessibilityHidden(model.note == nil)
            Button(text.cancel) { model.onCancel?() }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                .padding(.top, 6)
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .frame(width: Self.width)
        // The desktop's blur behind the card, opaque to the card's own
        // shadow (a SwiftUI material would show the shadow through it).
        .background(AppLockCardMaterial(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 28, y: 12)
        .animation(reduceMotion ? nil : IslandMotion.smooth(0.35), value: model.face)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.note)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.unlocked)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.lockedTitle(model.name))
        .onAppear { fieldFocused = true }
        .onChange(of: model.focusRequest) { _, _ in fieldFocused = true }
    }

    /// Glance's Face ID animation in a small dark tile, like the island it
    /// plays in on the lock screen. After a miss, a click looks again.
    private var faceTile: some View {
        Button { model.onRetryFace?() } label: {
            FaceUnlockMediaView(media: model.face.media, plays: true, still: model.stills)
                .frame(width: 76, height: 76)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.face != .missed)
        .help(model.face == .missed ? text.faceTryAgain : "")
        .accessibilityLabel(model.face == .missed ? text.faceTryAgain : text.lookingForFace)
    }

    /// The Mac password, with the arrow once something is typed and the
    /// Touch ID fingerprint at the end while it waits for a finger.
    private var passwordField: some View {
        HStack(spacing: 8) {
            SecureField(text.passwordPlaceholder, text: $model.password)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($fieldFocused)
                .focusEffectDisabled()
                .onSubmit { model.onSubmit?() }
                .disabled(model.unlocked || model.passwordPaused || model.systemPrompting)
                .accessibilityLabel(text.passwordPlaceholder)
            if model.checking {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 18, height: 18)
            } else if !model.password.isEmpty {
                Button { model.onSubmit?() } label: {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text.unlock)
                .transition(.scale.combined(with: .opacity))
            }
            if let view = model.touchView, model.touchReady {
                AppLockTouchIDGlyph(view: view)
                    .frame(width: 18, height: 18)
                    .accessibilityLabel(text.touchIDLabel)
                    .transition(.opacity)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(width: 250, height: 36)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.quaternary.opacity(0.7))
                AppLockFieldRing(width: 1.5)
                    .fill(Color.accentColor.opacity(fieldFocused ? 0.7 : 0), style: FillStyle(eoFill: true))
            }
        }
        // The text field's own focus ring is wider than the field and gets
        // cut at its ends; the field's border above shows the focus instead.
        .focusEffectDisabled()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.password.isEmpty)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.checking)
    }
}

/// The card's backdrop: the system's behind-window blur, rounded on its own
/// layer (SwiftUI's clip doesn't reach a behind-window effect).
private struct AppLockCardMaterial: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The password field's focus ring: a capsule band `width` wide, filled
/// (a stroked capsule left flat slivers at its ends).
struct AppLockFieldRing: Shape {
    var width: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: rect.height / 2, height: rect.height / 2))
        let inner = rect.insetBy(dx: width, dy: width)
        path.addRoundedRect(in: inner, cornerSize: CGSize(width: inner.height / 2, height: inner.height / 2))
        return path
    }
}

/// LocalAuthentication's fingerprint for the round under way: the view
/// paired with the round's context, swapped in when a new round starts.
struct AppLockTouchIDGlyph: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        place(in: host)
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {
        guard host.subviews.first !== view else { return }
        place(in: host)
    }

    private func place(in host: NSView) {
        host.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        // Its own size (16 pt at .mini), centred.
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
    }
}

/// A round padlock badge: the shield's mark, also on the Settings stage.
struct AppLockPadlockBadge: View {
    var size: CGFloat = 34
    var open = false

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.78)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
            Image(systemName: open ? "lock.open.fill" : "lock.fill")
                .font(.system(size: size * 0.48, weight: .bold))
                .foregroundStyle(Color(red: 0.2, green: 0.26, blue: 0.42))
                .contentTransition(.symbolEffect(.replace.downUp))
        }
        .frame(width: size, height: size)
    }
}
