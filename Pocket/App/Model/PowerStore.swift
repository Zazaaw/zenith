// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import PocketKit

/// The meter's readings, on this iPhone only.
@MainActor
@Observable
final class PowerStore {
    static let shared = PowerStore()

    private(set) var power: PocketPower
    private(set) var forecast: PocketPower.Forecast?
    /// The reminder was tapped: the page opens with the camera up.
    var asked = false

    private static var file: URL { URL.applicationSupportDirectory.appending(path: "power.json") }

    private init() {
        power = PocketDemo.isOn ? PocketDemo.power(now: Date())
            : (try? JSONDecoder().decode(PocketPower.self, from: Data(contentsOf: Self.file))) ?? PocketPower()
        forecast = power.forecast()
    }

    func change(_ edit: (inout PocketPower) -> Void) {
        edit(&power)
        forecast = power.forecast()
        guard !PocketDemo.isOn, let data = try? JSONEncoder().encode(power) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Keeps a reading and says how it went.
    func keep(_ screen: PocketMeterReader.Screen, _ value: Double, at: Date) -> String {
        let expected = power.last.map { $0.at < at } == true ? forecast?.left(at: at) : nil
        change { $0.note(screen, value, at: at) }
        return screen == .left ? PocketPowerPresentation.saved(value, expected: expected) : "Saved"
    }
}
