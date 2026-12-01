// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual
//
// The overlay panel, its display link and the capture stream are adapted
// from Softfold by Reff Wu (https://github.com/ReffWu/softfold, MIT License,
// Copyright (c) 2026 Reff Wu and Copyright (c) 2026 Noveum.ai,
// Sources/LiveDesktop.swift) and Lid Plane by Jhey
// (https://github.com/jh3y/lid-plane, GPL-3.0-or-later,
// Sources/LidPlane/DesktopCapture.swift, DisplayEnvironment.swift). Notices in About.

import AppKit
import CoreMedia
import MetalKit
import ScreenCaptureKit

// Zenith fork: what Lid Fold puts on the built-in display. A borderless,
// non-activating, click-through panel above everything on that display only,
// with a Metal view that a display link draws while the desktop folds; and a
// ScreenCaptureKit stream of that display (the panel itself left out) that
// runs only while `LidFoldService` asks. Never an external display.

/// A panel that never takes focus.
final class LidFoldPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Complete captured frames into the renderer.
private final class LidFoldFrames: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    weak var renderer: LidFoldRenderer?
    var onStop: ((Error) -> Void)?

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        renderer?.receive(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let onStop = onStop
        DispatchQueue.main.async { onStop?(error) }
    }
}

/// The built-in display, read from CoreGraphics.
enum LidFoldDisplay {
    static func builtInID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func state() -> LidFoldBuiltInDisplay {
        guard let id = builtInID(), screen(for: id) != nil, CGDisplayIsActive(id) != 0 else { return .missing }
        if CGDisplayIsAsleep(id) != 0 { return .asleep }
        if CGDisplayIsInMirrorSet(id) != 0 { return .mirrored }
        return .usable
    }

    static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }
}

@MainActor
final class LidFoldOverlay: NSObject {
    private(set) var renderer: LidFoldRenderer?
    private var window: LidFoldPanel?
    private var view: MTKView?
    private var link: CADisplayLink?
    private var stream: SCStream?
    private var frames: LidFoldFrames?
    private var filter: SCContentFilter?
    private var configuration: SCStreamConfiguration?
    private(set) var displayID: CGDirectDisplayID?
    private var preparing: Task<Bool, Never>?
    private var drawRate = 60

    /// The overlay drew a clear frame at rest.
    var onRest: (() -> Void)?
    /// The GPU or the stream failed; the service stops folding.
    var onFailure: ((Error) -> Void)?
    /// The fold's progress for a presentation time.
    var progress: ((CFTimeInterval) -> Double)?

    var isShown: Bool { window?.isVisible == true && link?.isPaused == false }
    var isCapturing: Bool { stream != nil }
    var isReady: Bool { renderer != nil && window != nil && filter != nil }

    // MARK: Preparing

    /// Compiles the renderer, makes the panel on the built-in display and
    /// finds it in ScreenCaptureKit's list to leave it out of the capture.
    /// Captures nothing. Returns whether everything is ready.
    func prepare() async -> Bool {
        if isReady, let displayID, let screen = LidFoldDisplay.screen(for: displayID), window?.frame == screen.frame {
            return true
        }
        if let preparing { return await preparing.value }
        let task = Task { await self.build() }
        preparing = task
        let ready = await task.value
        preparing = nil
        return ready
    }

    private func build() async -> Bool {
        guard let id = LidFoldDisplay.builtInID(), let screen = LidFoldDisplay.screen(for: id) else { return false }
        if renderer == nil {
            let made = await Task.detached(priority: .userInitiated) { () -> Result<LidFoldRenderer, Error> in
                Result { try LidFoldRenderer.make() }
            }.value
            switch made {
            case .success(let renderer): self.renderer = renderer
            case .failure(let error):
                onFailure?(error)
                return false
            }
        }
        guard let renderer else { return false }
        if window?.frame != screen.frame || displayID != id { makeWindow(on: screen, renderer: renderer) }
        displayID = id
        guard CGPreflightScreenCaptureAccess(), let window else { return false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { return false }
            let own = content.windows.filter { $0.windowID == CGWindowID(window.windowNumber) }
            guard !own.isEmpty else { return false }
            filter = SCContentFilter(display: display, excludingWindows: own)
            let configuration = SCStreamConfiguration()
            let size = LidFoldFrameRate.captureSize(width: CGDisplayPixelsWide(id) * Int(screen.backingScaleFactor),
                                                    height: CGDisplayPixelsHigh(id) * Int(screen.backingScaleFactor))
            configuration.width = size.width
            configuration.height = size.height
            configuration.queueDepth = 3
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.colorSpaceName = CGColorSpace.sRGB
            self.configuration = configuration
            return true
        } catch {
            return false
        }
    }

