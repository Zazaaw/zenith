// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Desktop Widgets' decisions. The preferences and their
/// defaults, where a placement puts a window and where a dragged window is
/// placed, the countdown, the words and the registries. No window, no data.
enum DesktopWidgetsTests {
    static func run(_ suite: TestSuite) {
        preferences(suite)
        layout(suite)
        frames(suite)
        countdown(suite)
        lyrics(suite)
        words(suite)
        registries(suite)
    }

    private static func withDefaults(_ suite: TestSuite, _ body: (UserDefaults) -> Void) {
        let domain = "com.vorssaint.tests.desktop-widgets"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        body(defaults)
    }

    // MARK: Preferences

    private static func preferences(_ suite: TestSuite) {
        withDefaults(suite) { defaults in
            suite.expect(!DesktopWidgetsSettings.isEnabled(in: defaults)
                            && DesktopWidgetsSettings.kinds(in: defaults) == [.lyrics, .clock]
                            && DesktopWidgetsSettings.size(in: defaults) == .medium
                            && DesktopWidgetsSettings.hidesIdle(in: defaults),
                         "off by default, the site's lyric and clock chosen, medium, music widgets stepping aside")
            suite.expect(!DesktopWidgetsSettings.shows(.lyrics, in: defaults), "nothing shows while it is off")
            defaults.set(true, forKey: DesktopWidgetsDefaults.enabled)
            DesktopWidgetsSettings.setKinds([.weather, .clock, .prayer], in: defaults)
            suite.expect(DesktopWidgetsSettings.kinds(in: defaults) == [.clock, .weather, .prayer]
                            && defaults.string(forKey: DesktopWidgetsDefaults.widgets) == "clock,weather,prayer",
                         "the chosen widgets are kept in the Settings list's order")
            suite.expect(DesktopWidgetsSettings.shows(.clock, in: defaults) && !DesktopWidgetsSettings.shows(.lyrics, in: defaults),
                         "on, it shows exactly the chosen widgets")
            defaults.set("clock,sundial,,system", forKey: DesktopWidgetsDefaults.widgets)
            suite.expect(DesktopWidgetsSettings.kinds(in: defaults) == [.clock, .system], "unknown names are dropped")
            DesktopWidgetsSettings.setKinds([], in: defaults)
            suite.expect(DesktopWidgetsSettings.kinds(in: defaults).isEmpty, "choosing none stays none, not the defaults")
            defaults.set("huge", forKey: DesktopWidgetsDefaults.size)
            suite.expect(DesktopWidgetsSettings.size(in: defaults) == .medium, "an unknown size reads as medium")
            defaults.set(false, forKey: DesktopWidgetsDefaults.hideIdle)
            suite.expect(!DesktopWidgetsSettings.hidesIdle(in: defaults), "the idle switch is kept")
        }
        suite.expect(DesktopWidgetsDefaults.backupKeys == [DesktopWidgetsDefaults.enabled, DesktopWidgetsDefaults.widgets,
                                                           DesktopWidgetsDefaults.size, DesktopWidgetsDefaults.layout,
                                                           DesktopWidgetsDefaults.hideIdle]
                        && DesktopWidgetsDefaults.backupKeys.isSubset(of: SettingsBackupSupport.exportKeys()),
                     "every preference goes into the settings backup")
        suite.expect(DesktopWidgetSize.allCases.map(\.scale) == [0.8, 1, 1.25], "three sizes around the site's")
        suite.expect(DesktopWidgetKind.allCases.filter(\.followsMusic) == [.lyrics, .nowPlaying],
                     "only the music widgets follow what plays")
    }

    // MARK: Layout

