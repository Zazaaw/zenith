// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreImage
import PocketKit
import UIKit
import Vision

/// Pocket Camera's capture side, all on its own queue: the back camera
/// (the triple camera where there is one, so 0.5×, 1× and 3× are one
/// device), a live frame for the preview, and photos (with Apple ProRAW
/// alongside when asked). Pro holds one of its lenses instead: a virtual
/// camera takes no exposure, focus or white balance by hand, its lenses do.
/// The rest of Pocket only sees `Setup`, the newest frame, and `Captured`.
final class CameraEngine: NSObject, @unchecked Sendable {
    struct Setup: Sendable {
        /// The zooms people see (0.5, 1, 3 …) and the device's factor for each.
        var zooms: [CGFloat]
        var factors: [CGFloat]
        var raw: Bool
        var flash: Bool
        /// The ultra-wide is there to focus close (macro).
        var macro: Bool
        var front: Bool
        /// What Pro can set by hand on this camera.
        var iso: ClosedRange<Float>?
        var shutter: ClosedRange<Double>?
        var manualFocus: Bool
        var manualWhite: Bool
    }

    /// Pro: whatever is set here is held by hand; nil leaves it to the camera.
    struct Manual: Sendable, Equatable {
        var iso: Float?
        /// Seconds.
        var shutter: Double?
        var kelvin: Float?
        /// 0 (nearest) … 1 (farthest).
        var lens: Float?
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
    private var input: AVCaptureDeviceInput?
    /// The back camera as it comes (its zooms stay the chips while a lens is held),
    /// and Pro's lens: an index into those zooms; nil lets the camera choose. On `queue`.
    private var back: AVCaptureDevice?
    private var heldLens: Int?
    /// Which way up a photo goes, from how the phone is held (front or back).
    private var rotation: AVCaptureDevice.RotationCoordinator?
    /// Which camera is in use; only touched on `queue`.
    private var usingFront = false
    private let photo = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private var configured = false

    private let lock = NSLock()
    private var newest: CIImage?
    /// Where the people are in the newest frames (white), while portrait asks for it.
    private var newestMask: CIImage?
    private var wantsMask = false
    private var maskTick = 0
    /// The camera as the newest frame was taken, for the framing guide; and
    /// what doesn't change until the camera does (its widest view, which side).
    private var newestLens: PocketFraming.Lens?
    private var fieldOfView: Double = 0
    private var lensIsFront = false
    private let people: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    private var shots: [Int64: Shot] = [:]

    private final class Shot {
        var processed: Data?
        var raw: Data?
        let done: @Sendable (Captured?) -> Void
        init(done: @escaping @Sendable (Captured?) -> Void) { self.done = done }
    }

    /// The newest frame, upright, for the preview and the look strip.
    var frame: CIImage? { lock.withLock { newest } }

    /// The people in the newest frame as a mask the frame's size, when portrait is on.
    var mask: CIImage? { lock.withLock { newestMask } }

    /// The camera as the newest frame was taken: its view and zoom.
    var lens: PocketFraming.Lens? { lock.withLock { newestLens } }

    /// Portrait: find the people in each few frames.
    func findPeople(_ on: Bool) {
        lock.withLock {
            wantsMask = on
            if !on { newestMask = nil }
        }
    }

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
        guard let device = Self.camera(front: usingFront), let input = try? AVCaptureDeviceInput(device: device) else { return nil }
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
        finishConfiguring(device)
        session.commitConfiguration()
        self.device = device
        self.input = input
        if !usingFront { back = device }
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        lensChanged(device)
        configured = true
        let setup = setup(for: device)
        zoom(to: setup.factors[setup.zooms.firstIndex(of: 1) ?? 0])
        return setup
    }

