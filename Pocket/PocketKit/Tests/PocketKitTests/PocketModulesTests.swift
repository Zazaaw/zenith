// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketModulesTests {
    private func pin(_ prefs: inout PocketModulePrefs, _ id: PocketModuleID, _ on: Bool) -> Bool {
        prefs.setPinned(id, on)
    }

    @Test func standardKeepsTheOldBar() {
        let prefs = PocketModulePrefs.standard
        #expect(prefs.order == PocketModuleID.allCases)
        #expect(prefs.pinned == [.remote, .devices])
        #expect(prefs.on == PocketModuleID.allCases)
        #expect(!prefs.hasRoom)
    }

    @Test func normalizes() {
        // Duplicates dropped, missing modules added at the end, pins only
        // those on, in the Shelf's order, and no more than fit.
        let prefs = PocketModulePrefs(order: [.devices, .devices], off: [.files], pinned: [.files, .remote, .devices, .remote])
        #expect(prefs.order == [.devices, .remote, .files, .throwing, .camera, .deck, .wallet, .renew, .drive, .projects, .power, .motor, .places, .alarm, .meetings, .wifi, .screens])
        #expect(prefs.pinned == [.devices, .remote])
    }

    @Test func offUnpins() {
        var prefs = PocketModulePrefs.standard
        prefs.setOn(.remote, false)
        #expect(!prefs.isOn(.remote) && !prefs.isPinned(.remote))
        #expect(prefs.on == [.files, .devices, .throwing, .camera, .deck, .wallet, .renew, .drive, .projects, .power, .motor, .places, .alarm, .meetings, .wifi, .screens])
        // Off can't be pinned; on again, it can.
        #expect(!pin(&prefs, .remote, true))
        prefs.setOn(.remote, true)
        #expect(pin(&prefs, .remote, true))
        #expect(prefs.pinned == [.remote, .devices])
    }

    @Test func pinsFitTheBar() {
        var prefs = PocketModulePrefs.standard
        #expect(!pin(&prefs, .files, true))
        #expect(prefs.pinned == [.remote, .devices])
        #expect(pin(&prefs, .remote, true)) // already pinned: fine, unchanged
        #expect(pin(&prefs, .devices, false))
        #expect(pin(&prefs, .files, true))
        #expect(prefs.pinned == [.remote, .files])
    }

    @Test func moveKeepsPinsInShelfOrder() {
        var prefs = PocketModulePrefs.standard
        prefs.move(.devices, to: 0)
        #expect(prefs.order == [.devices, .remote, .files, .throwing, .camera, .deck, .wallet, .renew, .drive, .projects, .power, .motor, .places, .alarm, .meetings, .wifi, .screens])
        #expect(prefs.pinned == [.devices, .remote])
        prefs.move(.devices, to: 99)
        #expect(prefs.order == [.remote, .files, .throwing, .camera, .deck, .wallet, .renew, .drive, .projects, .power, .motor, .places, .alarm, .meetings, .wifi, .screens, .devices])
        prefs.move(.files, to: -3)
        #expect(prefs.order == [.files, .remote, .throwing, .camera, .deck, .wallet, .renew, .drive, .projects, .power, .motor, .places, .alarm, .meetings, .wifi, .screens, .devices])
    }

    @Test func readsUnknownModules() throws {
        let json = Data(#"{"order":["meter","files"],"off":["dial","devices"],"pinned":["meter","files"]}"#.utf8)
        let prefs = try JSONDecoder().decode(PocketModulePrefs.self, from: json)
        #expect(prefs.order == [.files, .remote, .devices, .throwing, .camera, .deck, .wallet, .renew, .drive, .projects, .power, .motor, .places, .alarm, .meetings, .wifi, .screens])
        #expect(prefs.off == [.devices])
        #expect(PocketModuleID.throwing.rawValue == "throw")
        #expect(prefs.pinned == [.files])
        let again = try JSONDecoder().decode(PocketModulePrefs.self, from: JSONEncoder().encode(prefs))
        #expect(again == prefs)
    }

    @Test func settingsTravel() throws {
        var state = PocketMacState(macName: "Mac")
        state.settings = PocketMacSettings(toggles: [
            .init(id: "mechakey", title: "Keyboard sounds", detail: "on", symbol: "keyboard", tint: "purple", on: true),
        ])
        let back = try JSONDecoder().decode(PocketMacState.self, from: JSONEncoder().encode(state))
        #expect(back.settings == state.settings)
        for command in [PocketCommand.setSetting(id: "mechakey", on: false), .throwHold(true), .throwHold(false)] {
            #expect(try JSONDecoder().decode(PocketCommand.self, from: JSONEncoder().encode(command)) == command)
        }
    }
}
