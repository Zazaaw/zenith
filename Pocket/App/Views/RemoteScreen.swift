// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AVFoundation
import CoreMedia
import PocketKit
import SwiftUI
import UIKit

// MARK: - Decoding

/// Puts the Mac's HEVC stream on an `AVSampleBufferDisplayLayer`: the
/// format from the parameter sets, then each frame shown as soon as it
/// decodes. A decoder that loses its place (a dropped frame, the app coming
/// back) flushes and asks the Mac for a key frame.
@MainActor
final class ScreenDecoder {
    private let layer: AVSampleBufferDisplayLayer
    private let session: RemoteSession
    private var format: CMVideoFormatDescription?
    private var waitingForKey = true
    private(set) var size: CGSize?
    /// The stream's pixel size, when it first arrives or changes.
    var onSize: ((CGSize) -> Void)?

    init(layer: AVSampleBufferDisplayLayer, session: RemoteSession) {
        self.layer = layer
        self.session = session
    }

    /// Forgets what was shown; the next frame shown is a key frame.
    func reset() {
        layer.sampleBufferRenderer.flush()
        waitingForKey = true
    }

    func show(_ packet: PocketVideoPacket) {
        switch packet {
        case .format(let width, let height, let sets):
            guard let next = Self.formatDescription(sets) else { return session.askKeyFrame() }
            format = next
            let size = CGSize(width: width, height: height)
            if size != self.size, width > 0, height > 0 {
                self.size = size
                onSize?(size)
            }
        case .frame(let key, let time, let data):
            guard let format else { return session.askKeyFrame() }
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                renderer.flush()
                waitingForKey = true
            }
            if waitingForKey {
                guard key else { return session.askKeyFrame() }
                waitingForKey = false
            }
            guard let sample = Self.sample(data, format: format, time: time, key: key) else {
                waitingForKey = true
                return session.askKeyFrame()
            }
            renderer.enqueue(sample)
        }
    }

    /// VPS, SPS and PPS into a format, with 4-byte NAL lengths as
    /// VideoToolbox writes them on the Mac.
    static func formatDescription(_ sets: [Data]) -> CMVideoFormatDescription? {
        guard sets.count >= 3, sets.allSatisfy({ !$0.isEmpty }) else { return nil }
        let pointers = sets.map { set -> UnsafeMutablePointer<UInt8> in
            let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: set.count)
            set.copyBytes(to: pointer, count: set.count)
            return pointer
        }
        defer { pointers.forEach { $0.deallocate() } }
        let constants = pointers.map { UnsafePointer($0) }
        let sizes = sets.map(\.count)
        var format: CMFormatDescription?
        let status = constants.withUnsafeBufferPointer { sets in
            sizes.withUnsafeBufferPointer { sizes in
                CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                    parameterSetPointers: sets.baseAddress!, parameterSetSizes: sizes.baseAddress!,
                    nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
            }
        }
        return status == noErr ? format : nil
    }

    /// One frame's NAL units as a sample shown at once.
    static func sample(_ data: Data, format: CMVideoFormatDescription, time: UInt64, key: Bool) -> CMSampleBuffer? {
        guard !data.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count,
                blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == kCMBlockBufferNoErr,
              let block else { return nil }
        let copied = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(time), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var size = data.count
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !key {
                CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }
}

// MARK: - The picture

/// A view whose layer shows decoded frames.
final class VideoView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

/// The shared screen: the picture fitted into a stage (turned a quarter in
/// full screen, so the stream reads in landscape while the app stays
/// portrait), zoomed and moved by pinching, and every touch handed to a
/// `TouchPad` in the stage's own (turned) coordinates.
final class ScreenView: TouchSurfaceView {
    let stage = UIView()
    let video = VideoView()
    private(set) var decoder: ScreenDecoder!
    private var streamSize = CGSize(width: 16, height: 10)
    private var rotation: CGFloat = 0
    private var zoom: CGFloat = 1
    /// How far the zoomed picture sits from the middle, in stage points.
    private var offset = CGPoint.zero
    var onZoomed: ((Bool) -> Void)?

    static let maximumZoom: CGFloat = 5

