// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Combine
import SwiftUI

// Zenith fork: puts the chosen widgets on the desktop, one borderless window
// each, just above the wallpaper and under the icons, ignoring the mouse.
// While they show, it keeps the data they draw running (music, lyrics,
// weather, WakaTime, the system monitor) and lets it all go when they
// leave, the screen sleeps or the Mac locks.

@MainActor
final class DesktopWidgetsService: ObservableObject {
    static let shared = DesktopWidgetsService()

    @Published private(set) var isArranging = false

    private var started = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var windows: [DesktopWidgetKind: DesktopWidgetPanel] = [:]
    private var hosts: [DesktopWidgetKind: DesktopWidgetHost] = [:]
    private var applied: (size: DesktopWidgetSize, layout: [DesktopWidgetKind: DesktopWidgetPlacement], visible: CGRect)?
    private var held: Set<DesktopWidgetKind> = []
    private var playbackWatch: AnyCancellable?
    private var hud: NSPanel?
    private var displaysAsleep = false
    private var locked = false

    private init() {}

    static func launch() {
        guard !ZenithQuiet.isOn else { return }
        shared.start()
    }

    private func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        observe(center, UserDefaults.didChangeNotification) { $0.syncSoon() }
        observe(center, NSApplication.didChangeScreenParametersNotification) { $0.syncSoon(force: true) }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true; $0.syncSoon() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false; $0.syncSoon() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.locked = true; $0.syncSoon() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.locked = false; $0.syncSoon() }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true; $0.syncSoon() }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false; $0.syncSoon() }
        syncSoon()
    }

    private var syncPending = false
    private var syncForced = false

    /// Syncs on the next turn of the run loop, once for any number of
    /// changes. A defaults change can be posted from inside a SwiftUI update
    /// (a framework registering its defaults while text lays out); moving a
    /// widget's window right then re-enters SwiftUI's graph, which aborts.
    private func syncSoon(force: Bool = false) {
        syncForced = syncForced || force
        guard !syncPending else { return }
        syncPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let force = self.syncForced
                self.syncPending = false
                self.syncForced = false
                self.sync(force: force)
            }
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping (DesktopWidgetsService) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }

    // MARK: Sync

    /// The widgets the preferences ask for, while the screen is awake and
    /// unlocked. Cheap when nothing changed: it runs on every defaults change.
    private var wanted: [DesktopWidgetKind] {
        guard !ZenithQuiet.isOn, DesktopWidgetsSettings.isEnabled(), !displaysAsleep, !locked else { return [] }
        return DesktopWidgetsSettings.kinds()
    }

    func sync(force: Bool = false) {
        let kinds = wanted
        if kinds.isEmpty, isArranging { finishArranging(save: false) }
        for kind in windows.keys where !kinds.contains(kind) {
            windows[kind]?.orderOut(nil)
            windows[kind] = nil
            hosts[kind] = nil
        }
        guard let screen = NSScreen.screens.first else { return hold(Set(kinds)) }
        let size = DesktopWidgetsSettings.size()
        let layout = DesktopWidgetsSettings.placements()
        let visible = screen.visibleFrame
        let added = kinds.filter { windows[$0] == nil }
        for kind in added { makeWindow(kind) }
        let changed = force || !added.isEmpty || applied?.size != size || applied?.layout != layout
            || applied?.visible != visible
        if changed, !isArranging {
            for kind in kinds { place(kind, size: size, layout: layout, visible: visible) }
            applied = (size, layout, visible)
        }
        hold(Set(kinds))
    }

    private func makeWindow(_ kind: DesktopWidgetKind) {
        let placement = DesktopWidgetsSettings.placement(for: kind)
        let host = DesktopWidgetHost(kind: kind, scale: DesktopWidgetsSettings.size().scale, trailing: placement.trailing)
        let panel = DesktopWidgetPanel(host: host)
        hosts[kind] = host
        windows[kind] = panel
        host.arranging = isArranging
        panel.setArranging(isArranging)
        panel.orderFrontRegardless()
    }

    private func place(_ kind: DesktopWidgetKind, size: DesktopWidgetSize,
                       layout: [DesktopWidgetKind: DesktopWidgetPlacement], visible: CGRect) {
        guard let panel = windows[kind], let host = hosts[kind] else { return }
        let placement = layout[kind] ?? kind.defaultPlacement
        let base = kind.baseSize
        let frame = DesktopWidgetsSettings.frame(for: placement,
                                                 size: CGSize(width: base.width * size.scale, height: base.height * size.scale),
                                                 in: visible)
        host.scale = size.scale
        host.trailing = placement.trailing
        panel.setFrame(frame, display: true)
    }

    // MARK: Data

    /// Keeps running what the shown widgets draw, and nothing more.
    private func hold(_ kinds: Set<DesktopWidgetKind>) {
        guard kinds != held else { return }
        let before = held
        held = kinds
        func gained(_ any: DesktopWidgetKind...) -> Bool? {
            let now = any.contains(where: kinds.contains), was = any.contains(where: before.contains)
            return now == was ? nil : now
        }
        if let on = gained(.lyrics, .nowPlaying) { NotchMusicService.shared.setDesktopHold(on) }
        if let on = gained(.lyrics) {
            if on {
                playbackWatch = NotchMusicService.shared.$playback
                    .receive(on: DispatchQueue.main)
                    .sink { NotchLyricsService.shared.setDesktopWants(true, playback: $0) }
            } else {
                playbackWatch = nil
                NotchLyricsService.shared.setDesktopWants(false, playback: NotchMusicService.shared.playback)
            }
        }
        if let on = gained(.weather) {
            if on { WeatherService.shared.desktopShown() } else { WeatherService.shared.desktopHidden() }
        }
        if let on = gained(.wakaTime) {
            if on { WakaTimeService.shared.viewAppeared() } else { WakaTimeService.shared.viewDisappeared() }
        }
        if let on = gained(.system) {
            SystemMonitor.shared.setDesktopNeeds(SystemMonitorPanelNeeds(cpu: on, memory: on))
        }
    }

    // MARK: Arranging

    /// Lifts the widgets above the windows so they can be dragged, with a
    /// Done button at the top of the screen.
    func arrange() {
        guard !isArranging, !windows.isEmpty, let screen = NSScreen.screens.first else { return }
        isArranging = true
        for panel in windows.values { panel.setArranging(true) }
        for host in hosts.values { host.arranging = true }
        showHUD(on: screen)
    }

    /// Saves where each widget was dragged and puts them back on the desktop.
    func finishArranging(save: Bool = true) {
        guard isArranging else { return }
        isArranging = false
        hud?.orderOut(nil)
        hud = nil
        for panel in windows.values { panel.setArranging(false) }
        for host in hosts.values { host.arranging = false }
        guard save, let screen = NSScreen.screens.first else { return sync(force: true) }
        var layout = DesktopWidgetsSettings.placements()
        for (kind, panel) in windows {
            layout[kind] = DesktopWidgetsSettings.placement(for: panel.frame, in: screen.visibleFrame)
        }
        DesktopWidgetsSettings.setPlacements(layout)
        sync(force: true)
    }

    /// A widget dragged across the middle anchors to the other side.
    fileprivate func widgetMoved(_ kind: DesktopWidgetKind, frame: CGRect) {
        guard isArranging, let screen = NSScreen.screens.first else { return }
        hosts[kind]?.trailing = DesktopWidgetsSettings.placement(for: frame, in: screen.visibleFrame).trailing
    }

    private func showHUD(on screen: NSScreen) {
        let text = ZenithStrings.desktopWidgets(L10n.shared.language)
        let view = DesktopArrangeHUD(hint: text.arrangeHint, done: text.done) { [weak self] in
            self?.finishArranging()
        }
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        panel.contentView = hosting
        let visible = screen.visibleFrame
        panel.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 24,
                              width: size.width, height: size.height).integral, display: true)
        panel.orderFrontRegardless()
        hud = panel
    }
}

