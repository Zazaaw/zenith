// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreMotion
import Foundation
import PocketKit

// MARK: - The Mac's sound

/// Plays the Mac's sound as it arrives over the local link: 16-bit PCM
/// turned into float buffers on a player node. It runs on the link's queue,
/// not the main thread, so the sound is never held up by the interface.
/// When more than a quarter second waits to play, new pieces are dropped
/// until it catches up, so the sound stays with the picture.
final class RemoteSound: @unchecked Sendable {
    /// Waiting longer than this, a new piece is dropped.
    static let mostQueued = 0.25

    private let lock = NSLock()
    // Guarded by `lock`.
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var format: AVAudioFormat?
    private var queuedFrames = 0
    private var stopped = true

    /// On the link's queue.
    func play(_ packet: PocketAudioPacket) {
        guard packet.frames > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if stopped { stopped = false }
        guard let player = ready(rate: Double(packet.sampleRate), channels: packet.channels), let format else { return }
        guard Double(queuedFrames) / format.sampleRate < Self.mostQueued else { return }
        guard let buffer = Self.buffer(packet, format: format) else { return }
        queuedFrames += Int(buffer.frameLength)
        let frames = Int(buffer.frameLength)
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.queuedFrames = max(0, self.queuedFrames - frames)
            self.lock.unlock()
        }
        if !player.isPlaying { player.play() }
    }

    /// The stream stopped, or its sound was turned off.
    func stop() {
        lock.lock()
        let engine = self.engine
        self.engine = nil
        player = nil
        format = nil
        queuedFrames = 0
        let wasPlaying = !stopped
        stopped = true
        lock.unlock()
        engine?.stop()
        if wasPlaying, engine != nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// The engine running for this rate and these channels, started (or
    /// started again after dictation or a call took the audio session).
    /// Under `lock`.
    private func ready(rate: Double, channels: Int) -> AVAudioPlayerNode? {
        if let engine, let player, let format, engine.isRunning,
           format.sampleRate == rate, Int(format.channelCount) == channels { return player }
        engine?.stop()
        guard let next = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)) else { return nil }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            return nil
        }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: next)
        do {
            try engine.start()
        } catch {
            return nil
        }
        self.engine = engine
        self.player = player
        format = next
        queuedFrames = 0
        return player
    }

    private static func buffer(_ packet: PocketAudioPacket, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = packet.frames, channels = packet.channels
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        packet.samples.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for frame in 0..<frames {
                for channel in 0..<channels {
                    out[channel][frame] = Float(Int16(littleEndian: samples[frame * channels + channel])) / 32768
                }
            }
        }
        return buffer
    }
}

// MARK: - Air mouse

/// The phone as an air mouse while a finger holds the button: turning it
/// left or right (around the line gravity draws, however it's held) moves
/// the pointer across, tipping its top edge up or down moves it up or down.
@MainActor
final class RemoteAirMouse {
    /// Mac points per radian turned, before the pointer speed.
    static let pointsPerRadian = 700.0
    /// Below this (radians a second) the hand is only trembling.
    static let still = 0.03

    private let motion = CMMotionManager()
    private var last: TimeInterval?

    var isRunning: Bool { motion.isDeviceMotionActive }

    func start(speed: Double, move: @escaping @MainActor (Double, Double) -> Void) {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 120
        last = nil
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                let time = data.timestamp
                defer { self.last = time }
                guard let last = self.last else { return }
                let dt = min(max(time - last, 0), 0.05)
                let rate = data.rotationRate, gravity = data.gravity
                // Around the vertical (gravity points down): left turns are positive.
                let yaw = -(rate.x * gravity.x + rate.y * gravity.y + rate.z * gravity.z)
                let pitch = rate.x
                let scale = Self.pointsPerRadian * speed * dt
                let dx = abs(yaw) < Self.still ? 0 : -yaw * scale
                let dy = abs(pitch) < Self.still ? 0 : -pitch * scale
                if dx != 0 || dy != 0 { move(dx, dy) }
            }
        }
    }

    func stop() {
        guard motion.isDeviceMotionActive else { return }
        motion.stopDeviceMotionUpdates()
        last = nil
    }
}
