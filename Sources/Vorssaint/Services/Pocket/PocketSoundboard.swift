// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Zenith fork: Pocket Deck's soundboard. A sound key plays on the Mac's
/// speakers. While a soundboard folder is open on the phone, the sounds also
/// go into the microphone: Zenith mixes the real microphone with them into
/// BlackHole and makes BlackHole the Mac's input, so a call (Meet, Zoom,
/// Discord on "default") hears both; leaving the folder puts the input
/// back. The input to put back is kept in the preferences until it is, so a
/// crash or a quit still hands it back on the next start. Main thread only.
final class PocketSoundboard {
    static let shared = PocketSoundboard()
    /// Posted on the main thread when what `state` says changed.
    static let changed = Notification.Name("ZenithPocketSoundboardChanged")
    /// The input to give back, by UID, while BlackHole stands in for it.
    static let restoreKey = "zenithPocketSoundboardRestoreInput"

    /// Zenith's own sound folder: sound keys name files in it, nothing else plays.
    static var folder: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("DeckSounds", isDirectory: true)
    }

    private struct Playback {
        let id = UUID()
        let speaker: AVAudioPlayer
        var node: AVAudioPlayerNode?
        let startedAt: Date
        let duration: Double
    }

    private(set) var isOpen = false
    private var playing: [String: Playback] = [:]
    private var route: PocketSoundboardRoute?
    private var problem: String?
    private var micName: String?

    private init() {}

    /// What the phone sees; nil while nothing plays and no soundboard is open.
    var state: PocketSoundboardState? {
        guard isOpen || !playing.isEmpty else { return nil }
        let list = playing.map { PocketSoundboardState.Playing(key: $0.key, startedAt: $0.value.startedAt, duration: $0.value.duration) }
            .sorted { $0.startedAt < $1.startedAt }
        return PocketSoundboardState(onMic: route != nil, micName: route == nil ? nil : micName,
                                     problem: isOpen ? problem : nil, playing: list)
    }

    // MARK: Playing

    /// Plays `sound` for the key `key`, or stops it when it already plays.
    /// Returns why it couldn't.
    func toggle(key: String, sound: PocketDeckSound) -> String? {
        if playing[key] != nil {
            stop(key)
            return nil
        }
        guard let url = Self.url(sound.file) else { return PocketSoundboardText.missing }
        guard let speaker = try? AVAudioPlayer(contentsOf: url) else { return PocketSoundboardText.unreadable }
        speaker.volume = Float(min(1, max(0, sound.volume)))
        speaker.prepareToPlay()
        var playback = Playback(speaker: speaker, startedAt: Date(), duration: speaker.duration)
        playback.node = route?.play(url, volume: speaker.volume)
        speaker.play()
        playing[key] = playback
        let id = playback.id
        DispatchQueue.main.asyncAfter(deadline: .now() + speaker.duration + 0.15) { [weak self] in
            guard let self, self.playing[key]?.id == id else { return }
            self.playing[key] = nil
            self.changed()
        }
        changed()
        return nil
    }

    func stop(_ key: String) {
        guard let playback = playing.removeValue(forKey: key) else { return }
        playback.speaker.stop()
        if let node = playback.node { route?.stop(node) }
        changed()
    }

    func stopAll() {
        guard !playing.isEmpty else { return }
        for playback in playing.values {
            playback.speaker.stop()
            if let node = playback.node { route?.stop(node) }
        }
        playing = [:]
        changed()
    }

    /// A sound heard on this Mac only, for the editor.
    private var preview: AVAudioPlayer?
    func preview(_ sound: PocketDeckSound) {
        preview?.stop()
        guard let url = Self.url(sound.file), let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.volume = Float(sound.volume)
        player.play()
        preview = player
    }

    // MARK: The microphone

    /// The phone opened (true) or left (false) a soundboard folder. Returns
    /// why the sounds aren't on the microphone, when they can't be.
    @discardableResult
    func setOpen(_ open: Bool) -> String? {
        // Opened again while it isn't on the microphone (BlackHole came since,
        // or the microphone was allowed): it tries again.
        let retry = open && isOpen && route == nil
        guard open != isOpen || retry else { return open ? problem : nil }
        isOpen = open
        if open {
            problem = nil
            putOnMic()
        } else {
            takeOffMic()
            problem = nil
        }
        changed()
        return problem
    }

    /// Puts the input back if a run that ended without doing so left it on
    /// BlackHole (Zenith crashed, or quit while a soundboard was open).
    func recover() {
        guard !isOpen, UserDefaults.standard.string(forKey: Self.restoreKey) != nil else { return }
        giveInputBack()
    }

    /// Zenith quits: every sound stops and the input goes back.
    func shutdown() {
        stopAll()
        if isOpen { isOpen = false; takeOffMic() }
    }

    private func putOnMic() {
        guard let blackHole = PocketAudioDevices.blackHole() else {
            problem = PocketAudioDevices.blackHoleInstalled ? PocketSoundboardText.blackHoleNotLoaded : PocketSoundboardText.noBlackHole
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            problem = PocketSoundboardText.asking
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    guard self.isOpen, self.route == nil else { return }
                    self.problem = granted ? nil : PocketSoundboardText.noMicAccess
                    if granted { self.putOnMic() }
                    self.changed()
                }
            }
            return
        default:
            problem = PocketSoundboardText.noMicAccess
            return
        }
        // The real microphone: the input now, unless that's already BlackHole
        // (a run that didn't hand it back), then the one it stood in for.
        let current = PocketAudioDevices.defaultInput()
        var mic = current
        if let current, current == blackHole {
            mic = UserDefaults.standard.string(forKey: Self.restoreKey).flatMap(PocketAudioDevices.device(uid:))
                ?? PocketAudioDevices.builtInInput()
        }
        guard let mic, mic != blackHole else {
            problem = PocketSoundboardText.noMic
            return
        }
        do {
            route = try PocketSoundboardRoute(blackHole: blackHole, mic: mic)
        } catch {
            problem = PocketSoundboardText.routeFailed
            return
        }
        micName = PocketAudioDevices.name(mic)
        if UserDefaults.standard.string(forKey: Self.restoreKey) == nil, let uid = PocketAudioDevices.uid(mic) {
            UserDefaults.standard.set(uid, forKey: Self.restoreKey)
        }
        if PocketAudioDevices.setDefaultInput(blackHole) != noErr {
            route?.shutdown(); route = nil
            problem = PocketSoundboardText.routeFailed
            giveInputBack()
            return
        }
        // What plays already joins the microphone from here.
        for (key, playback) in playing {
            guard let url = playback.speaker.url else { continue }
            playing[key]?.node = route?.play(url, volume: playback.speaker.volume, from: playback.speaker.currentTime)
        }
    }

    private func takeOffMic() {
        route?.shutdown()
        route = nil
        for key in playing.keys { playing[key]?.node = nil }
        giveInputBack()
    }

    /// The input back to the microphone BlackHole stood in for, if BlackHole
    /// is still the input: a microphone picked since stays.
    private func giveInputBack() {
        let saved = UserDefaults.standard.string(forKey: Self.restoreKey)
        UserDefaults.standard.removeObject(forKey: Self.restoreKey)
        guard let blackHole = PocketAudioDevices.blackHole(), PocketAudioDevices.defaultInput() == blackHole else { return }
        guard let back = saved.flatMap(PocketAudioDevices.device(uid:)) ?? PocketAudioDevices.builtInInput() else { return }
        _ = PocketAudioDevices.setDefaultInput(back)
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // MARK: Files

    /// A file in Zenith's sound folder; nil for a name that would leave it.
    static func url(_ file: String) -> URL? {
        guard PocketSoundboardRules.isFileName(file), let folder else { return nil }
        let url = folder.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Copies an audio file into the sound folder: the key keeps working
    /// when the original moves.
    static func importFile(_ source: URL) -> PocketDeckSound? {
        guard let folder, PrivateFileStore.createDirectory(at: folder),
              let player = try? AVAudioPlayer(contentsOf: source), player.duration > 0 else { return nil }
        let name = PocketSoundboardRules.fileName(for: source.lastPathComponent) { name in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
        let target = folder.appendingPathComponent(name)
        guard (try? FileManager.default.copyItem(at: source, to: target)) != nil else { return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return PocketDeckSound(file: name, volume: 1, duration: (player.duration * 10).rounded() / 10)
    }

    static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aif", "aiff", "caf", "aac"]
}

// MARK: - Into BlackHole

/// Two engines while a soundboard is open: one hears the real microphone,
/// one plays into BlackHole the microphone (through a short buffer) and
/// every sound. Each holds one device, so neither has to bridge two clocks.
final class PocketSoundboardRoute {
    private let output = AVAudioEngine()
    private let capture = AVAudioEngine()
    private let ring: PocketSoundRing
    private let format: AVAudioFormat
    private var nodes: [ObjectIdentifier: AVAudioPlayerNode] = [:]

    enum Failure: Error { case device, format }

    init(blackHole: AudioObjectID, mic: AudioObjectID) throws {
        guard let outUnit = output.outputNode.audioUnit,
              Self.setDevice(blackHole, on: outUnit) == noErr else { throw Failure.device }
        let rate = output.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { throw Failure.format }
        self.format = format
        let ring = PocketSoundRing(capacity: Int(rate) / 2, latency: Int(rate / 20))
        self.ring = ring
        let source = AVAudioSourceNode(format: format) { _, _, frames, list -> OSStatus in
            ring.read(into: UnsafeMutableAudioBufferListPointer(list), frames: Int(frames))
            return noErr
        }
        output.attach(source)
        output.connect(source, to: output.mainMixerNode, format: format)
        output.connect(output.mainMixerNode, to: output.outputNode, format: format)
        try output.start()

        let input = capture.inputNode
        guard let inUnit = input.audioUnit, Self.setDevice(mic, on: inUnit) == noErr else {
            output.stop()
            throw Failure.device
        }
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inFormat, to: format) else {
            output.stop()
            throw Failure.format
        }
        // Mono microphones come out on both sides.
        if inFormat.channelCount == 1 { converter.channelMap = [0, 0] }
        input.installTap(onBus: 0, bufferSize: 512, format: inFormat) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / inFormat.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            ring.write(out)
        }
        do {
            try capture.start()
        } catch {
            input.removeTap(onBus: 0)
            output.stop()
            throw error
        }
    }

    /// A sound into BlackHole, from `time` seconds in.
    func play(_ url: URL, volume: Float, from time: TimeInterval = 0) -> AVAudioPlayerNode? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let node = AVAudioPlayerNode()
        output.attach(node)
        output.connect(node, to: output.mainMixerNode, format: file.processingFormat)
        node.volume = volume
        let start = AVAudioFramePosition(time * file.processingFormat.sampleRate)
        guard start < file.length else { output.detach(node); return nil }
        let id = ObjectIdentifier(node)
        node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.release(id) }
        }
        nodes[id] = node
        node.play()
        return node
    }

    func stop(_ node: AVAudioPlayerNode) {
        node.stop()
        release(ObjectIdentifier(node))
    }

    private func release(_ id: ObjectIdentifier) {
        guard let node = nodes.removeValue(forKey: id) else { return }
        output.detach(node)
    }

    func shutdown() {
        capture.inputNode.removeTap(onBus: 0)
        capture.stop()
        for node in nodes.values { node.stop(); output.detach(node) }
        nodes = [:]
        output.stop()
    }

    private static func setDevice(_ device: AudioObjectID, on unit: AudioUnit) -> OSStatus {
        var device = device
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &device, UInt32(MemoryLayout<AudioObjectID>.size))
    }
}

