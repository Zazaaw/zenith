// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Combine
import Foundation

/// Zenith fork: a few of Zenith's settings, switched from Pocket's
/// Settings. The list is here and only here; the phone shows what the Mac
/// shares and the Mac refuses any other id (`PocketPhoneSettingsRules`).
/// Changed on either side, both show the same: the Mac's preferences are
/// the one truth, and the state carries them.
final class PocketSettingsPart: PocketPart {
    private var context: PocketPartContext?
    private var sinks = Set<AnyCancellable>()
    private var shared: PocketMacSettings?

    /// Harmless, visible switches, each turned through its page's own setter.
    /// `apply` runs on the main thread, as every part's command does.
    static let settings: [PocketPhoneSetting] = [
        PocketPhoneSetting(id: "privacyBlur", key: PrivacyBlurDefaults.enabled, defaultOn: false,
                           title: "Privacy Blur", detail: { $0 ? "chats blurred on screen" : "chats shown as they are" },
                           symbol: "eye.slash", tint: "purple",
                           apply: { on in MainActor.assumeIsolated { PrivacyBlurService.shared.setEnabled(on) } }),
        PocketPhoneSetting(id: "mechakey", key: MechakeyDefaults.enabled, defaultOn: false,
                           title: "Mechakey", detail: { $0 ? "keyboard sounds on" : "a quiet keyboard" },
                           symbol: "keyboard", tint: "amber",
                           apply: { on in MainActor.assumeIsolated { MechakeyService.shared.setEnabled(on) } }),
        PocketPhoneSetting(id: "desktopWidgets", key: DesktopWidgetsDefaults.enabled, defaultOn: false,
                           title: "Desktop Widgets", detail: { $0 ? "on the wallpaper" : "a clear desktop" },
                           symbol: "rectangle.3.group", tint: "blue",
                           apply: { UserDefaults.standard.set($0, forKey: DesktopWidgetsDefaults.enabled) }),
        PocketPhoneSetting(id: "meetings", key: DefaultsKey.zenithMeetingsEnabled, defaultOn: false,
                           title: "Meetings", detail: { $0 ? "a heads-up before each call" : "no heads-up" },
                           symbol: "video", tint: "emerald",
                           apply: { on in
                               UserDefaults.standard.set(on, forKey: DefaultsKey.zenithMeetingsEnabled)
                               MainActor.assumeIsolated { MeetingsService.shared.syncWithPreferences() }
                           }),
    ]

    func start(_ context: PocketPartContext) {
        self.context = context
        shared = current()
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.preferencesChanged() }
            .store(in: &sinks)
    }

    func stop() {
        sinks.removeAll()
        context = nil
    }

    func fill(_ state: inout PocketMacState) {
        state.settings = shared
    }

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        guard case .setSetting(let settingID, let on) = command else { return false }
        let decision = PocketPhoneSettingsRules.decide(id: settingID, on: on, settings: Self.settings,
                                                       allowed: PocketPhoneSettingsRules.allowed(), defaults: .standard)
        switch decision {
        case .refuse(let message):
            context?.reply(id, false, message)
        case .apply(let changed):
            guard let setting = Self.settings.first(where: { $0.id == settingID }) else { return true }
            if changed { setting.apply(on) }
            preferencesChanged()
            context?.reply(id, true, PocketPhoneSettingsRules.done(setting.title, on: on))
        }
        return true
    }

    private func current() -> PocketMacSettings? {
        PocketPhoneSettingsRules.shared(Self.settings, allowed: PocketPhoneSettingsRules.allowed(), defaults: .standard)
    }

    /// Any preference changes often; the state goes out only when one of
    /// the listed switches (or the Mac's own allow) did.
    private func preferencesChanged() {
        let next = current()
        guard next != shared else { return }
        shared = next
        context?.changed()
    }
}
