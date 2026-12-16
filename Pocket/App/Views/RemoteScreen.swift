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
    /// Where the Mac's pointer is now, 0…1 of the picture.
    var onPointer: ((CGPoint) -> Void)?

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
    /// Where the Mac's insertion point is, 0…1 of the picture, while typing.
    private var caret: CGPoint?
    /// How much of this view the iOS keyboard covers.
    private var keyboardCover: CGFloat = 0
    /// The picture covers the whole stage (cropped, moved by two fingers)
    /// instead of fitting inside it.
    private var fills = false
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
        decoder.onPointer = { [weak self] point in self?.follow(point) }
        pad.normalize = { [weak self] point in self?.normalized(point) }
        pad.onZoom = { [weak self] scale, around, moved in self?.zoom(by: scale, around: around, moved: moved) }
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves(_:)), name: name, object: nil)
        }
    }

    /// The keyboard came, went or changed: the picture moves so the
    /// insertion point stays above it.
    @objc private func keyboardMoves(_ note: Notification) {
        var cover: CGFloat = 0
        if note.name != UIResponder.keyboardWillHideNotification,
           let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
           let screen = window?.windowScene?.screen {
            let local = convert(frame, from: screen.coordinateSpace)
            cover = max(0, bounds.maxY - max(local.minY, bounds.minY))
        }
        guard abs(cover - keyboardCover) > 0.5 else { return }
        keyboardCover = cover
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState]) { self.layoutVideo() }
    }

    /// Zoomed in, the picture moves to keep the Mac's pointer in view
    /// (not while a finger on the picture is the pointer itself).
    private func follow(_ point: CGPoint) {
        guard zoom > 1.01 || fills, abs(rotation) < 0.01, pad.style == .trackpad || !pad.touching else { return }
        let fit = fit
        let width = fit.width * zoom, height = fit.height * zoom
        let center = CGPoint(x: fit.midX + offset.x, y: fit.midY + offset.y)
        let at = CGPoint(x: center.x - width / 2 + point.x * width, y: center.y - height / 2 + point.y * height)
        let keep = stage.bounds.insetBy(dx: stage.bounds.width * 0.18, dy: stage.bounds.height * 0.18)
        var shift = CGPoint.zero
        if at.x < keep.minX { shift.x = keep.minX - at.x } else if at.x > keep.maxX { shift.x = keep.maxX - at.x }
        if at.y < keep.minY { shift.y = keep.minY - at.y } else if at.y > keep.maxY { shift.y = keep.maxY - at.y }
        guard abs(shift.x) > 0.5 || abs(shift.y) > 0.5 else { return }
        offset = CGPoint(x: offset.x + shift.x, y: offset.y + shift.y)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.layoutVideo()
        }
    }

    func setCaret(_ point: CGPoint?) {
        guard point != caret else { return }
        caret = point
        guard keyboardCover > 0 else { return }
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState]) { self.layoutVideo() }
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

    func setFills(_ fills: Bool) {
        guard fills != self.fills else { return }
        self.fills = fills
        offset = .zero
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
            self.layoutVideo()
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

    /// Where the unzoomed picture sits: fitted, or covering the stage.
    private var fit: CGRect {
        let fitted = AVMakeRect(aspectRatio: streamSize, insideRect: stage.bounds)
        guard fills, fitted.width > 0, fitted.height > 0 else { return fitted }
        let scale = max(stage.bounds.width / fitted.width, stage.bounds.height / fitted.height)
        let size = CGSize(width: fitted.width * scale, height: fitted.height * scale)
        return CGRect(x: stage.bounds.midX - size.width / 2, y: stage.bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func layoutVideo() {
        let fit = fit
        offset = clamped(offset, zoom: zoom, fit: fit)
        video.transform = .identity
        video.bounds = CGRect(origin: .zero, size: fit.size)
        let center = CGPoint(x: fit.midX + offset.x, y: fit.midY + offset.y)
        video.center = CGPoint(x: center.x, y: center.y + lift(center: center, fit: fit))
        video.transform = CGAffineTransform(scaleX: zoom, y: zoom)
    }

    /// How far up the picture goes for the insertion point to sit in the
    /// middle of what the keyboard leaves; never down, never further than
    /// it takes.
    private func lift(center: CGPoint, fit: CGRect) -> CGFloat {
        guard keyboardCover > 0, let caret, abs(rotation) < 0.01 else { return 0 }
        let height = fit.height * zoom
        let caretY = center.y - height / 2 + caret.y * height
        let wanted = (stage.bounds.height - keyboardCover) / 2
        let most = keyboardCover + max(0, height - stage.bounds.height)
        return max(-most, min(0, wanted - caretY))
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
    /// The Mac's insertion point while the keyboard is up.
    var caret: PocketRect?
    var fills = false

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
        view.setFills(fills)
        view.setCaret(caret.map { CGPoint(x: $0.midX, y: $0.midY) })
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
    @AppStorage(RemotePrefs.screenSound) private var sound = false
    @State private var display: UInt32?
    /// One window alone instead of a display.
    @State private var window: UInt32?
    @State private var picking = false
    @State private var handle = ScreenHandle()
    @State private var fullScreen = false

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Color.black
                ScreenSurface(session: session, style: style, settings: TouchPad.Settings(speed: speed, natural: natural),
                              streamSize: session.screen.streamSize, handle: handle,
                              caret: session.keyboardUp ? session.typingFocus?.caret : nil)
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
                    .frame(maxWidth: 136)
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    picking = true
                } label: {
                    IconLabel(symbol: window == nil ? "display" : "macwindow")
                }
                .pressable()
                .disabled(!session.isReady)
                .accessibilityLabel("What to share")
                Button {
                    Haptics.tap()
                    sound.toggle()
                } label: {
                    IconLabel(symbol: sound && !session.overInternet ? "speaker.wave.2.fill" : "speaker.slash")
                }
                .pressable()
                // The Mac's sound stays off the relay: it would take more than the picture.
                .disabled(session.overInternet)
                .accessibilityLabel(session.overInternet ? "Mac sound, only on your Wi‑Fi" : sound ? "Mac sound on this iPhone, on" : "Mac sound on this iPhone, off")
                Button {
                    Haptics.tap()
                    session.showKeyboard(!session.keyboardUp)
                } label: {
                    IconLabel(symbol: session.keyboardUp ? "keyboard.chevron.compact.down" : "keyboard")
                }
                .pressable()
                .disabled(!session.isReady)
                .accessibilityLabel(session.keyboardUp ? "Hide keyboard" : "Show keyboard")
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
        .remoteKeyboard(session, active: !session.fullScreen)
        .onAppear { start() }
        .onDisappear { if !session.fullScreen { session.stopScreen() } }
        .onChange(of: quality) { start() }
        .onChange(of: fps) { start() }
        .onChange(of: display) { start() }
        .onChange(of: window) { start() }
        .onChange(of: sound) { start() }
        .sheet(isPresented: $picking) {
            RemoteSharePicker(session: session, display: $display, window: $window)
        }
        .onChange(of: fullScreen) { _, shown in if !shown { session.fullScreen = false } }
        .fullScreenCover(isPresented: $fullScreen) {
            ScreenFullView(session: session, style: $style).environment(model)
        }
    }

    private func start(again: Bool = false) {
        if again { Haptics.tap() }
        session.startScreen(PocketScreenRequest(quality: quality, fps: fps, display: display, window: window, audio: sound))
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
            case .streaming(let name, _, _):
                VStack {
                    HStack {
                        Text("Shared from \(name)").font(K.mono(11)).foregroundStyle(.white.opacity(0.85))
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

/// The screen filling the phone, which turns to landscape for it: the
/// picture fitted in the middle, the side columns in the room left beside
/// it (or over it, at a tap, where there's too little), and the keyboard
/// along the long side when it's up. Fill covers the whole phone instead,
/// with no columns, and the buttons step aside after a moment.
struct ScreenFullView: View {
    let session: RemoteSession
    @Binding var style: RemoteScreenStyle
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RemotePrefs.speed) private var speed = RemotePrefs.defaultSpeed
    @AppStorage(RemotePrefs.naturalScrolling) private var natural = true
    @State private var handle = ScreenHandle()
    /// The columns over the picture, where they don't fit beside it.
    @State private var railsOver = false
    /// The columns beside the picture, where they fit; off for a quieter screen.
    @AppStorage(RemotePrefs.railsScreen) private var rails = true
    @AppStorage(RemotePrefs.screenFill) private var fill = false
    @AppStorage(RemotePrefs.screenSound) private var sound = false
    /// The buttons on top; in Fill they hide after a moment, behind a small handle.
    @State private var chrome = true

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let stream = session.screen.streamSize ?? CGSize(width: 16, height: 10)
            let fit = AVMakeRect(aspectRatio: stream, insideRect: CGRect(origin: .zero, size: size))
            let side = (size.width - fit.width) / 2
            let roomy = !fill && size.width > size.height && side >= RemoteRailMetrics.minimumWidth
            let beside = roomy && rails
            let frame = fill ? CGRect(origin: .zero, size: size) : fit
            ZStack {
                Color.black
                ScreenSurface(session: session, style: style, settings: TouchPad.Settings(speed: speed, natural: natural),
                              streamSize: session.screen.streamSize, handle: handle,
                              caret: session.keyboardUp ? session.typingFocus?.caret : nil, fills: fill)
                    .accessibilityLabel("Your Mac's screen")
                if beside || (!roomy && !fill && railsOver) {
                    HStack(spacing: 0) {
                        rail(.left, width: beside ? side : 84, over: !beside)
                        Spacer(minLength: 0)
                        rail(.right, width: beside ? side : 84, over: !beside)
                    }
                    .transition(.opacity)
                }
                controls(roomy: roomy)
                    .padding(.horizontal, fill ? 36 : 0)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
            .animation(Motion.spring, value: railsOver)
            .animation(Motion.spring, value: rails)
            .animation(Motion.spring, value: fill)
        }
        .task(id: chrome && fill) {
            guard chrome, fill else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.spring) { chrome = false }
        }
        .ignoresSafeArea()
        .remoteDictation(session)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .remoteKeyboard(session, active: true)
        .remoteFullScreen(.landscape)
    }

    private func rail(_ side: RemoteRailSide, width: CGFloat, over: Bool) -> some View {
        RemoteRail(session: session, side: side)
            .frame(width: width)
            .background { if over { Rectangle().fill(.black.opacity(0.6)) } }
    }

    private func controls(roomy: Bool) -> some View {
        VStack {
            if chrome || !fill {
                buttons(roomy: roomy)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                HStack {
                    Spacer()
                    GlassIcon(symbol: "ellipsis", label: "Show the buttons") {
                        withAnimation(Motion.spring) { chrome = true }
                    }
                    .opacity(0.55)
                }
                .transition(.opacity)
            }
            Spacer()
            if case .stopped(let reason) = session.screen {
                Text(reason ?? "Your Mac stopped sharing its screen.").font(K.sans(13)).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.5), in: Capsule())
            }
        }
        .padding(12)
        .animation(Motion.spring, value: handle.zoomed)
    }

    private func buttons(roomy: Bool) -> some View {
            HStack(spacing: 8) {
                GlassIcon(symbol: "xmark", label: "Close") { close() }
                Spacer()
                if handle.zoomed {
                    GlassIcon(symbol: "arrow.down.right.and.arrow.up.left", label: "Fit the screen") { handle.resetZoom() }
                        .transition(.scale.combined(with: .opacity))
                }
                if !fill {
                    let shown = roomy ? rails : railsOver
                    GlassIcon(symbol: "sidebar.squares.leading", label: shown ? "Hide side controls" : "Show side controls",
                              on: shown) {
                        if roomy { rails.toggle() } else { railsOver.toggle() }
                    }
                }
                GlassIcon(symbol: fill ? "aspectratio.fill" : "aspectratio",
                          label: fill ? "Fill the phone, switch to Fit" : "Fit, switch to Fill", on: fill) {
                    fill.toggle()
                    chrome = true
                }
                if !session.overInternet {
                    GlassIcon(symbol: sound ? "speaker.wave.2.fill" : "speaker.slash", label: sound ? "Mac sound, on" : "Mac sound, off",
                              on: sound) { sound.toggle() }
                }
                GlassIcon(symbol: "keyboard", label: session.keyboardUp ? "Hide keyboard" : "Show keyboard", on: session.keyboardUp) {
                    session.showKeyboard(!session.keyboardUp)
                }
                .disabled(!session.isReady)
                GlassIcon(symbol: style == .touch ? "hand.tap" : "rectangle.and.hand.point.up.left",
                          label: style == .touch ? "Touch, switch to Trackpad" : "Trackpad, switch to Touch") {
                    style = style == .touch ? .trackpad : .touch
                }
            }
    }

    private func close() {
        RemoteOrientation.allow(.portrait)
        dismiss()
    }
}

