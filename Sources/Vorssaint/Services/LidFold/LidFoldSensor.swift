// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual
//
// How the lid angle sensor is found, opened read-only and read follows
// Softfold by Reff Wu (https://github.com/ReffWu/softfold, MIT License,
// Copyright (c) 2026 Reff Wu and Copyright (c) 2026 Noveum.ai,
// Sources/LidSensor.swift) and Lid Plane by Jhey
// (https://github.com/jh3y/lid-plane, GPL-3.0-or-later, Sources/LidPlane/Sensor.swift).
// Zenith adds the input-report callback for the resting lid. Notices in About.

import Foundation
import IOKit
import IOKit.hid

// Zenith fork: Lid Fold's sensor. Apple's lid angle sensor is an
// undocumented HID device; it is opened without seizing it and only read.
// At rest the device's own input reports arrive by callback (about once a
// second, and when the angle changes), each answered by one precise read;
// nothing polls. While the desktop folds the service asks for tracking,
// which also reads the feature report at the sensor's own cadence
// (`LidFoldCadence`), and while the lid rests
// below the open angle it reads every 100 ms (`LidFoldReadMode`). Device
// work and reads run on one serial queue, where `onAngle` is called; the
// report callback arrives on the main run loop and hops there.

final class LidFoldSensor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.lid-fold.sensor", qos: .userInteractive)
    private var device: IOHIDDevice?
    private var buffer: UnsafeMutablePointer<UInt8>?
    private var precise = false
    private var mode = LidFoldReadMode.callbacks
    private var timer: DispatchSourceTimer?
    private var cadence = LidFoldCadence()
    private var failures = 0
    private var last: Double?

    /// Every new reading, or nil when the sensor went away or stopped
    /// answering. Called on the sensor's queue.
    var onAngle: ((Double?) -> Void)?

    private static let bufferSize = 64

    /// Whether this Mac has the sensor, from the I/O Registry alone: nothing
    /// is opened.
    static func isPresent() -> Bool {
        let service = matchingService()
        defer { if service != 0 { IOObjectRelease(service) } }
        return service != 0
    }

    private static func matchingService() -> io_service_t {
        guard let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary? else { return 0 }
        matching[kIOPropertyMatchKey] = [
            kIOHIDVendorIDKey: LidFoldReport.vendorID,
            kIOHIDPrimaryUsagePageKey: LidFoldReport.usagePage,
            kIOHIDPrimaryUsageKey: LidFoldReport.usage,
        ]
        return IOServiceGetMatchingService(kIOMainPortDefault, matching as CFDictionary)
    }

    // MARK: Opening

    func open() {
        queue.async { [self] in connect() }
    }

    func close() {
        queue.async { [self] in disconnect() }
    }

    /// Watching and tracking read the feature report on top of the
    /// callbacks (every 100 ms, or at the sensor's cadence); with callbacks
    /// only, nothing is read.
    func setMode(_ next: LidFoldReadMode) {
        queue.async { [self] in
            guard next != mode else { return }
            mode = next
            failures = 0
            guard next != .callbacks, device != nil else {
                timer?.cancel()
                timer = nil
                return
            }
            if next == .tracking { cadence = LidFoldCadence(last: last) }
            startTimer()
        }
    }

    private func connect() {
        guard device == nil else { return }
        let service = Self.matchingService()
        guard service != 0 else { return report(nil) }
        defer { IOObjectRelease(service) }
        guard let candidate = IOHIDDeviceCreate(kCFAllocatorDefault, service),
              IOHIDDeviceOpen(candidate, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return report(nil)
        }
        let precise = Self.read(candidate, reportID: LidFoldReport.preciseID) != nil
        guard let angle = Self.read(candidate, reportID: precise ? LidFoldReport.preciseID : LidFoldReport.wholeID) else {
            IOHIDDeviceClose(candidate, IOOptionBits(kIOHIDOptionsTypeNone))
            return report(nil)
        }
        self.precise = precise
        device = candidate
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.bufferSize)
        self.buffer = buffer
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(candidate, buffer, Self.bufferSize, { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess, length > 0 else { return }
            let sensor = Unmanaged<LidFoldSensor>.fromOpaque(context).takeUnretainedValue()
            sensor.received(Array(UnsafeBufferPointer(start: report, count: length)))
        }, context)
        IOHIDDeviceRegisterRemovalCallback(candidate, { context, _, _ in
            guard let context else { return }
            Unmanaged<LidFoldSensor>.fromOpaque(context).takeUnretainedValue().removed()
        }, context)
        IOHIDDeviceScheduleWithRunLoop(candidate, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        failures = 0
        last = angle
        report(angle)
        if mode != .callbacks {
            cadence = LidFoldCadence(last: angle)
            startTimer()
        }
    }

    private func disconnect() {
        timer?.cancel()
        timer = nil
        if let device {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        device = nil
        buffer?.deallocate()
        buffer = nil
        last = nil
    }

    // MARK: Readings

    private func report(_ angle: Double?) {
        onAngle?(angle)
    }

    /// A report from the callback (main run loop), handed to the queue.
    private func received(_ bytes: [UInt8]) {
        guard let angle = LidFoldReport.angle(bytes) else { return }
        queue.async { [self] in
            guard let device else { return }
            // A whole-degree report is the sensor's signal; on a sensor with
            // hundredths, one precise read answers it.
            if bytes.first == UInt8(LidFoldReport.wholeID), precise {
                if let value = Self.read(device, reportID: LidFoldReport.preciseID) { deliver(value) }
                return
            }
            deliver(angle)
        }
    }

    private func removed() {
        queue.async { [self] in
            disconnect()
            report(nil)
        }
    }

    private func deliver(_ angle: Double) {
        guard angle != last else { return }
        last = angle
        report(angle)
    }

    private var leeway: DispatchTimeInterval { .microseconds(mode == .tracking ? 500 : 10_000) }

    private func startTimer() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.setEventHandler { [weak self] in self?.sample() }
        self.timer = timer
        timer.schedule(deadline: .now(), leeway: leeway)
        timer.resume()
    }

    private func sample() {
        guard mode != .callbacks, let device else { return }
        guard let value = Self.read(device, reportID: precise ? LidFoldReport.preciseID : LidFoldReport.wholeID) else {
            failures += 1
            if failures == (mode == .tracking ? LidFoldReadMode.failuresBeforeSilent : 3) {
                last = nil
                report(nil)
            }
            schedule(after: mode == .tracking ? LidFoldCadence.afterFailure : LidFoldReadMode.watchInterval)
            return
        }
        failures = 0
        guard mode == .tracking else {
            deliver(value)
            return schedule(after: LidFoldReadMode.watchInterval)
        }
        let reading = cadence.read(value, at: DispatchTime.now().uptimeNanoseconds)
        if reading.changed { deliver(value) }
        schedule(after: reading.wait)
    }

    private func schedule(after nanoseconds: UInt64) {
        timer?.schedule(deadline: .now() + .nanoseconds(Int(nanoseconds)), leeway: leeway)
    }

    /// One feature report: report 7 in hundredths of a degree, or report 1
    /// in whole degrees on sensors without it.
    static func read(_ device: IOHIDDevice, reportID: Int) -> Double? {
        var bytes = [UInt8](repeating: 0, count: 8)
        var length = CFIndex(bytes.count)
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, reportID, &bytes, &length) == kIOReturnSuccess,
              length > 0 else { return nil }
        return LidFoldReport.angle(Array(bytes.prefix(length)))
    }

    deinit {
        timer?.cancel()
        if let device {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        buffer?.deallocate()
    }
}