    private static func layout(_ suite: TestSuite) {
        withDefaults(suite) { defaults in
            suite.expect(DesktopWidgetsSettings.placements(in: defaults).isEmpty
                            && DesktopWidgetsSettings.placement(for: .clock, in: defaults) == DesktopWidgetKind.clock.defaultPlacement,
                         "an undragged widget sits where it starts")
            let moved = DesktopWidgetPlacement(x: 0.4, y: 0.7, trailing: false)
            DesktopWidgetsSettings.setPlacements([.clock: moved], in: defaults)
            suite.expect(DesktopWidgetsSettings.placement(for: .clock, in: defaults) == moved
                            && DesktopWidgetsSettings.placement(for: .lyrics, in: defaults) == DesktopWidgetKind.lyrics.defaultPlacement,
                         "a dragged widget keeps its place, the others theirs")
            let junk = try? JSONSerialization.data(withJSONObject: ["clock": ["x": 0.5, "y": 0.5, "trailing": true],
                                                                    "sundial": ["x": 0.1, "y": 0.1, "trailing": false]])
            defaults.set(junk, forKey: DesktopWidgetsDefaults.layout)
            suite.expect(DesktopWidgetsSettings.placements(in: defaults).keys.sorted { $0.rawValue < $1.rawValue } == [.clock],
                         "a stored layout keeps the widgets it knows")
            defaults.set(Data("not json".utf8), forKey: DesktopWidgetsDefaults.layout)
            suite.expect(DesktopWidgetsSettings.placements(in: defaults).isEmpty, "an unreadable layout is the default one")
            DesktopWidgetsSettings.resetLayout(in: defaults)
            suite.expect(defaults.data(forKey: DesktopWidgetsDefaults.layout) == nil, "Reset puts every widget back")
        }
        let starts = DesktopWidgetKind.allCases.map(\.defaultPlacement)
        suite.expect(starts.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
                        && DesktopWidgetKind.lyrics.defaultPlacement.trailing == false
                        && DesktopWidgetKind.clock.defaultPlacement.trailing,
                     "every widget starts on screen, the lyric bottom left and the clock bottom right")
    }

    // MARK: Frames

    private static func frames(_ suite: TestSuite) {
        let visible = CGRect(x: 0, y: 40, width: 1500, height: 900)
        let size = CGSize(width: 500, height: 200)
        let left = DesktopWidgetsSettings.frame(for: .init(x: 0.1, y: 0.2, trailing: false), size: size, in: visible)
        suite.expect(left == CGRect(x: 150, y: 220, width: 500, height: 200), "a leading placement is its left edge and bottom")
        let right = DesktopWidgetsSettings.frame(for: .init(x: 0.9, y: 0.2, trailing: true), size: size, in: visible)
        suite.expect(right == CGRect(x: 850, y: 220, width: 500, height: 200), "a trailing placement is its right edge")
        let off = DesktopWidgetsSettings.frame(for: .init(x: 1, y: 1, trailing: false), size: size, in: visible)
        suite.expect(visible.contains(off), "a widget never leaves the visible frame")
        let tooBig = DesktopWidgetsSettings.frame(for: .init(x: 0.5, y: 0.5, trailing: false),
                                                  size: CGSize(width: 2000, height: 1000), in: visible)
        suite.expect(tooBig.minX == visible.minX && tooBig.minY == visible.minY, "one larger than the screen starts at its corner")
        for placement in [DesktopWidgetPlacement(x: 0.1, y: 0.3, trailing: false), .init(x: 0.85, y: 0.6, trailing: true)] {
            let frame = DesktopWidgetsSettings.frame(for: placement, size: size, in: visible)
            let back = DesktopWidgetsSettings.placement(for: frame, in: visible)
            suite.expect(back.trailing == placement.trailing && abs(back.x - placement.x) < 0.001 && abs(back.y - placement.y) < 0.001,
                         "a window's frame reads back as its placement (\(placement))")
        }
        let dragged = DesktopWidgetsSettings.placement(for: CGRect(x: 1000, y: 100, width: 300, height: 100), in: visible)
        suite.expect(dragged.trailing && abs(dragged.x - 1300.0 / 1500) < 0.001,
                     "dragged past the middle, a widget anchors to its right edge")
        let other = CGRect(x: -1500, y: 0, width: 1500, height: 900)
        let elsewhere = DesktopWidgetsSettings.frame(for: .init(x: 0.5, y: 0.5, trailing: false), size: size, in: other)
        suite.expect(other.contains(elsewhere), "the fractions hold on a screen to the left of the origin")
        let empty = DesktopWidgetsSettings.placement(for: .zero, in: .zero)
        suite.expect(empty.x == 0 && empty.y == 0, "an empty screen gives a safe placement")
    }

