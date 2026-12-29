// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreBluetooth
import PocketKit
import UIKit

/// Hears the Mac while Pocket is closed (PocketWake.swift). Pocket offers a
/// Bluetooth service only its Mac knows; when the Mac writes there, iOS runs
/// Pocket for a few seconds, and what the Mac wrote is its news. iOS keeps the service
/// for a suspended app and brings an app it had closed back for it (state
/// restoration). Closing Pocket by swiping it away stops that until it is
/// opened again: iOS's rule.
@MainActor
final class WakeListener: NSObject {
    static let shared = WakeListener()
    private static let restoreID = "id.satuvisual.zenith.pocket.wake"

    private var manager: CBPeripheralManager?
    private var pairing: PocketPairing?
    private var follows: CBMutableCharacteristic?
    /// The service came back with the app: it isn't offered twice.
    private var restored = false
    /// The Live Activity's steps are wanted too.
    private(set) var followsSteps = false
    /// The last wake couldn't read the box.
    private var missed = false
    private var work: Task<Void, Never>?
    private var again = false
    private var assembler = PocketParcel.Assembler()
    /// The Mac's state as it came over Bluetooth, not looked at yet.
    private var parcel: Data?

    /// At launch, and when the pairing changes. Creating the manager is what
    /// asks for Bluetooth the first time.
    func start(_ next: PocketPairing?) {
        guard !PocketDemo.isOn, next != pairing || manager == nil else { return }
        pairing = next
        guard next != nil else {
            if let manager, manager.state == .poweredOn {
                manager.stopAdvertising()
                manager.removeAllServices()
            }
            manager = nil
            follows = nil
            return
        }
        if manager == nil {
            manager = CBPeripheralManager(delegate: self, queue: .main, options: [
                CBPeripheralManagerOptionRestoreIdentifierKey: Self.restoreID,
                CBPeripheralManagerOptionShowPowerAlertKey: false,
            ])
        } else {
            offer()
        }
    }

    func followSteps(_ on: Bool) {
        guard followsSteps != on else { return }
        followsSteps = on
        tellMac()
    }

    private func tellMac() {
        if let manager, manager.state == .poweredOn, let follows {
            manager.updateValue(followsValue, for: follows, onSubscribedCentrals: nil)
        }
    }

    private var followsValue: Data {
        var asks: PocketWake.Asks = []
        if followsSteps { asks.insert(.steps) }
        if missed { asks.insert(.again) }
        return asks.data
    }

    private func offer() {
        guard let manager, manager.state == .poweredOn, let pairing else { return }
        manager.stopAdvertising()
        manager.removeAllServices()
        let wake = CBMutableCharacteristic(type: CBUUID(nsuuid: pairing.wakeCharacteristicID), properties: [.write],
                                           value: nil, permissions: [.writeable])
        let follows = CBMutableCharacteristic(type: CBUUID(nsuuid: pairing.followsCharacteristicID), properties: [.read, .notify],
                                              value: nil, permissions: [.readable])
        self.follows = follows
        let service = CBMutableService(type: CBUUID(nsuuid: pairing.wakeServiceID), primary: true)
        let parcel = CBMutableCharacteristic(type: CBUUID(nsuuid: pairing.parcelCharacteristicID), properties: [.write],
                                             value: nil, permissions: [.writeable])
        service.characteristics = [wake, follows, parcel]
        manager.add(service)
    }

    private func advertise() {
        guard let manager, let pairing, !manager.isAdvertising else { return }
        manager.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [CBUUID(nsuuid: pairing.wakeServiceID)]])
    }

    // MARK: Awake

    /// The Mac has news: take it in, within the seconds iOS gives. A signal
    /// that comes meanwhile is taken in after it.
    private func woke(_ why: String) {
        let state = UIApplication.shared.applicationState
        guard state != .active else {
            WakeLog.add("\(why), open")
            parcel = nil
            // Open, it hears the Mac live.
            if missed { missed = false; tellMac() }
            return
        }
        guard work == nil else { again = true; return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "wake") { [weak self] in
            WakeLog.add("out of time")
            self?.work?.cancel()
        }
        work = Task {
            repeat {
                again = false
                let began = Date()
                let came = parcel
                parcel = nil
                let heard = await WakeWork.run(came)
                if !heard.read || missed {
                    missed = !heard.read
                    tellMac()
                }
                WakeLog.add("\(why), \(state == .background ? "background" : "inactive"), \(heard.log), \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            } while again && !Task.isCancelled
            work = nil
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}

extension WakeListener: @preconcurrency CBPeripheralManagerDelegate {
    func peripheralManager(_ peripheral: CBPeripheralManager, willRestoreState dict: [String: Any]) {
        guard let pairing, let kept = (dict[CBPeripheralManagerRestoredStateServicesKey] as? [CBMutableService])?
            .first(where: { $0.uuid == CBUUID(nsuuid: pairing.wakeServiceID) }),
              // An older Pocket's offer is replaced.
              kept.characteristics?.contains(where: { $0.uuid == CBUUID(nsuuid: pairing.parcelCharacteristicID) }) == true else { return }
        WakeLog.add("restored")
        restored = true
        follows = kept.characteristics?.first { $0.uuid == CBUUID(nsuuid: pairing.followsCharacteristicID) } as? CBMutableCharacteristic
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        WakeLog.add("bluetooth \(peripheral.state.rawValue)")
        guard peripheral.state == .poweredOn else { restored = false; return }
        if restored, follows != nil { advertise() } else { offer() }
        restored = false
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: (any Error)?) {
        WakeLog.add(error.map { "couldn't offer: \($0.localizedDescription)" } ?? "offered")
        if error == nil { advertise() }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        WakeLog.add("the Mac is here")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard request.characteristic.uuid == follows?.uuid else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        guard request.offset <= followsValue.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = followsValue.dropFirst(request.offset)
        peripheral.respond(to: request, withResult: .success)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        peripheral.respond(to: first, withResult: .success)
        for request in requests {
            guard let pairing, request.characteristic.uuid == CBUUID(nsuuid: pairing.parcelCharacteristicID) else { woke("wake"); continue }
            guard let value = request.value, let whole = assembler.add(value) else { continue }
            parcel = whole
            woke("parcel")
        }
    }
}

/// What a wake does: the Mac's state, as it came or else from its box, goes
/// to the widgets, the notifications and the Live Activity.
@MainActor
enum WakeWork {
    /// Whether the box was read, and how it went for the log.
    static func run(_ parcel: Data?) async -> (read: Bool, log: String) {
        guard let pairing = PairingStore.load() else { return (true, "not paired") }
        let before = WidgetVault.load()?.mac?.heardAt
        let began = Date()
        let box = parcel.flatMap {
            try? PocketSealer(pairing: pairing).unpack($0, as: PocketMacState.self, purpose: PocketPurpose.box(pairing.macBoxID))
        }.flatMap { $0.from == .mac ? $0 : nil }
        let read = await WidgetFeed.shared.refresh(pairing, phone: PhoneBattery.read(), box: box)
        guard let mac = WidgetVault.load()?.mac else { return (read, "nothing read") }
        let heard = mac.heardAt
        let took = Int(Date().timeIntervalSince(began) * 1000)
        await PocketHeard.tell(mac.state, heardAt: heard)
        let news = !read ? "couldn't read" : heard == before ? "no news" : "news \(Int(Date().timeIntervalSince(heard))) s old"
        return (read, "\(news), \(box == nil ? "network" : "bluetooth"), \(took) ms to read")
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