// MARK: - Window

/// A widget's window: on the desktop it sits above the wallpaper and under
/// the icons, and every click passes through; while arranging it floats and
/// can be dragged anywhere.
final class DesktopWidgetPanel: NSPanel {
    private let kind: DesktopWidgetKind
    private let grip = DesktopWidgetGrip()
    private var moveObserver: NSObjectProtocol?

    /// Just above the wallpaper, under the Finder's icons.
    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)

    init(host: DesktopWidgetHost) {
        kind = host.kind
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        let hosting = NSHostingView(rootView: DesktopWidgetView(host: host))
        hosting.sizingOptions = []
        let container = NSView()
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        grip.frame = container.bounds
        grip.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        container.addSubview(grip)
        contentView = container
        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                DesktopWidgetsService.shared.widgetMoved(self.kind, frame: self.frame)
            }
        }
    }

    deinit {
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func setArranging(_ on: Bool) {
        level = on ? .floating : Self.desktopLevel
        collectionBehavior = on ? [.canJoinAllSpaces, .ignoresCycle] : [.canJoinAllSpaces, .stationary, .ignoresCycle]
        ignoresMouseEvents = !on
        grip.isHidden = !on
    }
}

/// Over the widget while arranging: any press drags the window.
private final class DesktopWidgetGrip: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

private struct DesktopArrangeHUD: View {
    let hint: String
    let done: String
    let finish: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "hand.draw")
                .font(.system(size: 14, weight: .semibold))
            Text(hint)
                .font(.system(size: 13, weight: .medium))
            Button(done, action: finish)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .padding(20)
        .fixedSize()
    }
}
