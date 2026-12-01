// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual
//
// Ported from Softfold by Reff Wu (https://github.com/ReffWu/softfold):
// Sources/DesktopRenderer.swift and Resources/Fold.metal. Zenith scales the
// taper, crop, blur and shading by the page's amounts, keeps the shader in
// source (the build has no Metal compiler) and adds an offscreen still for
// the catalog. Softfold's notice, which the MIT License asks to keep:
//
//   MIT License
//
//   Copyright (c) 2026 Reff Wu (Softfold)
//   Copyright (c) 2026 Noveum.ai (Hinge, the project Softfold was forked from)
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//   SOFTWARE.

import AppKit
import CoreVideo
import Metal
import MetalKit
import MetalPerformanceShaders

// Zenith fork: Lid Fold's GPU work. Each captured frame is scaled to a
// quarter, placed in a black side margin and blurred at three Gaussian
// levels (6, 16 and 36 px per 786 px of width), once per frame. Each drawn
// frame is one full-screen pass: the inverse fold projection, the blur level
// for each point's height above the hinge, and the dark corners. The lid's
// movement only changes that last pass.

private struct LidFoldUniforms {
    var progress: Float = 0
    var opacity: Float = 1
    var blurInset: Float = 0
    var blurSpan: Float = 1
    var taper: Float = 0.30
    var crop: Float = 0.85
    var blurPixels: Float = 36
    var cornerShade: Float = 0.5
    var topShade: Float = 0.1
}

enum LidFoldRendererError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? {
        switch self {
        case .unavailable(let text): return text
        }
    }
}