    override init(session: RemoteSession) {
        super.init(session: session)
        decoder = ScreenDecoder(layer: video.displayLayer, session: session)
        clipsToBounds = true
        stage.isUserInteractionEnabled = false
        video.isUserInteractionEnabled = false
        video.displayLayer.videoGravity = .resize
        video.backgroundColor = .black
        addSubview(stage)
        stage.addSubview(video)
        reference = stage
        decoder.onSize = { [weak self] size in self?.setStreamSize(size) }
        pad.normalize = { [weak self] point in self?.normalized(point) }
        pad.onZoom = { [weak self] scale, around, moved in self?.zoom(by: scale, around: around, moved: moved) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let session = pad.session
        if window != nil { session.attach(decoder) } else { session.detach(decoder) }
    }

    func setStreamSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != streamSize else { return }
        streamSize = size
        setNeedsLayout()
    }

    func setRotation(_ angle: CGFloat, animated: Bool) {
        guard angle != rotation else { return }
        rotation = angle
        if animated {
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
                self.layoutStage()
            }
        } else {
            setNeedsLayout()
        }
    }

    func resetZoom() {
        zoom = 1
        offset = .zero
        onZoomed?(false)
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0) {
            self.layoutVideo()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutStage()
    }

    private func layoutStage() {
        let turned = abs(rotation) > 0.01
        let size = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        stage.transform = .identity
        stage.bounds = CGRect(origin: .zero, size: size)
        stage.center = CGPoint(x: bounds.midX, y: bounds.midY)
        stage.transform = CGAffineTransform(rotationAngle: rotation)
        layoutVideo()
    }

    private var fit: CGRect { AVMakeRect(aspectRatio: streamSize, insideRect: stage.bounds) }

    private func layoutVideo() {
        let fit = fit
        offset = clamped(offset, zoom: zoom, fit: fit)
        video.transform = .identity
        video.bounds = CGRect(origin: .zero, size: fit.size)
        video.center = CGPoint(x: fit.midX + offset.x, y: fit.midY + offset.y)
        video.transform = CGAffineTransform(scaleX: zoom, y: zoom)
    }

    /// The zoomed picture may move only as far as it still covers the stage
    /// (or stays centred where it is smaller).
    private func clamped(_ offset: CGPoint, zoom: CGFloat, fit: CGRect) -> CGPoint {
        let reachX = max(0, (fit.width * zoom - stage.bounds.width) / 2)
        let reachY = max(0, (fit.height * zoom - stage.bounds.height) / 2)
        return CGPoint(x: min(reachX, max(-reachX, offset.x)), y: min(reachY, max(-reachY, offset.y)))
    }

    private func zoom(by scale: CGFloat, around point: CGPoint, moved: CGPoint) {
        let next = min(Self.maximumZoom, max(1, zoom * scale))
        let ratio = next / zoom
        let fit = fit
        let center = CGPoint(x: fit.midX + offset.x, y: fit.midY + offset.y)
        // Keeps the spot between the fingers under them while it scales.
        let movedCenter = CGPoint(x: point.x + (center.x - point.x) * ratio + moved.x,
                                  y: point.y + (center.y - point.y) * ratio + moved.y)
        let wasZoomed = zoom > 1.01
        zoom = next
        offset = CGPoint(x: movedCenter.x - fit.midX, y: movedCenter.y - fit.midY)
        layoutVideo()
        if wasZoomed != (zoom > 1.01) { onZoomed?(zoom > 1.01) }
    }

    /// A stage point as 0…1 of the picture; nil well outside it.
    private func normalized(_ point: CGPoint) -> CGPoint? {
        let inVideo = video.convert(point, from: stage)
        let bounds = video.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let x = inVideo.x / bounds.width, y = inVideo.y / bounds.height
        guard (-0.03...1.03).contains(x), (-0.03...1.03).contains(y) else { return nil }
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }
}

/// Lets SwiftUI reset the zoom and know whether the picture is zoomed.
@MainActor
@Observable
final class ScreenHandle {
    var zoomed = false
    @ObservationIgnored weak var view: ScreenView?

    func resetZoom() { view?.resetZoom() }
}

