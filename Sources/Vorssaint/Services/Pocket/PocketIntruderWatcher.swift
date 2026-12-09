// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import AVFoundation
import CoreImage
import CryptoKit
import Foundation
import OpenDirectory

/// Zenith fork: one photo when someone gets the password wrong on the lock
/// screen. While the screen is locked (and only then) it reads macOS's count
/// of wrong passwords once a second; at the chosen number it takes a single
/// frame from the camera, keeps it owner-only in Application Support, tells
/// the owner in the island after they unlock, and hands it to Pocket
/// (PocketIntruderPart). Never in tests, the selftest or the catalog.
/// Used on the main thread.
final class PocketIntruderWatcher: ObservableObject {
    static let shared = PocketIntruderWatcher()

    /// The latest record, for Settings and Pocket.
    @Published private(set) var record: PocketIntruderRecord?

    private var settings = PocketIntruderSettings.current()
    private var watch = PocketIntruderWatch()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var locked = false
    private var camera: PocketIntruderCamera?
    /// The spell's record before its photo exists.
    private var pending: PocketIntruderRecord?

    static let changed = Notification.Name("zenithIntruderChanged")

    private init() {
        record = PocketIntruderRecord.load()
    }

    private var text: ZenithPocketIntruderStrings { ZenithStrings.pocketIntruder(L10n.shared.language) }

    /// The folder the photos live in.
    static var folder: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("Intruders", isDirectory: true)
    }

    /// The photo's JPEG, for Pocket.
    func photoData() -> Data? {
        guard let name = record?.photo, let folder = Self.folder else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(name))
    }

    // MARK: Control

    func syncWithPreferences() {
        guard !ZenithQuiet.isOn else { return }
        if observers.isEmpty {
            let distributed = DistributedNotificationCenter.default()
            observers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil,
                                                     queue: .main) { [weak self] _ in self?.check() })
            observers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil,
                                                     queue: .main) { [weak self] _ in self?.check() })
            observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                                    queue: .main) { [weak self] _ in self?.preferencesChanged() })
        }
        preferencesChanged()
        check()
    }

    private func preferencesChanged() {
        let next = PocketIntruderSettings.current()
        guard next != settings else { return }
        settings = next
        check()
    }

    /// Follows the screen: reads while locked, tells after.
    private func check() {
        let now = FaceUnlockScreenLock.isLocked()
        if now != locked {
            locked = now
            if now {
                watch.locked(count: settings.enabled ? Self.failedLogins() : nil)
            } else {
                unlocked()
            }
        }
        let reading = settings.enabled && locked
        if reading, timer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !reading {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        // The distributed notifications can be missed; the session can't.
        if !FaceUnlockScreenLock.isLocked() { check(); return }
        let due = watch.read(count: Self.failedLogins(), tries: settings.tries)
        if watch.attempts > 0, var spell = pending {
            spell.attempts = watch.attempts
            pending = spell
            if record?.at == spell.at { keep(spell) }
        }
        guard due else { return }
        let spell = PocketIntruderRecord(at: Date(), attempts: watch.attempts)
        pending = spell
        photograph(spell)
    }

    private func unlocked() {
        watch = PocketIntruderWatch()
        pending = nil
        guard var record, !record.told else { return }
        record.told = true
        keep(record)
        let time = record.at.formatted(date: .omitted, time: .shortened)
        var url: URL?
        if let name = record.photo, let folder = Self.folder { url = folder.appendingPathComponent(name) }
        ZenithNoticeCenter.shared.intruder(title: text.noticeTitle(record.attempts),
                                           subtitle: text.noticeSubtitle(time: time, photo: url != nil), photo: url)
    }

    // MARK: Photo

    private func photograph(_ spell: PocketIntruderRecord) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            keep(spell)
            return
        }
        let camera = PocketIntruderCamera()
        self.camera = camera
        camera.capture { [weak self] jpeg in
            DispatchQueue.main.async {
                guard let self else { return }
                self.camera = nil
                var done = self.pending ?? spell
                if let jpeg, let saved = Self.save(jpeg, at: done.at) {
                    done.photo = saved
                    done.hash = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
                }
                self.pending = done
                self.keep(done)
            }
        }
    }

    private func keep(_ next: PocketIntruderRecord) {
        record = next
        PocketIntruderRecord.save(next)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Writes the photo owner-only and keeps the newest 20.
    private static func save(_ jpeg: Data, at date: Date) -> String? {
        guard let folder, PrivateFileStore.createDirectory(at: folder) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Wrong password \(formatter.string(from: date)).jpg"
        guard PrivateFileStore.write(jpeg, to: folder.appendingPathComponent(name)) else { return nil }
        let manager = FileManager.default
        if let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) {
            let photos = files.filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in photos.dropFirst(20) { try? manager.removeItem(at: old) }
        }
        return name
    }

    // MARK: macOS's count

    /// The account's wrong passwords on record, from its account policy.
    static func failedLogins() -> Int? {
        let attribute = "dsAttrTypeNative:accountPolicyData"
        guard let node = try? ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeLocalNodes)),
              let record = try? node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(),
                                            attributes: [attribute]),
              let values = try? record.values(forAttribute: attribute),
              let first = values.first else { return nil }
        if let data = first as? Data { return PocketIntruderCount.failedLogins(policy: data) }
        if let string = first as? String { return PocketIntruderCount.failedLogins(policy: Data(string.utf8)) }
        return nil
    }
}

/// One frame from the built-in (front) camera as a JPEG, after a moment for
/// the exposure to settle. The session runs for about a second, then stops.
final class PocketIntruderCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.intruder.camera")
    private var frames = 0
    private var finished = false
    private var completion: ((Data?) -> Void)?

    func capture(_ completion: @escaping (Data?) -> Void) {
        queue.async { [self] in
            self.completion = completion
            let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video,
                                                          position: .unspecified).devices.first
                ?? AVCaptureDevice.default(for: .video)
            guard let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                finish(nil)
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .high
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { session.commitConfiguration(); finish(nil); return }
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.finish(nil) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        frames += 1
        // About half a second at 30 fps, so the exposure has settled.
        guard frames >= 15, !finished, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        let context = CIContext()
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let jpeg = context.jpegRepresentation(of: image, colorSpace: space,
                                              options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
        finish(jpeg)
    }

    /// On `queue`.
    private func finish(_ jpeg: Data?) {
        guard !finished else { return }
        finished = true
        if session.isRunning { session.stopRunning() }
        let done = completion
        completion = nil
        done?(jpeg)
    }
}