/// What to share: a display, or one window alone (which fits the phone
/// better and reads larger). The windows are asked of the Mac each time.
private struct RemoteSharePicker: View {
    let session: RemoteSession
    @Binding var display: UInt32?
    @Binding var window: UInt32?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    choice(symbol: "display", title: "Zenith's choice", detail: "the display set in Zenith",
                           selected: window == nil && display == nil) { display = nil; window = nil }
                    ForEach(session.displays) { item in
                        choice(symbol: "display", title: item.name, detail: "\(Int(item.width))×\(Int(item.height)) points",
                               selected: window == nil && display == item.id) { display = item.id; window = nil }
                    }
                } header: {
                    header("A display")
                }
                Section {
                    if session.windows.isEmpty {
                        HStack(spacing: 10) {
                            if session.listingWindows { ProgressView().tint(K.muted) }
                            Text(session.listingWindows ? "Asking your Mac…" : "No windows to share.")
                                .font(K.sans(14)).foregroundStyle(K.muted)
                        }
                        .listRowBackground(K.card)
                    }
                    ForEach(session.windows) { item in
                        choice(symbol: "macwindow", title: item.app, detail: item.title.isEmpty ? "untitled" : item.title,
                               selected: window == item.id) { window = item.id }
                    }
                } header: {
                    header("One window")
                } footer: {
                    Text("A window alone fills more of the iPhone. Its app comes to the front on your Mac.")
                        .font(K.sans(13)).foregroundStyle(K.faint)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(K.bg)
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { session.listWindows() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(session.listingWindows)
                        .accessibilityLabel("Ask again")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.font(K.sans(15, bold: true))
                }
            }
        }
        .foregroundStyle(K.fg)
        .tint(K.fg)
        .presentationDetents([.medium, .large])
        .presentationBackground(K.bg)
        .onAppear { session.listWindows() }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased()).font(K.sans(11, bold: true)).tracking(1.1).foregroundStyle(K.faint)
    }

    private func choice(symbol: String, title: String, detail: String, selected: Bool,
                        pick: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            pick()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(K.muted)
                    .frame(width: 32, height: 32)
                    .background(K.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(K.sans(15, bold: true)).foregroundStyle(K.fg).lineLimit(1)
                    Text(detail).font(K.mono(11)).foregroundStyle(K.faint).lineLimit(1)
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(K.fg) }
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(K.card)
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