struct ScreenSurface: UIViewRepresentable {
    let session: RemoteSession
    let style: RemoteScreenStyle
    let settings: TouchPad.Settings
    var rotation: CGFloat = 0
    var streamSize: CGSize?
    let handle: ScreenHandle

    func makeUIView(context: Context) -> ScreenView {
        let view = ScreenView(session: session)
        handle.view = view
        view.setRotation(rotation, animated: false)
        return view
    }

    func updateUIView(_ view: ScreenView, context: Context) {
        view.pad.style = style == .touch ? .touch : .trackpad
        view.pad.pinchMagnifies = false
        // No click buttons over the picture, so a tap always clicks.
        var settings = settings
        settings.tapToClick = true
        view.pad.settings = settings
        view.setRotation(rotation, animated: true)
        if let streamSize { view.setStreamSize(streamSize) }
        let handle = handle
        view.onZoomed = { zoomed in handle.zoomed = zoomed }
    }
}

// MARK: - Screen mode

/// The Screen mode: the Mac's screen, fitted into the card; Touch or
/// Trackpad under the picture; which display; full screen.
struct ScreenPanel: View {
    @Environment(PocketModel.self) private var model
    let session: RemoteSession
    @AppStorage(RemotePrefs.quality) private var quality = PocketScreenQuality.balanced
    @AppStorage(RemotePrefs.fps) private var fps = 30
    @AppStorage(RemotePrefs.screenStyle) private var style = RemoteScreenStyle.touch
    @AppStorage(RemotePrefs.speed) private var speed = RemotePrefs.defaultSpeed
    @AppStorage(RemotePrefs.naturalScrolling) private var natural = true
    @State private var display: UInt32?
    @State private var handle = ScreenHandle()
    @State private var fullScreen = false

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Color.black
                ScreenSurface(session: session, style: style, settings: TouchPad.Settings(speed: speed, natural: natural),
                              streamSize: session.screen.streamSize, handle: handle)
                    .accessibilityLabel("Your Mac's screen")
                ScreenStatus(session: session) { start(again: true) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(K.border, lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if handle.zoomed {
                    GlassIcon(symbol: "arrow.down.right.and.arrow.up.left", label: "Fit the screen") { handle.resetZoom() }
                        .padding(10)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(Motion.spring, value: handle.zoomed)
            HStack(spacing: 8) {
                RemoteSegments(options: RemoteScreenStyle.allCases.map { ($0, $0.title) }, selection: $style, compact: true)
                    .frame(maxWidth: 200)
                Spacer(minLength: 0)
                if session.displays.count > 1 {
                    Menu {
                        Picker("Display", selection: $display) {
                            Text("Zenith's choice").tag(UInt32?.none)
                            ForEach(session.displays) { Text($0.name).tag(UInt32?.some($0.id)) }
                        }
                    } label: {
                        IconLabel(symbol: "display.2")
                    }
                    .accessibilityLabel("Display")
                }
                Button {
                    Haptics.soft()
                    session.fullScreen = true
                    fullScreen = true
                } label: {
                    IconLabel(symbol: "arrow.up.left.and.arrow.down.right")
                }
                .pressable()
                .accessibilityLabel("Full screen")
            }
        }
        .onAppear { start() }
        .onDisappear { if !session.fullScreen { session.stopScreen() } }
        .onChange(of: quality) { start() }
        .onChange(of: fps) { start() }
        .onChange(of: display) { start() }
        .onChange(of: fullScreen) { _, shown in if !shown { session.fullScreen = false } }
        .fullScreenCover(isPresented: $fullScreen) {
            ScreenFullView(session: session, style: $style).environment(model)
        }
    }

    private func start(again: Bool = false) {
        if again { Haptics.tap() }
        session.startScreen(PocketScreenRequest(quality: quality, fps: fps, display: display))
    }
}

/// Over the picture: starting, which display is shared, or why it stopped.
private struct ScreenStatus: View {
    let session: RemoteSession
    let again: () -> Void

