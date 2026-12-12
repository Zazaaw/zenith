// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import EventKit
import SwiftUI

/// Zenith fork: Settings → Desktop Widgets, a feature page on the Settings kit
/// (docs/SETTINGS-KIT.md): the hero with the master switch, the desktop on
/// the stage (your own wallpaper, the chosen widgets live and small where
/// they sit), the widgets to show, the layout (arrange, size, reset) and the
/// behavior. Everything writes `DesktopWidgetsDefaults`;
/// `DesktopWidgetsService` follows.
struct DesktopWidgetsSettingsPage: View {
    @ObservedObject private var service = DesktopWidgetsService.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage(DesktopWidgetsDefaults.enabled) private var enabled = false
    @AppStorage(DesktopWidgetsDefaults.widgets) private var widgets = DesktopWidgetsDefaults.defaultWidgets
        .map(\.rawValue).joined(separator: ",")
    @AppStorage(DesktopWidgetsDefaults.size) private var size = DesktopWidgetSize.medium.rawValue
    @AppStorage(DesktopWidgetsDefaults.layout) private var layout = Data()
    @AppStorage(DesktopWidgetsDefaults.hideIdle) private var hideIdle = true
    @AppStorage(DefaultsKey.notchLyricsOnline) private var lyricsOnline = false

    private let text = ZenithStrings.desktopWidgets(.enUS)

    private var kinds: [DesktopWidgetKind] { DesktopWidgetsSettings.kinds() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZenithHero(title: text.title, subtitle: text.subtitle, chips: chips, isOn: $enabled,
                           switchLabel: text.enable, switchHint: text.enableHint, animation: .desktopWidgets)
                    .zenithSectionAnchor(.zenithDesktopWidgets, cornerRadius: ZenithKitSurface.heroRadius + 6, inset: 6)
                callouts
                ZenithStage(caption: text.stageCaption, height: 250) {
                    DesktopWidgetsStageArt(kinds: kinds, size: DesktopWidgetSize(rawValue: size) ?? .medium,
                                           layout: layout)
                }
                list
                arrangement
                behavior
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onChange(of: permissions.calendarAccess) { _, _ in DesktopCalendarModel.shared.refresh() }
        .onDisappear { service.finishArranging() }
    }

    private var chips: [ZenithChip] {
        var chips = [ZenithChip(text.shownCount(kinds.count), dot: enabled && !kinds.isEmpty ? ZenithStatus.success : nil)]
        let size = DesktopWidgetSize(rawValue: size) ?? .medium
        chips.append(ZenithChip("\(text.size) \(sizeName(size))"))
        return chips
    }

    // MARK: Callouts

    @ViewBuilder private var callouts: some View {
        if enabled {
            if kinds.contains(.upNext), permissions.calendarAccess != .fullAccess {
                ZenithCallout(.warning, text.calendarNeeded) {
                    if permissions.calendarAccess == .notDetermined {
                        Button(text.allowCalendar) { permissions.requestCalendar() }
                    } else {
                        Button(text.openPrivacy) { permissions.openCalendarSettings() }
                    }
                }
            }
            if kinds.contains(.weather), weather.place == nil {
                ZenithCallout(.info, text.locationNeeded)
            }
            if kinds.contains(.wakaTime), !WakaTimeSupport.hasConfiguration() {
                ZenithCallout(.info, text.wakaTimeNeeded)
            }
            if kinds.contains(.prayer), SkyService.shared.currentDay() == nil {
                ZenithCallout(.info, text.prayerNeeded)
            }
        }
    }

    // MARK: Widgets

    private var list: some View {
        ZenithSection(text.widgets, anchor: .zenithDesktopWidgetsList, footer: text.widgetsFooter) {
            ForEach(DesktopWidgetKind.allCases) { kind in
                ZenithRow(text.name(kind), isOn: Binding(get: { kinds.contains(kind) }, set: { on in
                    var next = kinds.filter { $0 != kind }
                    if on { next.append(kind) }
                    DesktopWidgetsSettings.setKinds(next)
                }), info: text.info(kind))
            }
        }
    }

    // MARK: Layout

    private var arrangement: some View {
        ZenithSection(text.layout, anchor: .zenithDesktopWidgetsLayout) {
            ZenithRow(text.arrange, info: text.arrangeInfo, button: service.isArranging ? text.done : text.arrangeButton) {
                if service.isArranging { service.finishArranging() } else { service.arrange() }
            }
            .disabled(!enabled || kinds.isEmpty)
            ZenithRow(text.size, selection: $size) {
                ForEach(DesktopWidgetSize.allCases) { Text(sizeName($0)).tag($0.rawValue) }
            }
            ZenithRow(text.reset, info: text.resetInfo, button: text.resetButton) {
                DesktopWidgetsSettings.resetLayout()
            }
            .disabled(layout.isEmpty)
        }
    }

    private func sizeName(_ size: DesktopWidgetSize) -> String {
        switch size {
        case .small: return text.sizeSmall
        case .medium: return text.sizeMedium
        case .large: return text.sizeLarge
        }
    }

    // MARK: Behavior

    private var behavior: some View {
        ZenithSection(text.behavior, anchor: .zenithDesktopWidgetsBehavior) {
            ZenithRow(text.hideIdle, isOn: $hideIdle, info: text.hideIdleInfo)
            ZenithRow(text.lyricsOnline, isOn: $lyricsOnline, info: text.lyricsOnlineInfo)
        }
    }
}

// MARK: - Stage

/// The desktop in small: the wallpaper Settings previews use (or Zenith's
/// gradient when it can't be read), with the chosen widgets drawn live by
/// the same views the desktop uses, each where its placement puts it.
struct DesktopWidgetsStageArt: View {
    let kinds: [DesktopWidgetKind]
    let size: DesktopWidgetSize
    let layout: Data
    @ObservedObject private var wallpaper = ZenithPreviewWallpaper.shared

    private var screen: CGRect {
        NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
    }

    private var visible: CGRect {
        NSScreen.screens.first?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 945)
    }

    var body: some View {
        let screen = screen
        GeometryReader { proxy in
            let factor = min(proxy.size.width / screen.width, proxy.size.height / screen.height)
            let width = screen.width * factor, height = screen.height * factor
            ZStack(alignment: .topLeading) {
                backdrop
                    .frame(width: width, height: height)
                    .clipped()
                ForEach(kinds) { kind in
                    let placement = DesktopWidgetsSettings.placement(for: kind)
                    let base = kind.baseSize
                    let frame = DesktopWidgetsSettings.frame(for: placement,
                                                             size: CGSize(width: base.width * size.scale,
                                                                          height: base.height * size.scale),
                                                             in: visible)
                    DesktopWidgetView(host: DesktopWidgetHost(kind: kind, scale: size.scale,
                                                              trailing: placement.trailing, preview: true))
                        .frame(width: frame.width, height: frame.height)
                        .scaleEffect(factor, anchor: .topLeading)
                        // Laid out at its small size, so the stage never grows to the widget's full one.
                        .frame(width: frame.width * factor, height: frame.height * factor, alignment: .topLeading)
                        .offset(x: (frame.minX - screen.minX) * factor, y: (screen.maxY - frame.maxY) * factor)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.25)))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.vertical, 12)
        .id(layout)
        .onAppear { wallpaper.load() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ZenithStrings.desktopWidgets(.enUS).stageCaption)
    }

    @ViewBuilder private var backdrop: some View {
        if let image = wallpaper.image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [Color(red: 0.2, green: 0.18, blue: 0.55), Color(red: 0.55, green: 0.3, blue: 0.7),
                                    Color(red: 0.98, green: 0.5, blue: 0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}
