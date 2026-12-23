// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreImage
import MetalKit
import PocketKit
import SwiftUI

/// The camera's live picture through a look, drawn with Metal: the
/// viewfinder at 30 frames a second, each look in the strip as a small live
/// square. Each frame is scaled to fill first, so the look only works on the
/// pixels that show.
struct CameraPreview: UIViewRepresentable {
    let engine: CameraEngine
    let look: PocketCameraLook
    let grain: Bool
    var framesPerSecond = 30
    /// Portrait: blur what isn't people, as at this f-number.
    var aperture: Double?
    var strength = 1.0
    /// Manual focus: what's sharp edged in red.
    var peaking = false
    var leak = false
    var dust = false

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView(engine: engine, framesPerSecond: framesPerSecond)
        view.look = look
        view.grain = grain
        view.aperture = aperture
        view.strength = strength
        view.peaking = peaking
        view.leak = leak
        view.dust = dust
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.look = look
        view.grain = grain
        view.aperture = aperture
        view.strength = strength
        view.peaking = peaking
        view.leak = leak
        view.dust = dust
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: ()) {
        view.isPaused = true
    }
}

final class PreviewView: MTKView, MTKViewDelegate {
    /// One device, queue and Core Image context for every preview on screen.
    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()
    private static let context = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private let engine: CameraEngine
    private let queue = PreviewView.queue
    private let context = PreviewView.context
    var look = PocketCameraLook.natural
    var grain = false
    var aperture: Double?
    var strength = 1.0
    var peaking = false
    var leak = false
    var dust = false
    private var tick = 0

    init(engine: CameraEngine, framesPerSecond: Int = 30) {
        self.engine = engine
        super.init(frame: .zero, device: Self.device)
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        preferredFramesPerSecond = framesPerSecond
        isOpaque = true
        backgroundColor = .black
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let frame = engine.frame, let drawable = currentDrawable, let queue, let context,
              let buffer = queue.makeCommandBuffer() else { return }
        let size = drawableSize
        let extent = frame.extent
        guard extent.width > 0, extent.height > 0, size.width > 0 else { return }
        // Fill the view, centred, then develop only what shows.
        let scale = max(size.width / extent.width, size.height / extent.height)
        let x = (extent.width * scale - size.width) / 2, y = (extent.height * scale - size.height) / 2
        let place = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: -x, y: -y))
        let bounds = CGRect(origin: .zero, size: size)
        var image = frame.transformed(by: place).cropped(to: bounds)
        if let aperture, let mask = engine.mask {
            image = Darkroom.shared.portrait(image, people: mask.transformed(by: place).cropped(to: bounds), aperture: aperture)
        }
        tick += 1
        let sharp = peaking ? image : nil
        image = Darkroom.shared.develop(image, look: look, grain: grain, strength: strength, seed: tick / 2)
        // The same leak while the camera's open, so it doesn't flicker; each shot gets its own.
        image = Darkroom.shared.filmEffects(image, leak: leak, dust: dust, seed: 7)
        if let sharp {
            // Edges strong enough to be in focus, in red over the picture.
            let edges = sharp
                .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 5])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 2, y: 4, z: 1, w: 0),
                    "inputBiasVector": CIVector(x: 1, y: 0.15, z: 0.2, w: -1.6),
                ])
                .applyingFilter("CIColorClamp")
                .cropped(to: bounds)
            image = edges.composited(over: image)
        }
        context.render(image, to: drawable.texture, commandBuffer: buffer, bounds: CGRect(origin: .zero, size: size),
                       colorSpace: Self.sRGB)
        buffer.present(drawable)
        buffer.commit()
    }
}