final class LidFoldRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let scale: MPSImageBilinearScale
    private var blurKernels: [MPSImageGaussianBlur] = []
    private var blurTextures: [MTLTexture] = []
    private var smallTexture: MTLTexture?
    private var sideTexture: MTLTexture?
    private var blurPadding = 0
    private var textureCache: CVMetalTextureCache?
    private let lock = NSLock()
    private let inFlight = DispatchSemaphore(value: 2)
    private var frame: CVPixelBuffer?
    private var generation: UInt64 = 0
    private var arrivedAt: CFTimeInterval = 0
    private var blurredGeneration: UInt64?
    private var wasPresented = false

    /// Read on the main thread at each frame.
    var shape = LidFoldLook.standard.shape
    /// The fold's progress at a presentation time (the motion's sample).
    var progress: ((CFTimeInterval) -> Double)?
    var presentationTime: CFTimeInterval?
    /// The overlay drew a clear frame at rest: hide it and pause.
    var onRest: (() -> Void)?
    /// The GPU failed.
    var onFailure: ((Error) -> Void)?

    private init(device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState) {
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        scale = MPSImageBilinearScale(device: device)
        super.init()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
    }

    /// Compiles the shader; call off the main thread.
    static func make() throws -> LidFoldRenderer {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw LidFoldRendererError.unavailable("Metal is unavailable on this Mac.")
        }
        let library = try device.makeLibrary(source: shader, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "lidFoldVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "lidFoldFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        return LidFoldRenderer(device: device, queue: queue, pipeline: pipeline)
    }

    // MARK: Frames

    /// A captured frame, from the capture queue.
    func receive(_ frame: CVPixelBuffer) {
        lock.lock()
        if self.frame == nil { arrivedAt = CACurrentMediaTime() }
        self.frame = frame
        generation &+= 1
        lock.unlock()
    }

    func discardFrame() {
        lock.lock()
        frame = nil
        lock.unlock()
    }

    var hasFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return frame != nil
    }

    // MARK: Blur levels

    private func prepareBlur(width: Int, height: Int) -> Bool {
        let smallWidth = max(width / 4, 1)
        let smallHeight = max(height / 4, 1)
        if smallTexture?.width == smallWidth, smallTexture?.height == smallHeight { return true }
        // Room at the sides for the narrowest top edge (the full taper).
        let padding = Int((Double(smallWidth) * 0.30 / 2).rounded(.up)) + 1
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: smallWidth,
                                                                  height: smallHeight, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let small = device.makeTexture(descriptor: descriptor) else { return false }
        descriptor.width = smallWidth + 2 * padding
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        var textures: [MTLTexture] = []
        for _ in 0..<4 {
            guard let texture = device.makeTexture(descriptor: descriptor) else { return false }
            textures.append(texture)
        }
        smallTexture = small
        sideTexture = textures.removeLast()
        blurPadding = padding
        blurTextures = textures
        blurKernels = [6.0, 16.0, 36.0].map {
            let kernel = MPSImageGaussianBlur(device: device, sigma: Float($0 * Double(smallWidth) / 786))
            kernel.edgeMode = .clamp
            return kernel
        }
        blurredGeneration = nil
        return true
    }

    private func encodeBlur(_ command: MTLCommandBuffer, texture: MTLTexture) -> Bool {
        guard let smallTexture, let sideTexture else { return false }
        scale.encode(commandBuffer: command, sourceTexture: texture, destinationTexture: smallTexture)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = sideTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        guard let clear = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
        clear.endEncoding()
        guard let blit = command.makeBlitCommandEncoder() else { return false }
        blit.copy(from: smallTexture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: smallTexture.width, height: smallTexture.height, depth: 1),
                  to: sideTexture, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: blurPadding, y: 0, z: 0))
        blit.endEncoding()
        for (kernel, destination) in zip(blurKernels, blurTextures) {
            kernel.encode(commandBuffer: command, sourceTexture: sideTexture, destinationTexture: destination)
        }
        return true
    }

    private func encodeFold(_ command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, texture: MTLTexture,
                            progress: Float, opacity: Float, shape: LidFoldShape) -> Bool {
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let paddedWidth = Float(sideTexture?.width ?? 1)
        var uniforms = LidFoldUniforms(progress: progress, opacity: opacity,
                                       blurInset: Float(blurPadding) / paddedWidth,
                                       blurSpan: (paddedWidth - Float(2 * blurPadding)) / paddedWidth,
                                       taper: shape.taper, crop: shape.crop, blurPixels: shape.blurPixels,
                                       cornerShade: shape.cornerShade, topShade: shape.topShade)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LidFoldUniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        for (index, blurred) in blurTextures.enumerated() { encoder.setFragmentTexture(blurred, index: index + 1) }
        encoder.setFragmentTexture(sideTexture, index: 4)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        return true
    }

    // MARK: Drawing

    func draw(in view: MTKView) {
        let time = presentationTime ?? CACurrentMediaTime()
        presentationTime = nil
        let progress = Float(self.progress?(time) ?? 0)
        guard view.window?.isVisible == true else {
            if progress <= 0 { settle() }
            return
        }
        guard progress > 0 else { return clear(view) }
        lock.lock()
        let buffer = frame
        let generation = generation
        let sinceFirst = time - arrivedAt
        lock.unlock()
        guard let buffer, let textureCache else { return }
        guard inFlight.wait(timeout: .now()) == .success else { return }
        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, textureCache, buffer, nil, .bgra8Unorm,
                                                  CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0,
                                                  &wrapped)
        guard let wrapped, let texture = CVMetalTextureGetTexture(wrapped),
              prepareBlur(width: texture.width, height: texture.height),
              let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let command = queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        if blurredGeneration != generation, encodeBlur(command, texture: texture) { blurredGeneration = generation }
        let opacity = Float(LidFoldFrameRate.opacity(progress: Double(progress), sinceFirstFrame: sinceFirst))
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, Double(opacity))
        guard encodeFold(command, pass: pass, texture: texture, progress: progress, opacity: opacity, shape: shape) else {
            blurredGeneration = nil
            inFlight.signal()
            return
        }
        command.present(drawable)
        let inFlight = inFlight
        let onFailure = onFailure
        wasPresented = true
        command.addCompletedHandler { command in
            withExtendedLifetime((wrapped, buffer)) {}
            inFlight.signal()
            if let error = command.error { DispatchQueue.main.async { onFailure?(error) } }
        }
        command.commit()
    }

    /// One transparent frame, then the overlay may rest.
    private func clear(_ view: MTKView) {
        guard inFlight.wait(timeout: .now()) == .success else { return }
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let command = queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            inFlight.signal()
            return
        }
        encoder.endEncoding()
        command.present(drawable)
        wasPresented = false
        let inFlight = inFlight
        let onRest = onRest
        let onFailure = onFailure
        command.addCompletedHandler { command in
            inFlight.signal()
            let error = command.error
            DispatchQueue.main.async {
                if let error { onFailure?(error) } else { onRest?() }
            }
        }
        command.commit()
    }

    private func settle() {
        wasPresented = false
        onRest?()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    // MARK: Still

    /// The fold drawn over `image` at `progress`, offscreen: for the catalog
    /// and the Settings stage. Nil when the GPU is unavailable.
    func still(_ image: CGImage, progress: Double, shape: LidFoldShape) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 1, height > 1 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let source = device.makeTexture(descriptor: descriptor) else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: info) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        source.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels,
                       bytesPerRow: bytesPerRow)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let output = device.makeTexture(descriptor: descriptor), prepareBlur(width: width, height: height),
              let command = queue.makeCommandBuffer(), encodeBlur(command, texture: source) else { return nil }
        blurredGeneration = nil
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        guard encodeFold(command, pass: pass, texture: source, progress: Float(min(1, max(0, progress))), opacity: 1,
                         shape: shape) else { return nil }
        command.commit()
        command.waitUntilCompleted()
        guard command.error == nil else { return nil }
        var result = [UInt8](repeating: 0, count: bytesPerRow * height)
        output.getBytes(&result, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(result) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Shader

    /// Softfold's Fold.metal with the taper, crop, blur and shading as uniforms.
    static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct LidFoldUniforms {
        float progress;
        float opacity;
        float blurInset;
        float blurSpan;
        float taper;
        float crop;
        float blurPixels;
        float cornerShade;
        float topShade;
    };

    struct LidFoldVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex LidFoldVertexOut lidFoldVertex(uint id [[vertex_id]]) {
        constexpr float2 coordinates[] = { float2(0, 1), float2(1, 1), float2(0, 0), float2(1, 0) };
        float2 uv = coordinates[id];
        LidFoldVertexOut out;
        out.position = float4(uv.x * 2.0 - 1.0, 1.0 - 2.0 * uv.y, 0.0, 1.0);
        out.uv = uv;
        return out;
    }

    fragment float4 lidFoldFragment(LidFoldVertexOut in [[stage_in]],
        texture2d<float> source [[texture(0)]],
        texture2d<float> soft [[texture(1)]],
        texture2d<float> medium [[texture(2)]],
        texture2d<float> broad [[texture(3)]],
        texture2d<float> sides [[texture(4)]],
        constant LidFoldUniforms &p [[buffer(0)]]) {
        constexpr sampler sampleMode(coord::normalized, address::clamp_to_edge, filter::linear);
        float turn = p.progress * 1.5707964;
        float taper = p.taper * p.progress;
        float q = (1.0 + taper) / (1.0 + taper * in.uv.y);
        float2 fold = float2((in.uv.x - 0.5) * q + 0.5, in.uv.y * q);
        float rise = 1.0 - fold.y;
        float share = max(cos(turn * p.crop), 0.0001);
        float2 uv = float2(fold.x, 1.0 - rise / (1.0 + (1.0 / share - 1.0) * rise));
        float edge = min(uv.x, 1.0 - uv.x);
        float2 blurUV = float2(p.blurInset + uv.x * p.blurSpan, uv.y);
        float feather = smoothstep(0.0, max(0.0001, p.progress * 0.012 * (1.0 - fold.y)), edge);
        float3 sharp = mix(sides.sample(sampleMode, blurUV).rgb, source.sample(sampleMode, uv).rgb, feather);
        float amount = p.blurPixels * sin(turn) * (1.0 - in.uv.y);
        float3 color;
        if (amount < 6.0) {
            color = mix(sharp, soft.sample(sampleMode, blurUV).rgb, amount / 6.0);
        } else if (amount < 16.0) {
            color = mix(soft.sample(sampleMode, blurUV).rgb, medium.sample(sampleMode, blurUV).rgb, (amount - 6.0) / 10.0);
        } else {
            color = mix(medium.sample(sampleMode, blurUV).rgb, broad.sample(sampleMode, blurUV).rgb,
                        clamp((amount - 16.0) / 20.0, 0.0, 1.0));
        }
        float upper = 1.0 - smoothstep(0.0, 0.85, fold.y);
        float corners = (1.0 - smoothstep(0.0, 0.19, edge)) * upper;
        color *= 1.0 - p.progress * (p.cornerShade * corners + p.topShade * upper);
        return float4(color * p.opacity, p.opacity);
    }
    """
}