    // MARK: Countdown

    private static func countdown(_ suite: TestSuite) {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        func after(_ seconds: Double) -> String { DesktopWidgetFormat.countdown(to: now.addingTimeInterval(seconds), from: now) }
        suite.expect(after(20) == "1 min" && after(12 * 60) == "12 min" && after(60 * 60) == "1 h"
                        && after(80 * 60) == "1 h 20 min" && after(80 * 60 + 5) == "1 h 21 min" && after(-30) == "1 min",
                     "minutes rounded up, hours when there are any, never zero")
    }

    // MARK: Lyrics

    private static func lyrics(_ suite: TestSuite) {
        withDefaults(suite) { defaults in
            suite.expect(!NotchLyricsSupport.desktopEnabled(in: defaults), "no desktop lyric while the feature is off")
            defaults.set(true, forKey: DesktopWidgetsDefaults.enabled)
            suite.expect(NotchLyricsSupport.desktopEnabled(in: defaults), "the default widgets include the lyric")
            DesktopWidgetsSettings.setKinds([.clock], in: defaults)
            suite.expect(!NotchLyricsSupport.desktopEnabled(in: defaults), "not when the lyric isn't chosen")
        }
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        let text = ZenithStrings.desktopWidgets(.enUS)
        suite.expect(AppLanguage.allCases.allSatisfy { ZenithStrings.desktopWidgets($0).title == "Desktop Widgets" },
                     "English in every language, as Zenith's other new pages")
        let names = DesktopWidgetKind.allCases.map(text.name)
        suite.expect(Set(names).count == names.count && !names.contains(""), "every widget has a name of its own")
        suite.expect(DesktopWidgetKind.allCases.allSatisfy { !text.info($0).isEmpty }, "and a line on what it shows")
        suite.expect(text.shownCount(1) == "1 widget" && text.shownCount(3) == "3 widgets", "the count reads naturally")
        suite.expect(DesktopWidgetsSearch.aliases.contains("lirik") && DesktopWidgetsSearch.aliases.contains("jam")
                        && DesktopWidgetsSearch.keywords(.enUS).contains("Lyrics"),
                     "search finds the page in English and Indonesian")
        suite.expect(!text.previewLyric.isEmpty && !text.previewNext.isEmpty, "the stage has a sample lyric of its own")
    }

    // MARK: Registries

    private static func registries(_ suite: TestSuite) {
        let item = OrbitCatalog.item(.page(.desktopWidgets))
        suite.expect(item?.category == .productivity && item?.iconName == "Desktop Widgets"
                        && item?.switchKey == DesktopWidgetsDefaults.enabled && item?.switchDefault == false,
                     "Desktop Widgets sits on Orbit's Productivity shelf, off until turned on")
        suite.expect(OrbitIcons.named("Desktop Widgets")?.group == "Everyday", "it draws its own icon")
        suite.expect(SettingsSidebarGroup.of(page: .desktopWidgets) == .everyday
                        && SettingsSidebarIcons.orbitName(for: .page(.desktopWidgets)) == "Desktop Widgets",
                     "one sidebar row in Everyday, beside Wallpaper, with its Orbit icon")
        suite.expect(ZenithStrings.orbit.summary(.page(.desktopWidgets)).count <= 60
                        && ZenithStrings.orbit.name(.page(.desktopWidgets)) == "Desktop Widgets",
                     "Orbit names it and sums it up in a line")
        suite.expect([SettingsSectionAnchor.zenithDesktopWidgets, .zenithDesktopWidgetsList, .zenithDesktopWidgetsLayout,
                       .zenithDesktopWidgetsBehavior].allSatisfy { $0.page == .desktopWidgets },
                     "its search anchors land on its page")
        suite.expect(FeatureVisibilitySupport.features(for: .desktopWidgets).isEmpty, "no hub feature hides the page")
    }
}
