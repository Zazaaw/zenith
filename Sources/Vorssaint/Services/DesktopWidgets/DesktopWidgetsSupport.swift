// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit

// Zenith fork: Desktop Widgets, live widgets drawn on the desktop under the
// icons (the lyric that's playing, a big clock, batteries, what's next…).
// This file is the pure part: the widgets, the preferences and where each
// one sits. DesktopWidgetsService puts them on screen.

enum DesktopWidgetsDefaults {
    static let enabled = "zenithDesktopWidgetsEnabled"       // Bool, default false
    static let widgets = "zenithDesktopWidgetsShown"         // comma-separated DesktopWidgetKind raw values
    static let size = "zenithDesktopWidgetsSize"             // DesktopWidgetSize raw value, default medium
    static let layout = "zenithDesktopWidgetsLayout"         // JSON [kind: DesktopWidgetPlacement]
    static let hideIdle = "zenithDesktopWidgetsHideIdle"     // Bool, default true: music widgets leave when nothing plays

    /// Every key, for the settings backup.
    static let backupKeys: Set<String> = [enabled, widgets, size, layout, hideIdle]
    /// The two the render on the site shows: the lyric bottom left, the clock bottom right.
    static let defaultWidgets: [DesktopWidgetKind] = [.lyrics, .clock]
}

/// One widget. The order is the Settings list's.
enum DesktopWidgetKind: String, CaseIterable, Codable, Identifiable {
    case lyrics, clock, nowPlaying, batteries, upNext, wakaTime, weather, prayer, system

    var id: String { rawValue }

    /// The window at the medium size, the text's shadow included.
    var baseSize: CGSize {
        switch self {
        case .lyrics: return CGSize(width: 760, height: 250)
        case .clock: return CGSize(width: 520, height: 210)
        case .nowPlaying: return CGSize(width: 440, height: 150)
        case .batteries: return CGSize(width: 340, height: 220)
        case .upNext: return CGSize(width: 440, height: 160)
        case .wakaTime, .weather, .prayer: return CGSize(width: 340, height: 170)
        case .system: return CGSize(width: 340, height: 170)
        }
    }

    /// Where it starts, before it's dragged anywhere. Lyric and clock as on the site.
    var defaultPlacement: DesktopWidgetPlacement {
        switch self {
        case .lyrics: return .init(x: 0.05, y: 0.16, trailing: false)
        case .clock: return .init(x: 0.95, y: 0.16, trailing: true)
        case .nowPlaying: return .init(x: 0.03, y: 0.80, trailing: false)
        case .batteries: return .init(x: 0.03, y: 0.58, trailing: false)
        case .upNext: return .init(x: 0.97, y: 0.80, trailing: true)
        case .weather: return .init(x: 0.97, y: 0.64, trailing: true)
        case .prayer: return .init(x: 0.97, y: 0.48, trailing: true)
        case .wakaTime: return .init(x: 0.03, y: 0.42, trailing: false)
        case .system: return .init(x: 0.80, y: 0.48, trailing: true)
        }
    }

    /// Widgets about the music: they step aside when nothing plays, if asked.
    var followsMusic: Bool { self == .lyrics || self == .nowPlaying }
}

enum DesktopWidgetSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var scale: CGFloat {
        switch self {
        case .small: return 0.8
        case .medium: return 1
        case .large: return 1.25
        }
    }
}

/// Where a widget sits, as fractions of the screen's visible frame, so it
/// keeps its place on another resolution. `x` is its leading edge, or its
/// trailing edge when `trailing` (widgets on the right grow leftward, the
/// way their text is aligned); `y` is its bottom edge.
struct DesktopWidgetPlacement: Codable, Equatable {
    var x: Double
    var y: Double
    var trailing: Bool
}

