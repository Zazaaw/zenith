// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import CoreMedia
import ScreenCaptureKit
import VideoToolbox

/// Zenith fork: Pocket Remote's Screen mode, one display streamed to the
/// phone over the local link. ScreenCaptureKit hands over the display (with
/// the pointer) only when it changes, VideoToolbox makes HEVC of it in real
/// time (low-latency rate control where the encoder has it, no reordered
/// frames, a key frame every two seconds and whenever the phone asks), and
/// each frame goes out as a `PocketVideoPacket`: the format (VPS, SPS, PPS)
/// before every key frame, then the frame in 4-byte length-prefixed NAL
/// units. A socket that falls behind loses frames rather than seconds; after
/// a lost frame nothing goes until the next key frame, which is asked for at
/// once. Capture and encoding run on their own queue, sending on the
/// connection's. `stop()` may be called from anywhere, any number of times.
final class PocketRemoteScreen: NSObject, @unchecked Sendable {
    struct Plan: Equatable {
        /// The display shared, or the one the window was on when it was picked.
        let display: PocketDisplay
        /// One window instead of the whole display.
        let window: PocketWindow?
        let width: Int
        let height: Int
        let fps: Int
        let bitRate: Int
        /// The Mac's sound goes too.
        let audio: Bool
        /// Over the internet relay: smaller, slower, paced by the phone.
        let far: Bool

        /// The stream for `display` (or `window` on it) at `quality` and
        /// `fps`: its pixels (the display's mode says how many per point),
        /// capped by the quality.
        static func make(display: PocketDisplay, window: PocketWindow? = nil, quality: PocketScreenQuality, fps: Int,
                         audio: Bool, far: Bool = false) -> Plan {
            var scale = 2.0
            if let mode = CGDisplayCopyDisplayMode(display.id), mode.width > 0 {
                scale = Double(mode.pixelWidth) / Double(mode.width)
            }
            let size = pocketStreamSize(width: window?.width ?? display.width, height: window?.height ?? display.height,
                                        scale: scale, maxPixels: far ? PocketRemoteRules.farPixels : quality.maxPixels)
            guard !far else {
                // No sound: as plain samples it would take more than the picture.
                return Plan(display: display, window: window, width: size.width, height: size.height,
                            fps: PocketRemoteRules.farFPS, bitRate: PocketFarPacer().bitRate, audio: false, far: true)
            }
            return Plan(display: display, window: window, width: size.width, height: size.height, fps: fps,
                        bitRate: quality.bitRate(fps: fps), audio: audio, far: false)
        }
    }

    let plan: Plan
    private let connection: PocketLocalConnection
    private let captureQueue = DispatchQueue(label: "id.satuvisual.zenith.pocket.remote.capture", qos: .userInteractive)
    private let soundQueue = DispatchQueue(label: "id.satuvisual.zenith.pocket.remote.sound", qos: .userInteractive)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var stream: SCStream?
    private var encoder: VTCompressionSession?
    private var stopped = false
    private var forceKeyFrame = true
    private var lastImage: CVImageBuffer?
    private var lastTime: CMTime = .invalid
    private var startTime: CMTime?
    /// Far only: what the connection takes, a picture held back until it
    /// takes more, and how often the still picture is yet to be sent again.
    private var pacer = PocketFarPacer()
    private var held = false
    private var refinesLeft = 0
    // The capture queue only.
    private var refine: DispatchWorkItem?
    // The connection's queue only.
    private var awaitingKeyFrame = true

    /// The stream ended by itself (the system stopped it), with a line for
    /// the phone. Called on the connection's queue.
    var onEnded: ((String) -> Void)?

    init(connection: PocketLocalConnection, plan: Plan) {
        self.connection = connection
        self.plan = plan
        super.init()
    }

    // MARK: Starting and stopping

