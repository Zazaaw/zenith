// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreImage
import MetalKit
import PocketKit
import SwiftUI

/// The camera's live picture through the look in use, drawn with Metal at
/// 30 frames a second: each frame is scaled to fill first, so the look only
/// works on the pixels that show.
struct CameraPreview: UIViewRepresentable {
    let engine: CameraEngine
    let look: PocketCameraLook
    let grain: Bool

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView(engine: engine)
        view.look = look
        view.grain = grain
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.look = look
        view.grain = grain
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: ()) {
        view.isPaused = true
    }
}

final class PreviewView: MTKView, MTKViewDelegate {
    private let engine: CameraEngine
    private let queue: MTLCommandQueue?
    private let context: CIContext?
    var look = PocketCameraLook.natural
    var grain = false
    private var tick = 0

    init(engine: CameraEngine) {
        self.engine = engine
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        context = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
        super.init(frame: .zero, device: device)
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        preferredFramesPerSecond = 30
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
        var image = frame.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let x = (image.extent.width - size.width) / 2, y = (image.extent.height - size.height) / 2
        image = image.transformed(by: CGAffineTransform(translationX: -x, y: -y))
            .cropped(to: CGRect(origin: .zero, size: size))
        tick += 1
        image = Darkroom.shared.develop(image, look: look, grain: grain, seed: tick / 2)
        context.render(image, to: drawable.texture, commandBuffer: buffer, bounds: CGRect(origin: .zero, size: size),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        buffer.present(drawable)
        buffer.commit()
    }
}