    private static func camera(front: Bool) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = front
            ? [.builtInTrueDepthCamera, .builtInWideAngleCamera]
            : [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        return types.lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: front ? .front : .back) }.first
    }

    /// What depends on the camera in use: the picture upright (and mirrored at the front), RAW, size.
    private func finishConfiguring(_ device: AVCaptureDevice) {
        if let connection = video.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = usingFront
            }
        }
        photo.maxPhotoQualityPrioritization = .quality
        photo.isAppleProRAWEnabled = photo.isAppleProRAWSupported
        if let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
            photo.maxPhotoDimensions = largest
        }
    }

    private func setup(for device: AVCaptureDevice) -> Setup {
        // A held lens shows the back camera's zooms, so the chips stay.
        let held = heldLens != nil && !usingFront
        let source = held ? back ?? device : device
        let switches = source.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
        let wide = source.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
        let factors = [1] + switches
        // With an ultra-wide, the device's 1 is 0.5× and the first switch-over is 1×.
        let base = wide ? (switches.first ?? 1) : 1
        let zooms = factors.map { ($0 / base * 10).rounded() / 10 }
        let format = device.activeFormat
        let custom = device.isExposureModeSupported(.custom)
        return Setup(zooms: zooms, factors: factors, raw: !photo.availableRawPhotoPixelFormatTypes.isEmpty,
                     flash: device.hasFlash, macro: wide && !usingFront && !held, front: Self.camera(front: true) != nil,
                     iso: custom ? format.minISO...format.maxISO : nil,
                     shutter: custom ? format.minExposureDuration.seconds...min(1, format.maxExposureDuration.seconds) : nil,
                     manualFocus: device.isLockingFocusWithCustomLensPositionSupported,
                     manualWhite: device.isLockingWhiteBalanceWithCustomDeviceGainsSupported)
    }

    /// The back camera's lenses, widest first, as its zoom chips are.
    private static func lenses(of camera: AVCaptureDevice) -> [AVCaptureDevice] {
        camera.constituentDevices.sorted { $0.activeFormat.videoFieldOfView > $1.activeFormat.videoFieldOfView }
    }

    /// The back camera to use: the held lens, or the camera as it comes.
    private func backCamera(_ camera: AVCaptureDevice) -> AVCaptureDevice {
        guard let heldLens else { return camera }
        let lenses = Self.lenses(of: camera)
        return lenses.indices.contains(heldLens) ? lenses[heldLens] : camera
    }

    /// The camera for a side: at the front, Pro takes the plain wide one (the
    /// TrueDepth camera is virtual too).
    private func camera(front: Bool) -> AVCaptureDevice? {
        if front {
            let plain = heldLens == nil ? nil : AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            return plain ?? Self.camera(front: true)
        }
        return (back ?? Self.camera(front: false)).map(backCamera)
    }

    /// Pro: holds one lens of the back camera (by its zoom chip), or nil to
    /// give the choosing back to the camera. The new setup goes to `done`.
    func hold(lens index: Int?, done: @escaping @Sendable (Setup?) -> Void) {
        queue.async { [self] in
            heldLens = index
            guard configured, let next = camera(front: usingFront) else { return done(nil) }
            guard next == device || use(next) else { return done(nil) }
            done(setup(for: next))
        }
    }

    /// Puts `next` in as the session's camera. On `queue`.
    private func use(_ next: AVCaptureDevice) -> Bool {
        guard let old = input, let nextInput = try? AVCaptureDeviceInput(device: next) else { return false }
        session.beginConfiguration()
        session.removeInput(old)
        guard session.canAddInput(nextInput) else {
            session.addInput(old)
            session.commitConfiguration()
            return false
        }
        session.addInput(nextInput)
        finishConfiguring(next)
        session.commitConfiguration()
        device = next
        input = nextInput
        rotation = AVCaptureDevice.RotationCoordinator(device: next, previewLayer: nil)
        lensChanged(next)
        return true
    }

    /// Holds what Pro sets by hand, and gives the rest back to the camera.
    func manual(_ settings: Manual) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let format = device.activeFormat
            if (settings.iso != nil || settings.shutter != nil), device.isExposureModeSupported(.custom) {
                let iso = settings.iso.map { min(format.maxISO, max(format.minISO, $0)) } ?? AVCaptureDevice.currentISO
                let duration = settings.shutter.map {
                    CMTime(seconds: min(format.maxExposureDuration.seconds, max(format.minExposureDuration.seconds, $0)),
                           preferredTimescale: 1_000_000)
                } ?? AVCaptureDevice.currentExposureDuration
                device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
            } else if device.exposureMode == .custom, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            // A virtual camera says it can lock white balance but turns gains down: ask for gains.
            if let kelvin = settings.kelvin, device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                var gains = device.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: kelvin, tint: 0))
                let top = device.maxWhiteBalanceGain
                gains.redGain = min(top, max(1, gains.redGain))
                gains.greenGain = min(top, max(1, gains.greenGain))
                gains.blueGain = min(top, max(1, gains.blueGain))
                device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            } else if device.whiteBalanceMode == .locked, device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            if let lens = settings.lens, device.isLockingFocusWithCustomLensPositionSupported {
                device.setFocusModeLocked(lensPosition: min(1, max(0, lens)), completionHandler: nil)
            } else if device.focusMode == .locked, device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        }
    }

    /// The other camera (back ⇄ front); back, the held lens if Pro holds one.
    func flip(_ done: @escaping @Sendable (Setup?) -> Void) {
        queue.async { [self] in
            guard configured, let next = camera(front: !usingFront) else { return done(nil) }
            usingFront.toggle()
            guard use(next) else {
                usingFront.toggle()
                return done(nil)
            }
            let setup = setup(for: next)
            done(setup)
            // A held lens is itself at 1×; the camera as it comes zooms to its 1×.
            zoom(to: heldLens != nil && !usingFront ? 1 : setup.factors[setup.zooms.firstIndex(of: 1) ?? 0])
        }
    }

    /// Macro: hold the ultra-wide, cropped to the 1× view, however close; off lets the camera choose again.
    func macro(_ on: Bool, oneTimes factor: CGFloat) {
        queue.async { [self] in
            guard let device, !usingFront, (try? device.lockForConfiguration()) != nil else { return }
            if on {
                device.videoZoomFactor = 1
                device.unlockForConfiguration()
                // Let the switch to the ultra-wide happen before holding it there.
                queue.asyncAfter(deadline: .now() + 0.25) {
                    guard (try? device.lockForConfiguration()) != nil else { return }
                    device.setPrimaryConstituentDeviceSwitchingBehavior(.locked, restrictedSwitchingBehaviorConditions: [])
                    device.videoZoomFactor = min(factor, device.maxAvailableVideoZoomFactor)
                    device.unlockForConfiguration()
                }
            } else {
                device.setPrimaryConstituentDeviceSwitchingBehavior(.auto, restrictedSwitchingBehaviorConditions: [])
                device.videoZoomFactor = min(factor, device.maxAvailableVideoZoomFactor)
                device.unlockForConfiguration()
            }
        }
    }

    /// The camera's widest view, for the framing guide: zoom factor 1 is the
    /// widest lens of a virtual camera. On `queue`.
    private func lensChanged(_ device: AVCaptureDevice) {
        let own = Double(device.activeFormat.videoFieldOfView)
        let widest = device.constituentDevices.map { Double($0.activeFormat.videoFieldOfView) }.max() ?? 0
        let front = usingFront
        lock.withLock {
            fieldOfView = max(own, widest)
            lensIsFront = front
            newestLens = nil
        }
    }

    /// Zooms smoothly, as the framing guide closes in on its box.
    func ramp(to factor: CGFloat) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            let target = min(max(factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.ramp(toVideoZoomFactor: target, withRate: 2.5)
            device.unlockForConfiguration()
        }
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
            // The sensor lies on its side: its x runs down the upright picture (mirrored at the front).
            let sensor = usingFront ? CGPoint(x: point.y, y: point.x) : CGPoint(x: point.y, y: 1 - point.x)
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
            if let connection = photo.connection(with: .video) {
                let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? angle
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = usingFront
                }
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
        // The zoom as this frame was taken (it moves while a ramp runs).
        let zoom = (connection.inputPorts.first?.input as? AVCaptureDeviceInput)?.device.videoZoomFactor
        let findPeople = lock.withLock { () -> Bool in
            newest = image
            maskTick += 1
            if let zoom, fieldOfView > 0 {
                newestLens = PocketFraming.Lens(fieldOfView: fieldOfView, zoom: Double(zoom), frame: image.extent.size,
                                                front: lensIsFront)
            }
            // Portrait's people, every other frame.
            return wantsMask && maskTick % 2 == 0
        }
        guard findPeople else { return }
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        guard (try? handler.perform([people])) != nil, let result = people.results?.first?.pixelBuffer else { return }
        var mask = CIImage(cvPixelBuffer: result)
        mask = mask.transformed(by: CGAffineTransform(scaleX: image.extent.width / mask.extent.width,
                                                      y: image.extent.height / mask.extent.height))
        lock.withLock { if wantsMask { newestMask = mask } }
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
