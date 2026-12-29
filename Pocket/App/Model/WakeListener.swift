// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreBluetooth
import PocketKit
import UIKit

/// Hears the Mac while Pocket is closed (PocketWake.swift). Pocket stays
/// connected to the service only its Mac advertises; when the Mac's counter
/// moves, iOS runs Pocket for a few seconds and the Mac's box is read. iOS
/// keeps the connection for a suspended app and brings an app it had closed
/// back for it (state restoration). Closing Pocket by swiping it away stops
/// that until it is opened again: iOS's rule.
@MainActor
final class WakeListener: NSObject {
    static let shared = WakeListener()
    private static let restoreID = "id.satuvisual.zenith.pocket.wake"

    private var central: CBCentralManager?
    private var pairing: PocketPairing?
    private var mac: CBPeripheral?
    private var steps: CBCharacteristic?
    /// The Live Activity's steps are wanted too.
    private(set) var followsSteps = false
    private var work: Task<Void, Never>?
    private var again = false

    /// At launch, and when the pairing changes. Creating the manager is what
    /// asks for Bluetooth the first time.
    func start(_ next: PocketPairing?) {
        guard !PocketDemo.isOn, next != pairing || central == nil else { return }
        if let mac { central?.cancelPeripheralConnection(mac) }
        mac = nil
        steps = nil
        pairing = next
        guard next != nil else {
            if central?.state == .poweredOn { central?.stopScan() }
            central = nil
            return
        }
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main, options: [
                CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID,
                CBCentralManagerOptionShowPowerAlertKey: false,
            ])
        } else {
            look()
        }
    }

    func followSteps(_ on: Bool) {
        guard followsSteps != on else { return }
        followsSteps = on
        if let mac, mac.state == .connected, let steps { mac.setNotifyValue(on, for: steps) }
    }

    private var serviceID: CBUUID? { pairing.map { CBUUID(nsuuid: $0.wakeServiceID) } }

    /// Finds the Mac: one already connected to this iPhone, else by its
    /// advertisement, which iOS also watches for while Pocket is suspended.
    private func look() {
        guard let central, central.state == .poweredOn, let serviceID else { return }
        if let mac {
            if mac.state == .connected { mac.discoverServices([serviceID]) } else { central.connect(mac) }
        } else if let known = central.retrieveConnectedPeripherals(withServices: [serviceID]).first {
            take(known)
            return
        }
        // The Mac's Bluetooth address changes, so a pending connection alone
        // may wait for one that never comes back.
        if mac?.state != .connected { central.scanForPeripherals(withServices: [serviceID]) }
    }

    private func take(_ peripheral: CBPeripheral) {
        if let mac, mac.identifier != peripheral.identifier { central?.cancelPeripheralConnection(mac) }
        mac = peripheral
        peripheral.delegate = self
        central?.connect(peripheral)
    }

    // MARK: Awake

    /// The Mac has news: read it, within the seconds iOS gives. A signal
    /// that comes while one is being read is read after it.
    private func woke(_ why: String) {
        let state = UIApplication.shared.applicationState
        guard state != .active else { WakeLog.add("\(why), open"); return }
        guard work == nil else { again = true; return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "wake") { [weak self] in
            WakeLog.add("out of time")
            self?.work?.cancel()
        }
        work = Task {
            repeat {
                again = false
                let began = Date()
                let heard = await WakeWork.run()
                WakeLog.add("\(why), \(state == .background ? "background" : "inactive"), \(heard), \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            } while again && !Task.isCancelled
            work = nil
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}

extension WakeListener: @preconcurrency CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let kept = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
        WakeLog.add("restored")
        mac = kept
        kept.delegate = self
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        WakeLog.add("bluetooth \(central.state.rawValue)")
        look()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard mac?.identifier != peripheral.identifier || mac?.state != .connected else { return }
        take(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == mac?.identifier, let serviceID else { return }
        WakeLog.add("connected")
        central.stopScan()
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        guard peripheral.identifier == mac?.identifier else { return }
        WakeLog.add("couldn't connect: \(error?.localizedDescription ?? "-")")
        mac = nil
        look()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        guard peripheral.identifier == mac?.identifier else { return }
        WakeLog.add("disconnected: \(error?.localizedDescription ?? "-")")
        steps = nil
        look()
    }
}

extension WakeListener: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard peripheral.identifier == mac?.identifier, let pairing else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            // Zenith quit while the Macs' link stayed: wait for it to advertise.
            WakeLog.add("no service")
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([CBUUID(nsuuid: pairing.wakeCharacteristicID), CBUUID(nsuuid: pairing.stepsCharacteristicID)],
                                           for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral.identifier == mac?.identifier, let serviceID else { return }
        steps = nil
        peripheral.discoverServices([serviceID])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        guard peripheral.identifier == mac?.identifier, let pairing else { return }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == CBUUID(nsuuid: pairing.wakeCharacteristicID) {
                peripheral.setNotifyValue(true, for: characteristic)
            } else {
                steps = characteristic
                if followsSteps { peripheral.setNotifyValue(true, for: characteristic) }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard let pairing, characteristic.uuid == CBUUID(nsuuid: pairing.wakeCharacteristicID) else { return }
        if let error { WakeLog.add("couldn't listen: \(error.localizedDescription)"); return }
        // Back near the Mac: what happened meanwhile.
        if characteristic.isNotifying { woke("listening") }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard error == nil else { return }
        woke(characteristic.uuid == steps?.uuid ? "step" : "wake")
    }
}

/// What a wake does: the Mac's box is read for the widgets.
@MainActor
enum WakeWork {
    /// How it went, for the log.
    static func run() async -> String {
        guard let pairing = PairingStore.load() else { return "not paired" }
        let before = WidgetVault.load()?.mac?.heardAt
        await WidgetFeed.shared.refresh(pairing, phone: PhoneBattery.read())
        guard let heard = WidgetVault.load()?.mac?.heardAt else { return "nothing read" }
        return heard == before ? "no news" : "news \(Int(Date().timeIntervalSince(heard))) s old"
    }
}

/// The last wakes, in a small file: whether the Mac reaches a closed Pocket.
/// It holds times and outcomes, nothing of what was read.
@MainActor
enum WakeLog {
    private static let kept = 300
    private static let url = URL.cachesDirectory.appending(path: "wakes.log")

    static func add(_ line: String) {
        var lines = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        lines.append("\(Date.now.formatted(.iso8601.time(includingFractionalSeconds: true))) \(line)")
        try? Data(lines.suffix(kept).joined(separator: "\n").utf8)
            .write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
