// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreBluetooth
import Foundation
import os

/// Zenith fork: wakes a closed Pocket over Bluetooth (PocketWake.swift). The
/// phone offers one service whose id comes from the pairing; the Mac finds
/// it, over the link macOS already keeps to the iPhone or by its
/// advertisement, and writes the sealed state there (PocketParcel.swift), or
/// only a counter to a Pocket that can't take it. Used on the main thread; Bluetooth answers there.
final class PocketBeacon: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "vorssaint", category: "pocket.beacon")
    /// What an iPhone offers on macOS's own link to it: Continuity, Battery
    /// and Current Time. Any of them finds the iPhone among what's connected.
    private static let iPhoneServices = ["D0611E78-BBB4-4591-A5F8-487910AE4366", "180F", "1805"].map(CBUUID.init(string:))
    /// How often an unreached phone is looked for again.
    private static let lookEvery: TimeInterval = 60

    private var manager: CBCentralManager?
    private var service: CBUUID?
    private var wakeID: CBUUID?
    private var followsID: CBUUID?
    private var parcelID: CBUUID?
    /// Devices being asked whether they are the phone (Bluetooth keeps none alive itself).
    private var asked: [UUID: CBPeripheral] = [:]
    private var phone: CBPeripheral?
    private var wake: CBCharacteristic?
    private var parcel: CBCharacteristic?
    /// The state as last written to the box, sealed for this link.
    private var state: Data?
    /// What is left to write of the parcel on its way.
    private var parts: ArraySlice<Data> = []
    private var lookTimer: Timer?
    private var counter: UInt32 = 0
    /// The last signal the phone took; behind `counter`, it missed some.
    private var heard: UInt32 = 0
    private var writing: UInt32?

    /// Reads of the box in a row that failed on the phone.
    private var misses = 0
    private var againTimer: Timer?

    /// Whether the phone shows a Live Activity that follows the steps.
    private(set) var followsSteps = false

    func start(_ pairing: PocketPairing) {
        stop()
        guard BatteriesBluetoothAccess.isDeclared,
              CBManager.authorization != .denied, CBManager.authorization != .restricted else { return }
        service = CBUUID(nsuuid: pairing.wakeServiceID)
        wakeID = CBUUID(nsuuid: pairing.wakeCharacteristicID)
        followsID = CBUUID(nsuuid: pairing.followsCharacteristicID)
        parcelID = CBUUID(nsuuid: pairing.parcelCharacteristicID)
        manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func stop() {
        lookTimer?.invalidate(); lookTimer = nil
        misses = 0
        if let manager {
            manager.delegate = nil
            if manager.state == .poweredOn {
                manager.stopScan()
                asked.values.forEach(manager.cancelPeripheralConnection)
            }
        }
        manager = nil
        state = nil
        asked = [:]
        lost()
    }

    /// The state in the box now, for the next signal.
    func carry(_ sealed: Data?) { state = sealed }

    /// The box was just written: tell the phone.
    func signal() {
        againTimer?.invalidate(); againTimer = nil
        counter &+= 1
        send()
    }

    /// The phone woke but its network didn't: the same news once more, later.
    private func missed() {
        misses += 1
        againTimer?.invalidate(); againTimer = nil
        guard let wait = PocketWake.wait(afterMisses: misses) else { misses = 0; return }
        Self.log.notice("phone couldn't read, again in \(Int(wait)) s")
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in self?.signal() }
        RunLoop.main.add(timer, forMode: .common)
        againTimer = timer
    }

    private func lost() {
        phone = nil
        wake = nil
        parcel = nil
        parts = []
        writing = nil
        followsSteps = false
        againTimer?.invalidate(); againTimer = nil
    }

    private func send() {
        guard let phone, let wake, phone.state == .connected, writing == nil else { return }
        writing = counter
        if parcel != nil, let state {
            // What fits one packet: longer writes would be cut up again below.
            let size = min(phone.maximumWriteValueLength(for: .withoutResponse), 512)
            parts = PocketParcel.parts(state, counter: counter, size: size)[...]
            if !parts.isEmpty {
                Self.log.notice("sending \(state.count) bytes in \(self.parts.count) parts")
                sendPart()
                return
            }
        }
        phone.writeValue(PocketWake.payload(counter), for: wake, type: .withResponse)
    }

    private func sendPart() {
        guard let phone, let parcel, let part = parts.popFirst() else { return }
        phone.writeValue(part, for: parcel, type: .withResponse)
    }

    // MARK: Finding the phone

    private func look() {
        guard let manager, manager.state == .poweredOn, let service, wake == nil else { return }
        for device in manager.retrieveConnectedPeripherals(withServices: [service] + Self.iPhoneServices) { ask(device) }
        if !manager.isScanning { manager.scanForPeripherals(withServices: [service]) }
    }

    private func ask(_ device: CBPeripheral) {
        guard let manager, let service else { return }
        asked[device.identifier] = device
        device.delegate = self
        if device.state == .connected { device.discoverServices([service]) } else { manager.connect(device) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        Self.log.notice("state \(central.state.rawValue)")
        lookTimer?.invalidate(); lookTimer = nil
        asked = [:]
        lost()
        guard central.state == .poweredOn else { return }
        let timer = Timer(timeInterval: Self.lookEvery, repeats: true) { [weak self] _ in self?.look() }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        lookTimer = timer
        look()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard central === manager, wake == nil else { return }
        Self.log.notice("phone advertises")
        ask(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, let service else { return }
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === manager else { return }
        asked[peripheral.identifier] = nil
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === manager else { return }
        asked[peripheral.identifier] = nil
        guard peripheral.identifier == phone?.identifier else { return }
        Self.log.notice("phone left")
        lost()
        look()
    }

    // MARK: On the phone

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard asked[peripheral.identifier] != nil, let service, let wakeID, let followsID, let parcelID else { return }
        guard let offer = peripheral.services?.first(where: { $0.uuid == service }) else {
            // Another device, or Pocket isn't running there: asked again
            // later, or as soon as it advertises.
            Self.log.notice("no Pocket there")
            if let manager, manager.state == .poweredOn, !manager.isScanning { manager.scanForPeripherals(withServices: [service]) }
            return
        }
        peripheral.discoverCharacteristics([wakeID, followsID, parcelID], for: offer)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard asked[peripheral.identifier] != nil, let service else { return }
        if peripheral.identifier == phone?.identifier { lost() }
        peripheral.discoverServices([service])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard asked[peripheral.identifier] != nil, wake == nil,
              let found = service.characteristics?.first(where: { $0.uuid == wakeID }) else { return }
        Self.log.notice("phone found")
        phone = peripheral
        wake = found
        parcel = service.characteristics?.first { $0.uuid == parcelID }
        parts = []
        writing = nil
        manager?.stopScan()
        if let follows = service.characteristics?.first(where: { $0.uuid == followsID }) {
            peripheral.setNotifyValue(true, for: follows)
            peripheral.readValue(for: follows)
        }
        // What it missed while it was away.
        if counter != heard { send() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral.identifier == phone?.identifier, characteristic.uuid == followsID, error == nil else { return }
        let asks = PocketWake.Asks(characteristic.value)
        followsSteps = asks.contains(.steps)
        if asks.contains(.again) { missed() } else { misses = 0 }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral.identifier == phone?.identifier, let sent = writing else { return }
        if error == nil, !parts.isEmpty { sendPart(); return }
        writing = nil
        if let error {
            Self.log.notice("signal lost: \(error.localizedDescription, privacy: .public)")
            lost()
            return
        }
        Self.log.notice("signal heard")
        heard = sent
        if counter != heard { send() }
    }
}
