// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import CoreBluetooth
import Foundation

/// Zenith fork: locks the Mac when the person's iPhone walks away. The Mac
/// listens to the Bluetooth the phone sends on its own (no app needs to be
/// open on it), keeps the signal of the phone picked in Settings, and lets
/// PocketAwayTracker decide. It listens only while the lock is on and the
/// screen is unlocked, or while Settings shows the picker; never in tests,
/// the selftest or the catalog. Its state is used on the main thread.
final class PocketAwayLock: NSObject, ObservableObject, CBCentralManagerDelegate, @unchecked Sendable {
    static let shared = PocketAwayLock()

    /// Named devices heard lately, strongest first, for the picker.
    @Published private(set) var nearby: [PocketAwayDevice] = []
    /// The chosen phone's smoothed signal, nil while it isn't heard.
    @Published private(set) var phoneSignal: Int?
    /// When this last locked the Mac.
    @Published private(set) var lastLock: Date?
    /// Bluetooth is off or Zenith may not use it.
    @Published private(set) var bluetoothBlocked = false

    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.away", qos: .utility)
    /// Belongs to `queue`.
    private var central: CBCentralManager?
    private var scanning = false

    // Main thread.
    private var settings = PocketAwaySettings.current()
    private var tracker = PocketAwayTracker()
    private var browsers = 0
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var heard: [String: PocketAwayDevice] = [:]
    private var screenLocked = false

    private override init() {
        super.init()
        let stamp = UserDefaults.standard.double(forKey: PocketAwayDefaults.lastLock)
        lastLock = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    // MARK: Control

    /// At launch and whenever a preference changes.
    func syncWithPreferences() {
        if observers.isEmpty, !ZenithQuiet.isOn {
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                queue: .main) { [weak self] _ in self?.preferencesChanged() })
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.tracker.woke(at: Date())
                })
        }
        preferencesChanged()
    }

    /// Settings shows the picker: listen even while the lock is off.
    func beginBrowsing() {
        browsers += 1
        update()
    }

    func endBrowsing() {
        browsers = max(0, browsers - 1)
        update()
    }

    /// The person picked `device` as their iPhone.
    func choose(_ device: PocketAwayDevice) {
        let defaults = UserDefaults.standard
        defaults.set(device.id, forKey: PocketAwayDefaults.phoneID)
        defaults.set(device.name, forKey: PocketAwayDefaults.phoneName)
        tracker = PocketAwayTracker()
        preferencesChanged()
    }

    private func preferencesChanged() {
        let next = PocketAwaySettings.current()
        // Following the phone's new address (same name) is the same phone.
        let samePhone = next.phoneName.isEmpty ? next.phoneID == settings.phoneID : next.phoneName == settings.phoneName
        if !samePhone {
            tracker = PocketAwayTracker()
            phoneSignal = nil
        }
        settings = next
        update()
    }

    /// Starts or stops listening and the check timer.
    private func update() {
        guard !ZenithQuiet.isOn, BatteriesBluetoothAccess.isDeclared else { return }
        let guarding = settings.isReady
        let listen = browsers > 0 || (guarding && !screenLocked)
        if guarding || browsers > 0 {
            if timer == nil {
                let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
                timer.tolerance = 0.5
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
        } else {
            timer?.invalidate()
            timer = nil
            tracker = PocketAwayTracker()
            phoneSignal = nil
            heard.removeAll()
            nearby = []
        }
        queue.async { [self] in
            scanning = listen
            if listen {
                if central == nil {
                    central = CBCentralManager(delegate: self, queue: queue,
                                               options: [CBCentralManagerOptionShowPowerAlertKey: false])
                }
                startIfReady()
            } else if let central {
                central.stopScan()
                central.delegate = nil
                self.central = nil
            }
        }
    }

    /// Every 2 s: the screen's state, the picker's list, and the decision.
    private func tick() {
        let now = Date()
        let locked = FaceUnlockScreenLock.isLocked()
        if locked != screenLocked {
            screenLocked = locked
            update()
        }
        heard = heard.filter { now.timeIntervalSince($0.value.seen) < 20 }
        let list = heard.values.sorted { $0.rssi > $1.rssi }
        if list != nearby { nearby = list }
        let signal = tracker.smoothed.flatMap { value -> Int? in
            guard let seen = tracker.lastSeen, now.timeIntervalSince(seen) < 15 else { return nil }
            return Int(value.rounded())
        }
        if signal != phoneSignal { phoneSignal = signal }

        guard settings.isReady else { return }
        guard tracker.shouldLock(now: now, threshold: settings.threshold, delay: settings.delay, locked: locked) else { return }
        tracker.reset()
        lastLock = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: PocketAwayDefaults.lastLock)
        QuickTogglesService.shared.lockScreenForRemote()
    }

    // MARK: Bluetooth (on `queue`)

    private func startIfReady() {
        guard scanning, let central, central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let blocked = central.state == .poweredOff || central.state == .unauthorized || central.state == .unsupported
        DispatchQueue.main.async { [weak self] in
            if self?.bluetoothBlocked != blocked { self?.bluetoothBlocked = blocked }
        }
        startIfReady()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // Apple devices only (company 0x004C); the phone's own adverts.
        guard let maker = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              maker.count >= 2, maker[maker.startIndex] == 0x4C, maker[maker.startIndex + 1] == 0x00 else { return }
        let id = peripheral.identifier.uuidString
        let name = peripheral.name
        let rssi = RSSI.intValue
        DispatchQueue.main.async { [weak self] in self?.received(id: id, name: name, rssi: rssi) }
    }

    // MARK: Readings (main thread)

    private func received(id: String, name: String?, rssi: Int) {
        let now = Date()
        if PocketAwayMatch.isPhone(id: id, name: name, settings: settings) {
            tracker.heard(rssi: rssi, at: now, threshold: settings.threshold)
            // The address rotated and macOS still knows the name: follow it.
            if id != settings.phoneID, let name, name == settings.phoneName {
                settings.phoneID = id
                UserDefaults.standard.set(id, forKey: PocketAwayDefaults.phoneID)
            }
        }
        guard browsers > 0, let name, !name.isEmpty, rssi < 0, rssi > -127 else { return }
        var device = heard[id] ?? PocketAwayDevice(id: id, name: name, rssi: rssi, seen: now)
        device.name = name
        device.rssi = Int((Double(device.rssi) * 0.6 + Double(rssi) * 0.4).rounded())
        device.seen = now
        heard[id] = device
    }
}
