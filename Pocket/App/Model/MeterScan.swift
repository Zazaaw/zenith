// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import PocketKit
import UIKit
import Vision

/// Reads the electricity meter through the camera or from a photo. All of it
/// happens on this iPhone.
enum MeterScan {
    struct Found: Sendable {
        let reading: PocketMeterReader.Reading
        let image: CGImage
        let at: Date
    }
    typealias Outcome = Result<Found, PocketMeterReader.Failure>

    /// A photo keeps the time it was taken, so it can be read later.
    static func read(_ data: Data) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            guard let photo = CIImage(data: data, options: [.applyOrientationProperty: true]),
                  let image = CIContext().createCGImage(photo, from: photo.extent), let gray = gray(image) else { return .failure(.noMeter) }
            return PocketMeterReader.read(gray, lines: lines(VNImageRequestHandler(cgImage: image), width: image.width, height: image.height))
                .map { Found(reading: $0, image: image, at: taken(data) ?? Date()) }
        }.value
    }

    static func lines(_ handler: VNImageRequestHandler, width: Int, height: Int) -> [PocketMeterReader.Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? handler.perform([request])
        func middle(_ a: CGPoint, _ b: CGPoint) -> PocketMeterReader.Point { .init((a.x + b.x) / 2 * Double(width), (1 - (a.y + b.y) / 2) * Double(height)) }
        return (request.results ?? []).compactMap { found in
            found.topCandidates(1).first.map { .init($0.string, left: middle(found.topLeft, found.bottomLeft), right: middle(found.topRight, found.bottomRight)) }
        }
    }

    private static func gray(_ image: CGImage) -> PocketMeterReader.Gray? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? .init(width: width, height: height, pixels: pixels) : nil
    }

    private static func taken(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let zone = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String { format.dateFormat += "xxx"; return format.date(from: text + zone) }
        return format.date(from: text)
    }
}

/// The camera on the meter: looks at one frame after another until two in a
/// row say the same number.
final class MeterCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Everything below is touched on this queue only.
    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.meter", qos: .userInitiated)
    private var ready = false, done = false
    private var before: PocketMeterReader.Reading?
    private let tell: @MainActor @Sendable (MeterScan.Outcome) -> Void

    init(tell: @escaping @MainActor @Sendable (MeterScan.Outcome) -> Void) { self.tell = tell }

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
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        ready = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, let frame = CMSampleBufferGetImageBuffer(buffer), let gray = Self.gray(frame) else { return }
        let result = PocketMeterReader.read(gray, lines: MeterScan.lines(VNImageRequestHandler(cvPixelBuffer: frame), width: gray.width, height: gray.height))
        switch result {
        case .success(let reading):
            defer { before = reading }
            guard before?.text == reading.text, before?.screen == reading.screen else { return }
            let photo = CIImage(cvPixelBuffer: frame)
            guard let image = CIContext().createCGImage(photo, from: photo.extent) else { return }
            done = true
            say(.success(.init(reading: reading, image: image, at: Date())))
        case .failure(let why):
            before = nil
            say(.failure(why))
        }
    }

    private func say(_ outcome: MeterScan.Outcome) { Task { @MainActor [tell] in tell(outcome) } }

    /// The brightness is a plane of its own in the camera's frames.
    private static func gray(_ frame: CVPixelBuffer) -> PocketMeterReader.Gray? {
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(frame, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(frame, 0), height = CVPixelBufferGetHeightOfPlane(frame, 0), row = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height)
        for y in 0..<height { pixels.append(contentsOf: UnsafeRawBufferPointer(start: base + y * row, count: width)) }
        return .init(width: width, height: height, pixels: pixels)
    }
}