enum DesktopWidgetsSettings {
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: DesktopWidgetsDefaults.enabled)
    }

    /// The chosen widgets, in the Settings list's order. Unknown names are dropped.
    static func kinds(in defaults: UserDefaults = .standard) -> [DesktopWidgetKind] {
        guard let stored = defaults.string(forKey: DesktopWidgetsDefaults.widgets) else {
            return DesktopWidgetsDefaults.defaultWidgets
        }
        let names = Set(stored.split(separator: ",").map { String($0) })
        return DesktopWidgetKind.allCases.filter { names.contains($0.rawValue) }
    }

    static func setKinds(_ kinds: [DesktopWidgetKind], in defaults: UserDefaults = .standard) {
        let names = DesktopWidgetKind.allCases.filter(kinds.contains).map(\.rawValue)
        defaults.set(names.joined(separator: ","), forKey: DesktopWidgetsDefaults.widgets)
    }

    /// True when the feature is on and shows this widget.
    static func shows(_ kind: DesktopWidgetKind, in defaults: UserDefaults = .standard) -> Bool {
        isEnabled(in: defaults) && kinds(in: defaults).contains(kind)
    }

    static func size(in defaults: UserDefaults = .standard) -> DesktopWidgetSize {
        DesktopWidgetSize(rawValue: defaults.string(forKey: DesktopWidgetsDefaults.size) ?? "") ?? .medium
    }

    static func hidesIdle(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: DesktopWidgetsDefaults.hideIdle) as? Bool ?? true
    }

    // MARK: Layout

    static func placements(in defaults: UserDefaults = .standard) -> [DesktopWidgetKind: DesktopWidgetPlacement] {
        guard let data = defaults.data(forKey: DesktopWidgetsDefaults.layout),
              let stored = try? JSONDecoder().decode([String: DesktopWidgetPlacement].self, from: data) else { return [:] }
        var out: [DesktopWidgetKind: DesktopWidgetPlacement] = [:]
        for (name, placement) in stored {
            guard let kind = DesktopWidgetKind(rawValue: name), placement.x.isFinite, placement.y.isFinite else { continue }
            out[kind] = placement
        }
        return out
    }

    static func placement(for kind: DesktopWidgetKind, in defaults: UserDefaults = .standard) -> DesktopWidgetPlacement {
        placements(in: defaults)[kind] ?? kind.defaultPlacement
    }

    static func setPlacements(_ placements: [DesktopWidgetKind: DesktopWidgetPlacement],
                              in defaults: UserDefaults = .standard) {
        let named = Dictionary(uniqueKeysWithValues: placements.map { ($0.key.rawValue, $0.value) })
        guard let data = try? JSONEncoder().encode(named) else { return }
        defaults.set(data, forKey: DesktopWidgetsDefaults.layout)
    }

    static func resetLayout(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: DesktopWidgetsDefaults.layout)
    }

    /// The window's frame for a placement on a screen whose visible frame is
    /// `visible`, kept wholly inside it.
    static func frame(for placement: DesktopWidgetPlacement, size: CGSize, in visible: CGRect) -> CGRect {
        let edge = visible.minX + visible.width * CGFloat(placement.x)
        var x = placement.trailing ? edge - size.width : edge
        var y = visible.minY + visible.height * CGFloat(placement.y)
        x = min(max(x, visible.minX), max(visible.minX, visible.maxX - size.width))
        y = min(max(y, visible.minY), max(visible.minY, visible.maxY - size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size).integral
    }

    /// The placement a window dragged to `frame` stands for: anchored to the
    /// nearer side, so its text grows away from that edge.
    static func placement(for frame: CGRect, in visible: CGRect) -> DesktopWidgetPlacement {
        guard visible.width > 0, visible.height > 0 else { return .init(x: 0, y: 0, trailing: false) }
        let trailing = frame.midX > visible.midX
        let edge = trailing ? frame.maxX : frame.minX
        func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
        return DesktopWidgetPlacement(x: clamp(Double((edge - visible.minX) / visible.width)),
                                      y: clamp(Double((frame.minY - visible.minY) / visible.height)),
                                      trailing: trailing)
    }
}

enum DesktopWidgetFormat {
    /// "1 h 20 min", "12 min": rounded up, so a minute to go never reads "0".
    static func countdown(to date: Date, from now: Date) -> String {
        let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
