// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import PocketKit
import SwiftUI

/// The Shelf: which modules are on, their order, the island bar's pins,
/// and opening one. Kept on this iPhone (`PocketModulePrefs`).
extension PocketModel {
    static let modulesKey = "pocket.modules"

    static func loadModules(_ defaults: UserDefaults = .standard) -> PocketModulePrefs {
        guard let data = defaults.data(forKey: modulesKey),
              let prefs = try? JSONDecoder().decode(PocketModulePrefs.self, from: data) else { return .standard }
        return prefs
    }

    /// The island bar, left to right.
    var barTabs: [Tab] {
        [.home, .claude, .mac] + modules.pinned.map { .module($0) } + [.shelf]
    }

    /// Where a tab sits, for the way a page slides in: a module opened from
    /// the Shelf comes in from beyond it.
    func position(of tab: Tab) -> Int {
        barTabs.firstIndex(of: tab) ?? barTabs.count
    }

    /// Opens a module: its page, or Pocket Files' sheet. One that is off
    /// opens the Shelf instead, where it can be turned on.
    func open(_ module: PocketModuleID) {
        guard modules.isOn(module) else {
            if tab == .shelf { show("\(module.title) is off. Hold it on the Shelf to turn it on.", ok: false) }
            tab = .shelf
            return
        }
        switch module.kind {
        case .page: tab = .module(module)
        case .sheet: showingFiles = true
        case .cover: showingCamera = true
        }
    }

    func setModule(_ module: PocketModuleID, on: Bool) {
        update { $0.setOn(module, on) }
        if !on, tab == .module(module) { tab = .shelf }
    }

    /// Pins or unpins; says so when the bar is full.
    func pin(_ module: PocketModuleID, _ pin: Bool) {
        var next = modules
        guard next.setPinned(module, pin) else {
            show(modules.isOn(module) ? "The island holds \(PocketModulePrefs.maxPins). Unpin one first."
                                       : "Turn \(module.title) on to pin it.", ok: false)
            return
        }
        update { $0 = next }
    }

    func moveModule(_ module: PocketModuleID, to index: Int) {
        update { $0.move(module, to: index) }
    }

    private func update(_ change: (inout PocketModulePrefs) -> Void) {
        var next = modules
        change(&next)
        guard next != modules else { return }
        setModules(next)
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.modulesKey) }
    }

    /// One line under a module's name, from what the Mac last said.
    func caption(_ module: PocketModuleID) -> String {
        guard modules.isOn(module) else { return "off" }
        switch module {
        case .remote:
            guard let offer = state?.remote else { return "off on the Mac" }
            return offer.far != nil ? "Wi-Fi + internet" : "on the same Wi-Fi"
        case .files:
            return "browse your Mac"
        case .devices:
            let count = batteryItems.count
            return count == 1 ? "1 battery" : "\(count) batteries"
        case .throwing:
            return "through the notch"
        case .camera:
            return "lands on your Mac"
        case .deck:
            guard deckOn else { return state == nil ? "keys for your Mac" : "off on the Mac" }
            guard let deck else { return "on its way" }
            let count = PocketDeckPresentation.keyCount(deck)
            return count == 1 ? "1 key" : "\(count) keys"
        case .wallet:
            return "opens with Face ID"
        case .renew:
            return PocketRenewPresentation.caption(state?.renew, now: Date())
        case .drive:
            return PocketDrivePresentation.caption(linked: DriveStore.shared.key != nil, open: DriveStore.shared.openLinks, fresh: DriveStore.shared.freshAnswers)
        case .projects:
            return PocketProjectsPresentation.caption(ProjectsStore.shared.projects)
        case .power:
            return PocketPowerPresentation.caption(PowerStore.shared.power, now: Date())
        case .motor:
            return PocketMotorPresentation.caption(MotorStore.shared.motor, now: Date())
        case .places:
            return PocketPlacesPresentation.caption(PlacesStore.shared.places)
        case .alarm:
            return PocketAlarmPresentation.caption(AlarmStore.shared.alarm, now: Date())
        case .meetings:
            return PocketMeetingsPresentation.caption(MeetingStore.shared.meetings)
        case .wifi:
            return PocketWifiPresentation.caption(WifiStore.shared.wifi)
        case .screens:
            return PocketScreensPresentation.caption(ScreensStore.shared.screens, later: LaterStore.shared.items, now: Date())
        }
    }
}

extension PocketModuleID {
    enum Kind { case page, sheet, cover }

    var kind: Kind {
        switch self {
        case .files: .sheet
        case .camera: .cover
        default: .page
        }
    }

    var title: String {
        switch self {
        case .remote: "Remote"
        case .files: "Files"
        case .devices: "Devices"
        case .throwing: "Throw"
        case .camera: "Camera"
        case .deck: "Deck"
        case .wallet: "Wallet"
        case .renew: "Renew"
        case .drive: "Drive"
        case .projects: "Projects"
        case .power: "Power"
        case .motor: "Motor"
        case .places: "Places"
        case .alarm: "Alarm"
        case .meetings: "Meetings"
        case .wifi: "Wi-Fi"
        case .screens: "Screens"
        }
    }

    var symbol: String {
        switch self {
        case .remote: "av.remote.fill"
        case .files: "folder.fill"
        case .devices: "battery.75percent"
        case .throwing: "arrow.up.forward.circle.fill"
        case .camera: "camera.fill"
        case .deck: "square.grid.3x3.fill"
        case .wallet: "wallet.bifold.fill"
        case .renew: "arrow.triangle.2.circlepath"
        case .drive: "externaldrive.fill.badge.icloud"
        case .projects: "macwindow.on.rectangle"
        case .power: "bolt.fill"
        case .motor: "moped.fill"
        case .places: "mappin.and.ellipse"
        case .alarm: "alarm.fill"
        case .meetings: "waveform"
        case .wifi: "wifi"
        case .screens: "photo.on.rectangle.angled"
        }
    }

    var tint: Color {
        switch self {
        case .remote: K.amber
        case .files: K.blue
        case .devices: K.emerald
        case .throwing: K.purple
        case .camera: K.red
        case .deck: K.blue
        case .wallet: K.teal
        case .renew: K.leaf
        case .drive: DriveInk.at(0)
        case .projects: DriveInk.at(1)
        case .power: K.amber
        case .motor: K.red
        case .places: K.emerald
        case .alarm: K.amber
        case .meetings: K.ember
        case .wifi: K.leaf
        case .screens: K.blue
        }
    }
}

extension K {
    /// A colour the Mac names (`PocketMacSettings.Toggle.tint`); grey when unknown.
    static func named(_ name: String) -> Color {
        switch name {
        case "blue": blue
        case "purple": purple
        case "amber": amber
        case "emerald": emerald
        case "red": red
        default: muted
        }
    }
}
