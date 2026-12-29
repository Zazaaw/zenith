// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreBluetooth
import Foundation
import os

/// Zenith fork: wakes a closed Pocket over Bluetooth (PocketWake.swift). The
/// Mac advertises one service whose id comes from the pairing, and moves a
/// counter on it once the box holds the news. No content travels here.
/// Used on the main thread; Bluetooth answers there too.
final class PocketBeacon: NSObject, CBPeripheralManagerDelegate {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "vorssaint", category: "pocket.beacon")

    private var manager: CBPeripheralManager?
    private var service: CBUUID?
    private var wakeID: CBUUID?
    private var stepsID: CBUUID?
    private var wake: CBMutableCharacteristic?
    private var steps: CBMutableCharacteristic?
    private var stepListeners: Set<UUID> = []
    private var counter = UInt32.random(in: 0...UInt32.max / 2)
    /// Signals the Bluetooth queue had no room for.
    private var unsent: Set<CBUUID> = []

    /// Whether a phone shows a Live Activity that follows the steps.
    var followsSteps: Bool { !stepListeners.isEmpty }

    func start(_ pairing: PocketPairing) {
        stop()
        guard BatteriesBluetoothAccess.isDeclared,
              CBManager.authorization != .denied, CBManager.authorization != .restricted else { return }
        service = CBUUID(nsuuid: pairing.wakeServiceID)
        wakeID = CBUUID(nsuuid: pairing.wakeCharacteristicID)
        stepsID = CBUUID(nsuuid: pairing.stepsCharacteristicID)
        manager = CBPeripheralManager(delegate: self, queue: .main,
                                      options: [CBPeripheralManagerOptionShowPowerAlertKey: false])
    }

    func stop() {
        if let manager {
            manager.delegate = nil
            if manager.state == .poweredOn {
                manager.stopAdvertising()
                manager.removeAllServices()
            }
        }
        manager = nil
        clear()
    }

    /// The box was just written: tell the phone to read it.
    func signal(steps onlySteps: Bool) {
        counter &+= 1
        send(onlySteps ? steps : wake)
    }

    private func clear() {
        wake = nil
        steps = nil
        stepListeners = []
        unsent = []
    }

    private func send(_ characteristic: CBMutableCharacteristic?) {
        guard let manager, manager.state == .poweredOn, let characteristic else { return }
        if manager.updateValue(PocketWake.payload(counter), for: characteristic, onSubscribedCentrals: nil) {
            unsent.remove(characteristic.uuid)
            Self.log.notice("signal \(characteristic.uuid == self.wakeID ? "wake" : "steps", privacy: .public) to \(characteristic.subscribedCentrals?.count ?? 0)")
        } else {
            unsent.insert(characteristic.uuid)
        }
    }

    // MARK: CBPeripheralManagerDelegate

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        Self.log.notice("state \(peripheral.state.rawValue)")
        clear()
        guard peripheral.state == .poweredOn, let service, let wakeID, let stepsID else { return }
        let wake = CBMutableCharacteristic(type: wakeID, properties: [.notify], value: nil, permissions: [.readable])
        let steps = CBMutableCharacteristic(type: stepsID, properties: [.notify], value: nil, permissions: [.readable])
        self.wake = wake
        self.steps = steps
        let offer = CBMutableService(type: service, primary: true)
        offer.characteristics = [wake, steps]
        peripheral.removeAllServices()
        peripheral.add(offer)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard peripheral === manager, error == nil else {
            Self.log.error("service refused: \(error?.localizedDescription ?? "-", privacy: .public)")
            return
        }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service.uuid]])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        Self.log.notice("advertising \(error?.localizedDescription ?? "on", privacy: .public)")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        guard peripheral === manager else { return }
        Self.log.notice("phone listens")
        if characteristic.uuid == stepsID { stepListeners.insert(central.identifier) }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        guard peripheral === manager else { return }
        Self.log.notice("phone stopped listening")
        if characteristic.uuid == stepsID { stepListeners.remove(central.identifier) }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        if let wakeID, unsent.contains(wakeID) { send(wake) }
        if let stepsID, unsent.contains(stepsID) { send(steps) }
    }
}
