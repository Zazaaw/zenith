// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreImage
import UIKit

/// Pocket Camera's capture side, all on its own queue: the back camera
/// (the triple camera where there is one, so 0.5×, 1× and 3× are one
/// device), a live frame for the preview, and photos (with Apple ProRAW
/// alongside when asked). The rest of Pocket only sees `Setup`, the newest
/// frame, and `Captured`.
final class CameraEngine: NSObject, @unchecked Sendable {
    struct Setup: Sendable {
        /// The zooms people see (0.5, 1, 3 …) and the device's factor for each.
        var zooms: [CGFloat]
        var factors: [CGFloat]
        var raw: Bool
        var flash: Bool
    }

    struct Captured: Sendable {
        var processed: Data
        var raw: Data?
    }

    enum Failure: Error { case denied, noCamera }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "id.satuvisual.pocket.camera")
    private let frameQueue = DispatchQueue(label: "id.satuvisual.pocket.camera.frames", qos: .userInteractive)
    private var device: AVCaptureDevice?
    private let photo = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private var configured = false

    private let lock = NSLock()
    private var newest: CIImage?
    private var shots: [Int64: Shot] = [:]

    private final class Shot {
        var processed: Data?
        var raw: Data?
        let done: @Sendable (Captured?) -> Void
        init(done: @escaping @Sendable (Captured?) -> Void) { self.done = done }
    }

    /// The newest frame, upright, for the preview and the look strip.
    var frame: CIImage? { lock.withLock { newest } }

    // MARK: Running

    /// Asks for the camera if needed, sets it up once, and starts it.
    func start(_ done: @escaping @Sendable (Result<Setup, Failure>) -> Void) {
        Task {
            var allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                allowed = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard allowed else { return done(.failure(.denied)) }
            queue.async { [self] in
                guard let setup = configure() else { return done(.failure(.noCamera)) }
                if !session.isRunning { session.startRunning() }
                done(.success(setup))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            lock.withLock { newest = nil }
        }
    }

    private func configure() -> Setup? {
        if configured, let device { return setup(for: device) }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        guard let device = types.lazy.compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first,
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(photo), session.canAddOutput(video) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        session.addOutput(photo)
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        video.alwaysDiscardsLateVideoFrames = true
        video.setSampleBufferDelegate(self, queue: frameQueue)
        session.addOutput(video)
        if let connection = video.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        photo.maxPhotoQualityPrioritization = .quality
        if photo.isAppleProRAWSupported { photo.isAppleProRAWEnabled = true }
        if let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
            photo.maxPhotoDimensions = largest
        }
        session.commitConfiguration()
        self.device = device
        configured = true
        let setup = setup(for: device)
        zoom(to: setup.factors[setup.zooms.firstIndex(of: 1) ?? 0])
        return setup
    }

    private func setup(for device: AVCaptureDevice) -> Setup {
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
        let wide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
        let factors = [1] + switches
        // With an ultra-wide, the device's 1 is 0.5× and the first switch-over is 1×.
        let base = wide ? (switches.first ?? 1) : 1
        let zooms = factors.map { ($0 / base * 10).rounded() / 10 }
        return Setup(zooms: zooms, factors: factors, raw: !photo.availableRawPhotoPixelFormatTypes.isEmpty,
                     flash: device.hasFlash)
    }

    func zoom(to factor: CGFloat) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.unlockForConfiguration()
        }
    }

    /// Focus and exposure on a point of the picture (0…1 across the
    /// upright picture, from the top left), and the exposure bias back to 0.
    func focus(at point: CGPoint) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            // The sensor lies on its side: its x runs down the upright picture.
            let sensor = CGPoint(x: point.y, y: 1 - point.x)
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = sensor
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = sensor
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
            device.setExposureTargetBias(0)
            device.unlockForConfiguration()
        }
    }

    /// Back to watching the whole picture (when the scene changes).
    func refocus() {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = false
            device.unlockForConfiguration()
        }
    }

    /// Brighter or darker than the camera would pick, in stops.
    func bias(_ stops: Float) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            device.setExposureTargetBias(min(max(stops, device.minExposureTargetBias), device.maxExposureTargetBias))
            device.unlockForConfiguration()
        }
    }

    // MARK: Shooting

    /// Takes a photo the way the phone is held; ProRAW alongside when `raw`.
    func capture(flash: Bool, raw: Bool, angle: CGFloat, done: @escaping @Sendable (Captured?) -> Void) {
        queue.async { [self] in
            guard session.isRunning else { return done(nil) }
            let processedFormat: [String: Any] = photo.availablePhotoCodecTypes.contains(.hevc)
                ? [AVVideoCodecKey: AVVideoCodecType.hevc] : [AVVideoCodecKey: AVVideoCodecType.jpeg]
            let settings: AVCapturePhotoSettings
            let proRaw = photo.availableRawPhotoPixelFormatTypes.first { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
            if raw, let format = proRaw ?? photo.availableRawPhotoPixelFormatTypes.first {
                settings = AVCapturePhotoSettings(rawPixelFormatType: format, processedFormat: processedFormat)
            } else {
                settings = AVCapturePhotoSettings(format: processedFormat)
            }
            settings.photoQualityPrioritization = photo.maxPhotoQualityPrioritization
            settings.maxPhotoDimensions = photo.maxPhotoDimensions
            if photo.supportedFlashModes.contains(.on) { settings.flashMode = flash ? .on : .off }
            if let connection = photo.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            lock.withLock { shots[settings.uniqueID] = Shot(done: done) }
            photo.capturePhoto(with: settings, delegate: self)
        }
    }
}

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        lock.withLock { newest = image }
    }
}

extension CameraEngine: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        let id = photo.resolvedSettings.uniqueID
        lock.withLock {
            guard let shot = shots[id] else { return }
            if photo.isRawPhoto { shot.raw = data } else { shot.processed = data }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let shot = lock.withLock { shots.removeValue(forKey: resolvedSettings.uniqueID) }
        guard let shot else { return }
        shot.done(shot.processed.map { Captured(processed: $0, raw: shot.raw) })
    }
}