    var body: some View {
        Group {
            switch session.screen {
            case .idle, .starting:
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(session.isReady ? "Asking your Mac for its screen…" : "Waiting for your Mac…")
                        .font(K.sans(13)).foregroundStyle(.white.opacity(0.7))
                }
                .transition(.opacity)
            case .streaming(let display, _, _):
                VStack {
                    HStack {
                        Text("Shared from \(display.name)").font(K.mono(11)).foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.black.opacity(0.45), in: Capsule())
                        Spacer()
                    }
                    Spacer()
                }
                .padding(10)
                .allowsHitTesting(false)
                .transition(.opacity)
            case .stopped(let reason):
                VStack(spacing: 12) {
                    Text("Sharing stopped").font(K.sans(17, bold: true)).foregroundStyle(.white)
                    Text(reason ?? "Your Mac stopped sharing its screen.")
                        .font(K.sans(13)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: again) {
                        Text("Share again").font(K.sans(14, bold: true)).foregroundStyle(.black)
                            .padding(.horizontal, 18).padding(.vertical, 9)
                            .background(.white, in: Capsule())
                    }
                    .pressable()
                    .disabled(!session.isReady)
                }
                .padding(24)
                .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: session.screen)
    }
}

/// The screen in landscape, filling the phone. The app stays portrait, so
/// the picture and its controls are turned a quarter to match how the
/// phone is held (either way round).
struct ScreenFullView: View {
    let session: RemoteSession
    @Binding var style: RemoteScreenStyle
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RemotePrefs.speed) private var speed = RemotePrefs.defaultSpeed
    @AppStorage(RemotePrefs.naturalScrolling) private var natural = true
    @State private var angle: Double = .pi / 2
    @State private var handle = ScreenHandle()

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Color.black
                ScreenSurface(session: session, style: style, settings: TouchPad.Settings(speed: speed, natural: natural),
                              rotation: angle, streamSize: session.screen.streamSize, handle: handle)
                    .accessibilityLabel("Your Mac's screen")
                controls
                    .frame(width: size.height, height: size.width)
                    .rotationEffect(.radians(angle))
                    .animation(Motion.spring, value: angle)
                    .position(x: size.width / 2, y: size.height / 2)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            follow(UIDevice.current.orientation)
        }
        .onDisappear { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            follow(UIDevice.current.orientation)
        }
    }

    /// Home button (or bar) on the right turns the picture clockwise, on the left the other way.
    private func follow(_ orientation: UIDeviceOrientation) {
        switch orientation {
        case .landscapeLeft: angle = .pi / 2
        case .landscapeRight: angle = -.pi / 2
        default: break
        }
    }

    private var controls: some View {
        VStack {
            HStack(spacing: 8) {
                GlassIcon(symbol: "xmark", label: "Close") { dismiss() }
                Spacer()
                if handle.zoomed {
                    GlassIcon(symbol: "arrow.down.right.and.arrow.up.left", label: "Fit the screen") { handle.resetZoom() }
                        .transition(.scale.combined(with: .opacity))
                }
                GlassIcon(symbol: style == .touch ? "hand.tap" : "rectangle.and.hand.point.up.left",
                          label: style == .touch ? "Touch, switch to Trackpad" : "Trackpad, switch to Touch") {
                    style = style == .touch ? .trackpad : .touch
                }
            }
            Spacer()
            if case .stopped(let reason) = session.screen {
                Text(reason ?? "Your Mac stopped sharing its screen.").font(K.sans(13)).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.5), in: Capsule())
            }
        }
        .padding(.horizontal, 56).padding(.vertical, 18)
        .animation(Motion.spring, value: handle.zoomed)
    }
}

/// A round Liquid Glass button over the picture.
private struct GlassIcon: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .glassEffect(.regular.interactive(), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(label)
    }
}

/// A square control beside the style picker.
private struct IconLabel: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(K.fg)
            .frame(width: 44, height: 44)
            .surface(radius: 14)
            .contentShape(Rectangle())
    }
}

extension RemoteSession.Screen {
    /// The stream's pixel size, once the Mac said it.
    var streamSize: CGSize? {
        if case .streaming(_, let width, let height) = self, width > 0, height > 0 { return CGSize(width: width, height: height) }
        return nil
    }
}