    /// Starts capturing and encoding; `completion` runs on the connection's
    /// queue with nil once frames flow, or the line the phone shows.
    func start(completion: @escaping (String?) -> Void) {
        let queue = connection.queue
        func finish(_ message: String?) { queue.async { completion(message) } }
        guard PocketRemoteAccess.canCapture else { return finish(PocketRemoteText.needsScreenRecording) }
        Task { [self] in
            let content: SCShareableContent
            do {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            } catch {
                return finish(PocketRemoteAccess.canCapture ? PocketRemoteText.screenFailed : PocketRemoteText.needsScreenRecording)
            }
            let filter: SCContentFilter
            if let window = plan.window {
                guard let shared = content.windows.first(where: { $0.windowID == window.id }) else {
                    return finish(PocketRemoteText.windowGone)
                }
                filter = SCContentFilter(desktopIndependentWindow: shared)
            } else {
                guard let display = content.displays.first(where: { $0.displayID == plan.display.id }) else {
                    return finish(PocketRemoteText.noDisplay)
                }
                filter = SCContentFilter(display: display, excludingWindows: [])
            }
            guard let encoder = makeEncoder() else { return finish(PocketRemoteText.screenFailed) }
            let stream = SCStream(filter: filter, configuration: configuration(), delegate: self)
            let proceed = lock.withLock { () -> Bool in
                guard !stopped else { return false }
                self.stream = stream
                self.encoder = encoder
                return true
            }
            guard proceed else {
                VTCompressionSessionInvalidate(encoder)
                return finish(nil)
            }
            do {
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
                if plan.audio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: soundQueue) }
                try await stream.startCapture()
            } catch {
                stop()
                return finish(PocketRemoteText.screenFailed)
            }
            finish(nil)
        }
    }

    func stop() {
        let (stream, encoder) = lock.withLock { () -> (SCStream?, VTCompressionSession?) in
            guard !stopped else { return (nil, nil) }
            stopped = true
            defer { self.stream = nil; self.encoder = nil; lastImage = nil }
            return (self.stream, self.encoder)
        }
        stream?.stopCapture { _ in }
        // After any encode already on its way.
        if let encoder { captureQueue.async { VTCompressionSessionInvalidate(encoder) } }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    /// The phone's decoder lost its place, or a frame was dropped: the next
    /// frame is a key frame, and the screen as last seen is sent again at
    /// once (a still screen sends nothing by itself).
    func requestKeyFrame() {
        let image = lock.withLock { () -> CVImageBuffer? in
            forceKeyFrame = true
            return lastImage
        }
        if let image { captureQueue.async { [weak self] in self?.encode(image) } }
    }

    private func configuration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = plan.width
        configuration.height = plan.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(plan.fps))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.showsCursor = true
        configuration.queueDepth = 6
        configuration.capturesAudio = plan.audio
        if plan.audio {
            configuration.sampleRate = PocketRemoteSound.sampleRate
            configuration.channelCount = PocketRemoteSound.channels
            configuration.excludesCurrentProcessAudio = true
        }
        return configuration
    }

    // MARK: Encoding

    private func makeEncoder() -> VTCompressionSession? {
        func create(_ specification: CFDictionary?) -> VTCompressionSession? {
            var session: VTCompressionSession?
            let status = VTCompressionSessionCreate(allocator: nil, width: Int32(plan.width), height: Int32(plan.height),
                                                    codecType: kCMVideoCodecType_HEVC,
                                                    encoderSpecification: specification, imageBufferAttributes: nil,
                                                    compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                                    compressionSessionOut: &session)
            return status == noErr ? session : nil
        }
        // Low-latency rate control where the HEVC encoder offers it.
        let lowLatency = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: kCFBooleanTrue] as CFDictionary
        guard let session = create(lowLatency) ?? create(nil) else { return nil }
        // The relay loses nothing, so far away a key frame (the largest) goes only when asked for.
        let keySeconds = plan.far ? 3600 : PocketRemoteRules.keyFrameSeconds
        let keyEvery = plan.fps * keySeconds
        let properties: [CFString: CFTypeRef] = [
            kVTCompressionPropertyKey_RealTime: kCFBooleanTrue,
            kVTCompressionPropertyKey_AllowFrameReordering: kCFBooleanFalse,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_HEVC_Main_AutoLevel,
            kVTCompressionPropertyKey_AverageBitRate: plan.bitRate as CFNumber,
            kVTCompressionPropertyKey_ExpectedFrameRate: plan.fps as CFNumber,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: keyEvery as CFNumber,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: keySeconds as CFNumber,
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: kCFBooleanTrue,
        ]
        // Each is best effort: an encoder that lacks one still streams.
        for (key, value) in properties { _ = VTSessionSetProperty(session, key: key, value: value) }
        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }

    /// On the capture queue.
    private func encode(_ image: CVImageBuffer) {
        let taken = lock.withLock { () -> (VTCompressionSession, Bool, CMTime)? in
            guard !stopped, let encoder else { return nil }
            lastImage = image
            if plan.far, !pacer.maySend(at: Self.uptime()) {
                // The newest picture goes once the phone has caught up.
                held = true
                return nil
            }
            held = false
            let key = forceKeyFrame
            forceKeyFrame = false
            // The host clock, always forward: a frame sent again keeps the order.
            var time = CMClockGetTime(CMClockGetHostTimeClock())
            if lastTime.isValid, time <= lastTime { time = CMTimeAdd(lastTime, CMTime(value: 1, timescale: 1_000_000)) }
            lastTime = time
            if startTime == nil { startTime = time }
            if plan.far { pacer.sent(Self.micros(time, since: startTime ?? time), at: Self.uptime()) }
            return (encoder, key, time)
        }
        guard let (encoder, key, time) = taken else { return }
        if plan.far { scheduleRefine() }
        let options = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(encoder, imageBuffer: image, presentationTimeStamp: time,
                                                     duration: .invalid, frameProperties: options,
                                                     infoFlagsOut: nil) { [weak self] status, flags, sample in
            self?.encoded(status: status, flags: flags, sample: sample)
        }
        if status != noErr {
            lock.withLock {
                if key { forceKeyFrame = true }
                forget(time)
            }
        }
    }

    // MARK: Far away

    private static func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A frame's time as the phone knows it.
    private static func micros(_ time: CMTime, since start: CMTime) -> UInt64 {
        UInt64(max(0, CMTimeConvertScale(CMTimeSubtract(time, start), timescale: 1_000_000, method: .roundTowardZero).value))
    }

    /// Under `lock`: a frame that never left isn't waited for.
    private func forget(_ time: CMTime) {
        guard plan.far, let startTime else { return }
        pacer.forget(Self.micros(time, since: startTime))
    }

    /// The phone has every frame up to `time`: the bit rate follows, and a
    /// picture held back goes.
    func seen(_ time: UInt64) {
        let (encoder, rate, image) = lock.withLock { () -> (VTCompressionSession?, Int?, CVImageBuffer?) in
            guard !stopped, plan.far else { return (nil, nil, nil) }
            let changed = pacer.seen(time, at: Self.uptime())
            let next = held && pacer.maySend(at: Self.uptime()) ? lastImage : nil
            return (self.encoder, changed ? pacer.bitRate : nil, next)
        }
        guard let encoder, rate != nil || image != nil else { return }
        captureQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            if let rate {
                VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_AverageBitRate, value: rate as CFNumber)
            }
            if let image { self.encode(image) }
        }
    }

    /// On the capture queue: the still picture again in a moment, a few
    /// times, unless a new one comes first.
    private func scheduleRefine() {
        refine?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let image = self.lock.withLock { () -> CVImageBuffer? in
                guard !self.stopped, self.refinesLeft > 0 else { return nil }
                self.refinesLeft -= 1
                return self.lastImage
            }
            if let image { self.encode(image) }
        }
        refine = work
        captureQueue.asyncAfter(deadline: .now() + PocketRemoteRules.farRefineEvery, execute: work)
    }

    /// A frame the encoder dropped: nothing sent before it is waited for, and
    /// the still picture goes again by `scheduleRefine`.
    private func abandon() {
        lock.withLock {
            let rate = pacer
            pacer = PocketFarPacer(resuming: rate)
            refinesLeft = max(refinesLeft, 1)
        }
    }

    private func encoded(status: OSStatus, flags: VTEncodeInfoFlags, sample: CMSampleBuffer?) {
        guard status == noErr, !flags.contains(.frameDropped), let sample, let data = Self.bytes(sample) else {
            // Far away the phone's word on it would never come: the newest picture instead.
            if plan.far { abandon() }
            return
        }
        let key = Self.isKeyFrame(sample)
        let start = lock.withLock { startTime } ?? sample.presentationTimeStamp
        let micros = Self.micros(sample.presentationTimeStamp, since: start)
        var format: Data?
        if key {
            guard let description = sample.formatDescription, let sets = Self.parameterSets(description) else {
                lock.withLock { forceKeyFrame = true }
                return
            }
            let size = CMVideoFormatDescriptionGetDimensions(description)
            format = PocketVideoPacket.format(width: Int(size.width), height: Int(size.height), parameterSets: sets).encoded()
        }
        let frame = PocketVideoPacket.frame(keyFrame: key, time: micros, data: data).encoded()
        connection.queue.async { [weak self] in self?.deliver(format: format, frame: frame, key: key) }
    }

    /// On the connection's queue.
    private func deliver(format: Data?, frame: Data, key: Bool) {
        guard !isStopped, connection.isReady else { return }
        if key, let format {
            connection.send(format, on: .video)
            connection.send(frame, on: .video)
            awaitingKeyFrame = false
            return
        }
        guard !awaitingKeyFrame else { return }
        // Far away the pacer already held what wouldn't fit.
        guard !plan.far else { connection.send(frame, on: .video); return }
        if !connection.send(frame, on: .video, dropIfBehind: PocketRemoteRules.videoBacklog) {
            // Every frame after this one leans on it: wait for a key frame.
            awaitingKeyFrame = true
            requestKeyFrame()
        }
    }

    // MARK: Sound

    /// On the sound queue: the Mac's sound as 16-bit PCM, out at once (a
    /// socket far behind loses it rather than lag further).
    private func sound(_ sample: CMSampleBuffer) {
        guard let description = sample.formatDescription,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else { return }
        let channels = Int(format.mChannelsPerFrame)
        let frames = CMSampleBufferGetNumSamples(sample)
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        guard channels > 0, frames > 0 else { return }
        var pcm = Data()
        do {
            try sample.withAudioBufferList { list, _ in
                let buffers = Array(list)
                let pointers = buffers.map { $0.mData?.assumingMemoryBound(to: Float.self) }
                let outChannels = min(channels, PocketRemoteSound.channels)
                pcm = PocketRemoteSound.pcm16(frames: frames, channels: outChannels) { frame, channel in
                    if interleaved {
                        guard let base = pointers.first ?? nil else { return 0 }
                        return base[frame * channels + channel]
                    }
                    guard channel < pointers.count, let base = pointers[channel] else { return 0 }
                    return base[frame]
                }
            }
        } catch {
            return
        }
        guard !pcm.isEmpty else { return }
        let time = sample.presentationTimeStamp
        let start = lock.withLock { () -> CMTime? in
            guard !stopped else { return nil }
            if startTime == nil { startTime = time }
            return startTime
        }
        guard let start else { return }
        let micros = UInt64(max(0, CMTimeConvertScale(CMTimeSubtract(time, start), timescale: 1_000_000,
                                                      method: .roundTowardZero).value))
        let packet = PocketAudioPacket(sampleRate: Int(format.mSampleRate), channels: min(channels, PocketRemoteSound.channels),
                                       time: micros, samples: pcm).encoded()
        connection.queue.async { [weak self] in
            guard let self, !self.isStopped, self.connection.isReady else { return }
            self.connection.send(packet, on: .audio, dropIfBehind: PocketRemoteRules.audioBacklog)
        }
    }

    // MARK: Samples

    private static func isComplete(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    private static func isKeyFrame(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else { return true }
        return !(first[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
    }

    private static func bytes(_ sample: CMSampleBuffer) -> Data? {
        guard let block = sample.dataBuffer else { return nil }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0 else { return nil }
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
        }
        return status == noErr ? data : nil
    }

    /// The VPS, SPS and PPS, in order.
    private static func parameterSets(_ description: CMFormatDescription) -> [Data]? {
        var count = 0
        guard CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(description, parameterSetIndex: 0,
                                                                 parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                                                                 parameterSetCountOut: &count,
                                                                 nalUnitHeaderLengthOut: nil) == noErr, count > 0
        else { return nil }
        var sets: [Data] = []
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            guard CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(description, parameterSetIndex: index,
                                                                     parameterSetPointerOut: &pointer,
                                                                     parameterSetSizeOut: &size,
                                                                     parameterSetCountOut: nil,
                                                                     nalUnitHeaderLengthOut: nil) == noErr,
                  let pointer else { return nil }
            sets.append(Data(bytes: pointer, count: size))
        }
        return sets
    }
}

extension PocketRemoteScreen: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio, CMSampleBufferIsValid(sampleBuffer) { return sound(sampleBuffer) }
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer), Self.isComplete(sampleBuffer),
              let image = sampleBuffer.imageBuffer else { return }
        if plan.far { lock.withLock { refinesLeft = PocketRemoteRules.farRefines } }
        encode(image)
    }
}

extension PocketRemoteScreen: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard !isStopped else { return }
        stop()
        // Stopped from the system's own screen sharing menu, or failed.
        let nsError = error as NSError
        let byPerson = nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.userStopped.rawValue
        let message = byPerson ? PocketRemoteText.stoppedOnMac : PocketRemoteText.screenFailed
        connection.queue.async { [weak self] in self?.onEnded?(message) }
    }
}
