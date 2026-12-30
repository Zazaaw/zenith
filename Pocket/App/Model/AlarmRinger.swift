// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AlarmKit
import AppIntents
import Foundation
import PocketKit
import SwiftUI

/// The rings, handed to iOS: they sound with the phone silent, in Focus and
/// with Pocket closed. iOS always lets an alarm be stopped, so stopping one
/// only means the next is two minutes away.
@MainActor
enum AlarmRinger {
    struct Note: AlarmMetadata {}

    static var denied: Bool { AlarmManager.shared.authorizationState == .denied }

    static func ask() async -> Bool {
        if AlarmManager.shared.authorizationState == .notDetermined { return (try? await AlarmManager.shared.requestAuthorization()) == .authorized }
        return !denied
    }

    /// Makes iOS hold exactly these rings. The one sounding right now goes on unless `silence`.
    static func hold(_ rings: [Date], mission: PocketAlarm.Mission, silence: Bool) async {
        let manager = AlarmManager.shared
        guard manager.authorizationState == .authorized else { return }
        let wanted = rings.map { (id: id($0, mission), at: $0) }, ids = Set(wanted.map(\.id))
        let held = (try? manager.alarms) ?? []
        for alarm in held where !ids.contains(alarm.id) {
            if alarm.state == .alerting { if silence { try? manager.stop(id: alarm.id) } } else { try? manager.cancel(id: alarm.id) }
        }
        let known = Set(held.map(\.id))
        for ring in wanted where !known.contains(ring.id) {
            guard await hand(ring.id, ring.at, mission) else { break }
        }
    }

    /// False when iOS holds all it can.
    nonisolated private static func hand(_ id: UUID, _ at: Date, _ mission: PocketAlarm.Mission) async -> Bool {
        (try? await AlarmManager.shared.schedule(id: id, configuration: configuration(at, mission))) != nil
    }

    nonisolated private static func configuration(_ at: Date, _ mission: PocketAlarm.Mission) -> AlarmManager.AlarmConfiguration<Note> {
        let title = LocalizedStringResource(stringLiteral: PocketAlarmPresentation.words(mission).title)
        let up = AlarmButton(text: "I'm up", textColor: .black, systemImageName: mission == .walk ? "figure.walk" : "camera.fill")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) { alert = .init(title: title, secondaryButton: up, secondaryButtonBehavior: .custom) }
        else { alert = .init(title: title, stopButton: .init(text: "Quiet, 2 min", textColor: .white, systemImageName: "zzz"), secondaryButton: up, secondaryButtonBehavior: .custom) }
        return .alarm(schedule: .fixed(at), attributes: .init(presentation: .init(alert: alert), tintColor: K.amber), stopIntent: AlarmQuietIntent(), secondaryIntent: AlarmUpIntent())
    }

    /// The same ring always has the same name, so it's never handed over twice.
    private static func id(_ at: Date, _ mission: PocketAlarm.Mission) -> UUID {
        var bytes: [UInt8] = Array("Pocket!".utf8) + [UInt8(PocketAlarm.Mission.allCases.firstIndex(of: mission) ?? 0)]
        let seconds = UInt64(at.timeIntervalSince1970)
        bytes += (0..<8).map { UInt8((seconds >> (UInt64(7 - $0) * 8)) & 255) }
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// Stopped from the Lock Screen: more rings are lined up.
struct AlarmQuietIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Quiet for two minutes"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await AlarmStore.shared.plan(); return .result() }
}

/// "I'm up": opens Pocket on the proof.
struct AlarmUpIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "I'm up"
    static let isDiscoverable = false
    static let openAppWhenRun = true
    func perform() async throws -> some IntentResult { await AlarmStore.shared.look(); return .result() }
}
