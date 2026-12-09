// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import AVFoundation
import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, Wrong Password. The switch; while
/// it is on, after how many wrong passwords the photo is taken, whether it
/// goes to the iPhone, the last time it happened, and the folder. The camera's
/// permission is asked for when the switch is turned on, because that is
/// when it belongs. PocketIntruderWatcher does the rest.
struct PocketIntruderSection: View {
    @ObservedObject private var watcher = PocketIntruderWatcher.shared
    @AppStorage(PocketIntruderDefaults.enabled) private var enabled = false
    @AppStorage(PocketIntruderDefaults.tries) private var tries = PocketIntruderSettings.defaultTries
    @AppStorage(PocketIntruderDefaults.sendToPhone) private var sendToPhone = true
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)

    private let text = ZenithStrings.pocketIntruder(.enUS)

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketIntruder, footer: text.footer) {
            ZenithRow(text.enable, isOn: $enabled, info: text.enableCaption)
            if enabled {
                if camera == .denied || camera == .restricted {
                    ZenithRowStatus(text: text.cameraNeeded, symbol: "exclamationmark.triangle.fill", color: ZenithStatus.error)
                }
                ZenithRow(text.tries, selection: $tries) {
                    ForEach(PocketIntruderSettings.triesChoices, id: \.self) { count in
                        Text(text.tries(count)).tag(count)
                    }
                }
                ZenithRow(text.toPhone, isOn: $sendToPhone, info: text.toPhoneCaption)
                if let record = watcher.record {
                    ZenithRowStatus(text: text.last(record.attempts,
                                                    when: record.at.formatted(date: .abbreviated, time: .shortened)),
                                    symbol: "lock.trianglebadge.exclamationmark.fill", color: .secondary)
                }
                ZenithRow(text.photos, button: text.showFolder) { showFolder() }
            }
        }
        .onChange(of: enabled) { _, on in
            guard on, camera == .notDetermined else { return }
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { camera = AVCaptureDevice.authorizationStatus(for: .video) }
            }
        }
    }

    private func showFolder() {
        guard let folder = PocketIntruderWatcher.folder else { return }
        PrivateFileStore.createDirectory(at: folder)
        NSWorkspace.shared.open(folder)
    }
}
