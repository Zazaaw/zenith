// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, Remote. The three modes the phone's
/// Remote tab may use, each its own switch; the screen's quality, frame rate,
/// display, question, island and idle stop under it while it is on; and the
/// two permissions the modes need, granted or not, with the shared
/// `PermissionRow`. The section only writes `PocketRemoteDefaults`;
/// PocketRemotePart follows them live.
struct PocketRemoteSection: View {
    @AppStorage(PocketRemoteDefaults.buttons) private var buttons = true
    @AppStorage(PocketRemoteDefaults.trackpad) private var trackpad = true
    @AppStorage(PocketRemoteDefaults.screen) private var screen = true
    @AppStorage(PocketRemoteDefaults.screenAsk) private var askFirst = false
    @AppStorage(PocketRemoteDefaults.screenQuality) private var quality = PocketScreenQuality.balanced.rawValue
    @AppStorage(PocketRemoteDefaults.screenFPS) private var fps = 60
    @AppStorage(PocketRemoteDefaults.screenDisplay) private var display = 0
    @AppStorage(PocketRemoteDefaults.showInNotch) private var showInNotch = true
    @AppStorage(PocketRemoteDefaults.idleMinutes) private var idleMinutes = 10
    @AppStorage(PocketRemoteDefaults.unlock) private var unlock = false

    @State private var displays: [PocketDisplay] = []

    private let text = ZenithStrings.pocketRemote(.enUS)

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketRemote, footer: text.footer) {
            ZenithRow(text.buttons, isOn: $buttons, info: text.buttonsCaption)
            ZenithRow(text.trackpad, isOn: $trackpad, info: text.trackpadCaption)
            ZenithRow(text.screen, isOn: $screen, info: text.screenCaption)
            if screen {
                ZenithRow(text.quality, selection: $quality, info: text.qualityCaption) {
                    Text(text.saver).tag(PocketScreenQuality.saver.rawValue)
                    Text(text.balanced).tag(PocketScreenQuality.balanced.rawValue)
                    Text(text.sharp).tag(PocketScreenQuality.sharp.rawValue)
                }
                ZenithRow(text.frameRate, selection: $fps) {
                    Text(text.fps30).tag(30)
                    Text(text.fps60).tag(60)
                }
                if displays.count > 1 {
                    ZenithRow(text.display, selection: $display) {
                        Text(text.mainDisplay).tag(0)
                        ForEach(displays) { display in
                            Text(display.name).tag(Int(display.id))
                        }
                    }
                }
                ZenithRow(text.askFirst, isOn: $askFirst, info: text.askFirstCaption)
                ZenithRow(text.showInNotch, isOn: $showInNotch, info: text.showInNotchCaption)
                ZenithRow(text.idle, selection: $idleMinutes, info: text.idleCaption) {
                    ForEach(PocketRemoteRules.idleChoices, id: \.self) { minutes in
                        Text(minutes == 0 ? text.never : text.minutes(minutes)).tag(minutes)
                    }
                }
            }
            if trackpad || screen {
                ZenithRow(text.unlock, isOn: $unlock,
                          info: PocketRemoteUnlock.isReady ? text.unlockCaption : text.unlockNeedsPassword)
            }
            if buttons || trackpad || unlock {
                PermissionRow(kind: .accessibility).padding(.vertical, 8)
            }
            if screen {
                PermissionRow(kind: .screenRecording).padding(.vertical, 8)
            }
        }
        .onAppear { displays = PocketRemoteDisplays.current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = PocketRemoteDisplays.current()
        }
    }
}
