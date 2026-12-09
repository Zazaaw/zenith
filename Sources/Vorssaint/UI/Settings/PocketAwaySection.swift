// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, Away Lock. The switch; while it is
/// on, the phone to follow (picked from the named devices the Mac hears, its
/// signal live below), how far counts as away and how long before locking,
/// and when it last locked. The section writes `PocketAwayDefaults` and keeps
/// PocketAwayLock listening while it is on screen; the lock does the rest.
struct PocketAwaySection: View {
    @ObservedObject private var away = PocketAwayLock.shared
    @AppStorage(PocketAwayDefaults.enabled) private var enabled = false
    @AppStorage(PocketAwayDefaults.phoneID) private var phoneID = ""
    @AppStorage(PocketAwayDefaults.phoneName) private var phoneName = ""
    @AppStorage(PocketAwayDefaults.distance) private var distance = PocketAwayDistance.room.rawValue
    @AppStorage(PocketAwayDefaults.delay) private var delay = PocketAwaySettings.defaultDelay

    @State private var browsing = false

    private let text = ZenithStrings.pocketAway(.enUS)

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketAway, footer: text.footer) {
            ZenithRow(text.lock, isOn: $enabled, info: text.lockCaption)
            if enabled {
                ZenithRow(text.phone, selection: phoneSelection, info: text.phoneCaption) {
                    if phoneID.isEmpty { Text(text.choose).tag("") }
                    ForEach(choices) { device in
                        Text(text.entry(device.name, signal: device.rssi)).tag(device.id)
                    }
                }
                status
                ZenithRow(text.distance, selection: $distance, info: text.distanceCaption) {
                    Text(text.near).tag(PocketAwayDistance.near.rawValue)
                    Text(text.room).tag(PocketAwayDistance.room.rawValue)
                    Text(text.far).tag(PocketAwayDistance.far.rawValue)
                }
                ZenithRow(text.delay, selection: $delay, info: text.delayCaption) {
                    ForEach(PocketAwaySettings.delayChoices, id: \.self) { seconds in
                        Text(text.seconds(seconds)).tag(seconds)
                    }
                }
                if let last = away.lastLock, !phoneName.isEmpty {
                    ZenithRowStatus(text: text.lastLock(last.formatted(date: .omitted, time: .shortened), name: phoneName),
                                    symbol: "lock.fill", color: .secondary)
                }
            }
        }
        .onAppear { browse(enabled) }
        .onDisappear { browse(false) }
        .onChange(of: enabled) { _, on in browse(on) }
    }

    /// The chosen phone stays listed while it is out of reach.
    private var choices: [PocketAwayDevice] {
        var list = away.nearby
        if !phoneID.isEmpty, !list.contains(where: { $0.id == phoneID || $0.name == phoneName }) {
            list.insert(PocketAwayDevice(id: phoneID, name: phoneName.isEmpty ? text.choose : phoneName,
                                         rssi: away.phoneSignal ?? -127, seen: .distantPast), at: 0)
        }
        return list
    }

    private var phoneSelection: Binding<String> {
        Binding(
            get: {
                if let match = away.nearby.first(where: { $0.name == phoneName && !phoneName.isEmpty }) { return match.id }
                return phoneID
            },
            set: { id in
                guard let device = away.nearby.first(where: { $0.id == id }) else { return }
                away.choose(device)
            })
    }

    @ViewBuilder
    private var status: some View {
        if away.bluetoothBlocked {
            ZenithRowStatus(text: text.bluetoothBlocked, symbol: "exclamationmark.triangle.fill", color: ZenithStatus.error)
        } else if phoneName.isEmpty {
            ZenithRowStatus(text: text.pick, symbol: "iphone", color: .secondary)
        } else if let signal = away.phoneSignal {
            if signal >= distance {
                ZenithRowStatus(text: text.near(phoneName, signal: signal), symbol: "iphone.radiowaves.left.and.right",
                                color: ZenithStatus.success)
            } else {
                ZenithRowStatus(text: text.away(phoneName, signal: signal), symbol: "iphone.slash",
                                color: ZenithStatus.warning)
            }
        } else {
            ZenithRowStatus(text: text.silent(phoneName), symbol: "iphone.slash", color: ZenithStatus.warning)
        }
    }

    private func browse(_ on: Bool) {
        guard on != browsing else { return }
        browsing = on
        if on { away.beginBrowsing() } else { away.endBrowsing() }
    }
}
