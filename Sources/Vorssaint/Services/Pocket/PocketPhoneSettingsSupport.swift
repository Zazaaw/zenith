// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the rules for switching some of Zenith's settings from the
/// phone. Only the settings `PocketSettingsPart` lists can change; Pocket's
/// own safety switches (Files, unlock, Remote away from Wi-Fi, quitting
/// apps, answering Claude Code) are never among them. Pure, for the unit
/// harness.
extension PocketDefaults {
    /// Whether the paired phone may switch the listed settings.
    static let phoneSettings = "zenithPocketPhoneSettings" // Bool, default true
}

/// One switch the phone may flip: a Bool in the preferences, and what
/// actually turns the feature on or off (a page's own setter, which may ask
/// for a permission the first time).
struct PocketPhoneSetting {
    let id: String
    let key: String
    let defaultOn: Bool
    let title: String
    let detail: (Bool) -> String
    let symbol: String
    let tint: String
    let apply: (Bool) -> Void
}

enum PocketPhoneSettingsRules {
    enum Decision: Equatable {
        /// Switch it; `changed` is false when it already was so.
        case apply(changed: Bool)
        case refuse(String)
    }

    static let offOnMac = "Changing Zenith's settings from the phone is off on this Mac."
    static let unknown = "That setting can't be changed from the phone."

    static func allowed(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: PocketDefaults.phoneSettings) as? Bool ?? true
    }

    static func isOn(_ setting: PocketPhoneSetting, in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: setting.key) as? Bool ?? setting.defaultOn
    }

    /// What the phone sees: every listed setting as it stands, or nothing
    /// when the Mac doesn't allow it.
    static func shared(_ settings: [PocketPhoneSetting], allowed: Bool, defaults: UserDefaults) -> PocketMacSettings? {
        guard allowed, !settings.isEmpty else { return nil }
        return PocketMacSettings(toggles: settings.map {
            let on = isOn($0, in: defaults)
            return .init(id: $0.id, title: $0.title, detail: $0.detail(on), symbol: $0.symbol, tint: $0.tint, on: on)
        })
    }

    static func decide(id: String, on: Bool, settings: [PocketPhoneSetting], allowed: Bool,
                       defaults: UserDefaults) -> Decision {
        guard allowed else { return .refuse(offOnMac) }
        guard let setting = settings.first(where: { $0.id == id }) else { return .refuse(unknown) }
        return .apply(changed: isOn(setting, in: defaults) != on)
    }

    /// The phone's toast once it's done.
    static func done(_ title: String, on: Bool) -> String {
        "\(title) is \(on ? "on" : "off") on your Mac."
    }
}
