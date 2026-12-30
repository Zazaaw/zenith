// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreImage
import PocketKit
import Vision

/// Reads an odometer that fills the frame on screen: only that strip of each
/// picture is looked at, small and grey, which is how text recognition reads
/// thin display digits best. Two pictures in a row have to agree.
final class OdometerCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Everything below is touched on this queue only.
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.odometer", qos: .userInitiated)
    private let context = CIContext()
    private var ready = false, done = false
    private var before: Int?
    /// The frame, as parts of the picture's width and height.
    private let strip: CGRect
    private let last: Int?
    private let tell: @MainActor @Sendable (Int, CGImage) -> Void

    init(strip: CGRect, last: Int?, tell: @escaping @MainActor @Sendable (Int, CGImage) -> Void) { self.strip = strip; self.last = last; self.tell = tell }

    func start() {
        queue.async { [self] in
            if !ready { setUp() }
            done = false; before = nil
            if ready, !session.isRunning { session.startRunning() }
        }
    }

    func stop() { queue.async { [self] in done = true; if session.isRunning { session.stopRunning() } } }

    private func setUp() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        ready = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, let frame = CMSampleBufferGetImageBuffer(buffer) else { return }
        let whole = CIImage(cvPixelBuffer: frame), size = whole.extent.size
        let part = whole.cropped(to: CGRect(x: strip.minX * size.width, y: (1 - strip.maxY) * size.height, width: strip.width * size.width, height: strip.height * size.height))
        guard let km = Self.read(part, last: last) else { before = nil; return }
        defer { before = km }
        guard before == km, let image = context.createCGImage(part, from: part.extent) else { return }
        done = true
        Task { @MainActor [tell] in tell(km, image) }
    }

    /// One strip, at two sizes: which of them reads differs from display to display.
    static func read(_ strip: CIImage, last: Int?) -> Int? {
        for height in [80.0, 130] {
            let scale = height / strip.extent.height
            let small = strip.transformed(by: .init(scaleX: scale, y: scale)).applyingFilter("CIColorControls", parameters: ["inputSaturation": 0])
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(ciImage: small).perform([request])
            if let km = PocketMotorPresentation.odometer((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }, after: last) { return km }
        }
        return nil
    }
}
