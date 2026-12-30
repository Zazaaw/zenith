// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import Vision

/// The camera that knows a place again. A place is kept as the numbers Vision
/// makes of it, never as a photo. The same spot from about the same side
/// measures 0.15 to 0.45 apart, something else about 1.
final class SpotCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Everything below is touched on this queue only.
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.spot", qos: .userInitiated)
    private var ready = false, done = false, wanted = false, hits = 0
    private var looked = Date.distantPast
    private var camera: AVCaptureDevice?
    private let spot: VNFeaturePrintObservation?
    /// The place's numbers when learning, nil when it was found again.
    private let tell: @MainActor @Sendable (Data?) -> Void
    static let near: Float = 0.55

    /// Without a spot it learns one, once `take` is called.
    init(spot: Data?, tell: @escaping @MainActor @Sendable (Data?) -> Void) {
        self.spot = spot.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: $0) }
        self.tell = tell
    }

    func start() {
        queue.async { [self] in
            if !ready { setUp() }
            done = false; hits = 0
            if ready, !session.isRunning { session.startRunning() }
        }
    }
    func stop() { queue.async { [self] in done = true; light(false); if session.isRunning { session.stopRunning() } } }
    func take() { queue.async { [self] in wanted = true } }
    func light(on: Bool) { queue.async { [self] in light(on) } }

    private func light(_ on: Bool) {
        guard let camera, camera.hasTorch, (try? camera.lockForConfiguration()) != nil else { return }
        if on { try? camera.setTorchModeOn(level: 0.4) } else { camera.torchMode = .off }
        camera.unlockForConfiguration()
    }

    private func setUp() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
        self.camera = camera
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        ready = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, spot != nil || wanted, Date().timeIntervalSince(looked) > 0.3, let frame = CMSampleBufferGetImageBuffer(buffer) else { return }
        looked = Date()
        let request = VNGenerateImageFeaturePrintRequest()
        guard (try? VNImageRequestHandler(cvPixelBuffer: frame).perform([request])) != nil, let seen = request.results?.first else { return }
        if let spot {
            var apart: Float = 9
            guard (try? spot.computeDistance(&apart, to: seen)) != nil, apart < Self.near else { hits = 0; return }
            hits += 1
            guard hits > 1 else { return }
            done = true
            Task { @MainActor [tell] in tell(nil) }
        } else if let data = try? NSKeyedArchiver.archivedData(withRootObject: seen, requiringSecureCoding: true) {
            done = true; wanted = false
            Task { @MainActor [tell] in tell(data) }
        }
    }
}