    private func makeWindow(on screen: NSScreen, renderer: LidFoldRenderer) {
        tearDownWindow()
        let window = LidFoldPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        window.title = "Zenith Lid Fold"
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        // Above the menu bar, the Dock and the island; clicks pass through.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: renderer.device)
        view.delegate = renderer
        view.colorPixelFormat = .bgra8Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = true
        view.layer?.isOpaque = false
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        renderer.progress = { [weak self] time in
            MainActor.assumeIsolated { self?.progress?(time) ?? 0 }
        }
        renderer.onRest = { [weak self] in MainActor.assumeIsolated { self?.onRest?() } }
        renderer.onFailure = { [weak self] error in MainActor.assumeIsolated { self?.onFailure?(error) } }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.window = window
        self.view = view
        self.link = link
        filter = nil
        applyRate()
    }

    @objc private func tick(_ link: CADisplayLink) {
        renderer?.presentationTime = link.targetTimestamp
        view?.draw()
    }

    // MARK: Showing

    func setLook(_ shape: LidFoldShape) {
        renderer?.shape = shape
    }

    func setDrawRate(_ rate: Int) {
        drawRate = rate
        applyRate()
    }

    private func applyRate() {
        let rate = Float(drawRate)
        view?.preferredFramesPerSecond = drawRate
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 30), maximum: rate, preferred: rate)
    }

    /// Orders the panel in and starts drawing.
    func show() {
        guard let window else { return }
        window.orderFrontRegardless()
        link?.isPaused = false
    }

    /// Back to the front after a Space change.
    func raise() {
        guard isShown else { return }
        window?.orderFrontRegardless()
    }

    /// Stops drawing and orders the panel out.
    func rest() {
        link?.isPaused = true
        window?.orderOut(nil)
    }

    // MARK: Capture

    func startCapture(fps: Int) {
        guard stream == nil, let filter, let configuration, let renderer else { return }
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(fps, 1)))
        let frames = LidFoldFrames()
        frames.renderer = renderer
        frames.onStop = { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dropStream()
                self.onFailure?(error)
            }
        }
        let stream = SCStream(filter: filter, configuration: configuration, delegate: frames)
        do {
            try stream.addStreamOutput(frames, type: .screen,
                                       sampleHandlerQueue: DispatchQueue(label: "id.satuvisual.zenith.lid-fold.capture",
                                                                         qos: .userInteractive))
        } catch {
            onFailure?(error)
            return
        }
        self.frames = frames
        self.stream = stream
        Task { [weak self] in
            do {
                try await stream.startCapture()
            } catch {
                guard let self, self.stream === stream else { return }
                self.dropStream()
                self.onFailure?(error)
            }
        }
    }

    /// Updates the frame rate of a running stream (battery saver).
    func setCaptureRate(_ fps: Int) {
        guard let stream, let configuration else { return }
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(fps, 1)))
        Task { try? await stream.updateConfiguration(configuration) }
    }

    func stopCapture() {
        guard let stream else { return }
        let frames = self.frames
        dropStream()
        Task {
            try? await stream.stopCapture()
            if let frames { try? stream.removeStreamOutput(frames, type: .screen) }
        }
    }

    private func dropStream() {
        stream = nil
        frames = nil
        renderer?.discardFrame()
    }

    // MARK: Tearing down

    /// Everything goes: stream, panel, link and renderer.
    func tearDown() {
        preparing?.cancel()
        stopCapture()
        tearDownWindow()
        renderer = nil
        filter = nil
        configuration = nil
        displayID = nil
    }

    private func tearDownWindow() {
        link?.invalidate()
        link = nil
        view?.isPaused = true
        view?.delegate = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        view = nil
    }
}
