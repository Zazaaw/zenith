// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppIntents
import PocketKit
import WidgetKit

struct LockMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock Mac"
    static let description = IntentDescription("Locks your Mac through Zenith.")

    func perform() async throws -> some IntentResult {
        try await WidgetCommand.send(.lock)
        return .result()
    }
}

/// Keeps the Mac awake for an hour, or lets it sleep. Asks for Face ID on a
/// locked iPhone, since it changes how the Mac behaves while away.
struct KeepAwakeIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Keep Mac Awake"
    static let description = IntentDescription("Keeps your Mac awake for an hour, or lets it sleep.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Awake")
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        try await WidgetCommand.send(.keepAwake(minutes: value ? PocketWidgetPresentation.awakeMinutes : nil))
        return .result()
    }
}

/// Mutes or unmutes the Mac's microphone. Asks for Face ID on a locked
/// iPhone: turning someone's mic back on should take them.
struct MacMicIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Mac Microphone"
    static let description = IntentDescription("Mutes or unmutes your Mac's microphone.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Mic on")
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        try await WidgetCommand.send(.muteMic(!value))
        return .result()
    }
}

/// Plays or pauses what plays on the Mac, as the Watch's and the Mac tab's
/// media buttons do: Zenith's player, else the media key. It needs no Remote
/// switch on the Mac and no Face ID: it changes nothing but the music.
struct MacPlayPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Play or Pause on Mac"
    static let description = IntentDescription("Plays or pauses what plays on your Mac.")

    func perform() async throws -> some IntentResult {
        try await WidgetCommand.send(.media(.playPause))
        return .result()
    }
}