/// The microphone between the two engines: stereo, a fraction of a second
/// at most. When the clocks drift and it fills, the oldest goes, so the
/// voice never lags behind.
final class PocketSoundRing: @unchecked Sendable {
    private var left: [Float]
    private var right: [Float]
    private var readIndex = 0
    private var count = 0
    private let latency: Int
    private let lock = NSLock()

    init(capacity: Int, latency: Int) {
        left = Array(repeating: 0, count: max(1024, capacity))
        right = left
        self.latency = latency
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData, buffer.format.channelCount >= 2 else { return }
        let frames = Int(buffer.frameLength)
        lock.lock(); defer { lock.unlock() }
        let size = left.count
        for frame in 0..<frames {
            let index = (readIndex + count) % size
            left[index] = data[0][frame]
            right[index] = data[1][frame]
            if count < size { count += 1 } else { readIndex = (readIndex + 1) % size }
        }
        // Behind by more than the latency allows: skip ahead.
        if count > latency * 2 {
            let drop = count - latency
            readIndex = (readIndex + drop) % size
            count -= drop
        }
    }

    func read(into list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard list.count >= 2, let l = list[0].mData?.assumingMemoryBound(to: Float.self),
              let r = list[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        lock.lock(); defer { lock.unlock() }
        let size = left.count
        let available = min(frames, count)
        for frame in 0..<available {
            let index = (readIndex + frame) % size
            l[frame] = left[index]
            r[frame] = right[index]
        }
        for frame in available..<frames { l[frame] = 0; r[frame] = 0 }
        readIndex = (readIndex + available) % size
        count -= available
    }
}

// MARK: - Devices

enum PocketAudioDevices {
    static func all() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func string(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func name(_ device: AudioObjectID) -> String? { string(device, kAudioObjectPropertyName) }
    static func uid(_ device: AudioObjectID) -> String? { string(device, kAudioDevicePropertyDeviceUID) }

    static func hasStreams(_ device: AudioObjectID, input: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    static func transport(_ device: AudioObjectID) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return value
    }

    /// BlackHole with both sides (2ch first, the one made for this).
    static func blackHole() -> AudioObjectID? {
        let found = all().filter {
            (uid($0) ?? "").localizedCaseInsensitiveContains("BlackHole") && hasStreams($0, input: true) && hasStreams($0, input: false)
        }
        return found.first { (name($0) ?? "").contains("2ch") } ?? found.first
    }

    /// BlackHole's driver is on disk though Core Audio hasn't loaded it:
    /// installed since coreaudiod last started, which a restart fixes.
    static var blackHoleInstalled: Bool {
        let folder = "/Library/Audio/Plug-Ins/HAL"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.contains { $0.hasPrefix("BlackHole") && $0.hasSuffix(".driver") }
    }

    static func device(uid wanted: String) -> AudioObjectID? {
        all().first { uid($0) == wanted && hasStreams($0, input: true) }
    }

    static func builtInInput() -> AudioObjectID? {
        all().first { transport($0) == kAudioDeviceTransportTypeBuiltIn && hasStreams($0, input: true) }
    }

    static func defaultInput() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    static func setDefaultInput(_ device: AudioObjectID) -> OSStatus {
        var device = device
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                          UInt32(MemoryLayout<AudioObjectID>.size), &device)
    }
}
