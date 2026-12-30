// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import PocketKit
@preconcurrency import Speech
import UIKit

/// The microphone, kept as a file and read by iOS's own dictation, both on
/// this iPhone. The file is plain sound while it records, so a meeting cut
/// off half-way (a flat battery) can still be opened.
@MainActor
final class MeetingRecorder {
    enum Trouble: Error { case microphone }

    /// Lines iOS has settled on, and the words it's still weighing.
    var heard: (([PocketMeeting.Line]) -> Void)?
    var hearing: ((String) -> Void)?
    /// How loud it is now, about twelve times a second, and the seconds kept so far.
    var level: ((Float, Double) -> Void)?
    /// A call or another app took the microphone, or gave it back.
    var paused: ((Bool) -> Void)?

    private var engine: AVAudioEngine?
    private var tape: Tape?
    private var ear: Ear?
    private var watching: [NSObjectProtocol] = []

    /// Starts keeping sound. `listen`: also write down what's said.
    func start(to url: URL, language: String, listen: Bool) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Trouble.microphone }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        // What dictation wants to hear; without it, speech is clear enough at this.
        var format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        if listen, let ear = await Ear.make(language: language) {
            format = ear.format
            self.ear = ear
            ear.listen(heard: { [weak self] lines in self?.heard?(lines) }, hearing: { [weak self] text in self?.hearing?(text) })
        }
        let tape = try Tape(url: url, format: format, ear: ear?.feed) { [weak self] level, seconds in
            Task { @MainActor in self?.level?(level, seconds) }
        }
        self.tape = tape
        let engine = AVAudioEngine()
        self.engine = engine
        Self.tap(engine.inputNode, into: tape)
        engine.prepare()
        try engine.start()
        watch(engine)
    }

    /// Stops, once the last words are written down. The seconds it kept.
    func stop() async -> Double {
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        if let engine { engine.stop(); engine.inputNode.removeTap(onBus: 0) }
        engine = nil
        let seconds = tape?.close() ?? 0
        tape = nil
        await ear?.finish()
        ear = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return seconds
    }

    /// A call pauses it; hanging up, plugging something in or coming back to Pocket goes on.
    private func watch(_ engine: AVAudioEngine) {
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
                MainActor.assumeIsolated { if began { self?.paused?(true) } else { self?.again() } }
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.again() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.engine?.isRunning == false { self?.again() } }
            }
        ]
    }

    private func again() {
        guard let engine, let tape else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
        // The microphone may have changed, and with it what it sends.
        guard engine.inputNode.outputFormat(forBus: 0).sampleRate > 0 else { paused?(true); return }
        Self.tap(engine.inputNode, into: tape)
        engine.prepare()
        do { try engine.start(); paused?(false) } catch { paused?(true) }
    }

    private nonisolated static func tap(_ input: AVAudioInputNode, into tape: Tape) {
        input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { buffer, _ in tape.take(buffer) }
    }

    // MARK: Afterwards

    /// The words of a recording made without them (iOS hadn't fetched the
    /// language yet, or Pocket was closed).
    static func read(_ url: URL, language: String) async -> [PocketMeeting.Line]? {
        guard let ear = await Ear.make(language: language), let file = try? AVAudioFile(forReading: url) else { return nil }
        var lines: [PocketMeeting.Line] = []
        ear.listen(heard: { lines += $0 }, hearing: { _ in })
        await ear.read(file)
        return lines
    }

    /// The plain sound made small, for keeping. False leaves the first file be.
    nonisolated static func pack(_ from: URL, into to: URL) async -> Bool {
        guard let source = try? AVAudioFile(forReading: from, commonFormat: .pcmFormatInt16, interleaved: true), source.length > 0,
              let room = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 65_536) else { return false }
        do {
            let small = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: source.processingFormat.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000],
                                        commonFormat: .pcmFormatInt16, interleaved: true)
            while source.framePosition < source.length {
                try source.read(into: room)
                guard room.frameLength > 0 else { break }
                try small.write(from: room)
            }
            small.close()
        } catch { try? FileManager.default.removeItem(at: to); return false }
        // Only when all of it came through.
        guard let check = try? AVAudioFile(forReading: to), Double(check.length) / check.fileFormat.sampleRate > Double(source.length) / source.fileFormat.sampleRate - 1 else {
            try? FileManager.default.removeItem(at: to)
            return false
        }
        return true
    }

    /// Whether iOS can write this language down on the iPhone, and has it already.
    enum Language: Sendable { case ready, toFetch, never }

    static func language(_ language: String) async -> Language {
        guard let module = await Ear.module(language) else { return .never }
        switch await AssetInventory.status(forModules: [module]) {
        case .installed: return .ready
        case .unsupported: return .never
        default: return .toFetch
        }
    }

    /// Has iOS fetch the language, once. True when it's there.
    static func fetch(_ language: String, progress: @escaping @MainActor (Double) -> Void) async -> Bool {
        guard let module = await Ear.module(language) else { return false }
        do {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return true }
            let done = request.progress
            let ticking = Task { @MainActor in while !Task.isCancelled { progress(done.fractionCompleted); try? await Task.sleep(for: .milliseconds(200)) } }
            defer { ticking.cancel() }
            try await request.downloadAndInstall()
            return true
        } catch { return false }
    }
}

/// The file being written, off the main thread: whatever the microphone
/// sends, turned into one format, kept, and passed on to dictation.
private final class Tape: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private let format: AVAudioFormat
    private let ear: AsyncStream<AnalyzerInput>.Continuation?
    private let level: @Sendable (Float, Double) -> Void
    private var converter: AVAudioConverter?
    private var frames: AVAudioFramePosition = 0

    init(url: URL, format: AVAudioFormat, ear: AsyncStream<AnalyzerInput>.Continuation?, level: @escaping @Sendable (Float, Double) -> Void) throws {
        self.format = format; self.ear = ear; self.level = level
        file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let file, buffer.frameLength > 0 else { return }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format); converter?.primeMethod = .none }
        let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let next = buffer
        var problem: NSError?
        converter.convert(to: out, error: &problem) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return next
        }
        guard problem == nil, out.frameLength > 0, (try? file.write(from: out)) != nil else { return }
        frames += AVAudioFramePosition(out.frameLength)
        ear?.yield(AnalyzerInput(buffer: out))
        level(Self.loudness(buffer), Double(frames) / format.sampleRate)
    }

    func close() -> Double {
        lock.lock(); defer { lock.unlock() }
        file?.close()
        file = nil
        ear?.finish()
        return Double(frames) / format.sampleRate
    }

    /// 0 in a quiet room, 1 close to the microphone.
    private static func loudness(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let decibels = 20 * log10(max(sqrt(sum / Float(buffer.frameLength)), 0.000_01))
        return min(1, max(0, (decibels + 52) / 40))
    }
}

/// iOS's dictation, on this iPhone only: nothing it hears is sent anywhere.
@MainActor
private final class Ear {
    let format: AVAudioFormat
    let feed: AsyncStream<AnalyzerInput>.Continuation
    private let stream: AsyncStream<AnalyzerInput>
    private let module: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private var results: Task<Void, Never>?

    static func module(_ language: String) async -> DictationTranscriber? {
        let wanted = Locale(identifier: language == "en" ? "en_US" : "id_ID")
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else { return nil }
        // Every app says which languages it holds on to; another it held is let go when there's no room.
        let held = await AssetInventory.reservedLocales
        if !held.contains(where: { $0.identifier == locale.identifier }) {
            if held.count >= AssetInventory.maximumReservedLocales, let other = held.first { await AssetInventory.release(reservedLocale: other) }
            _ = try? await AssetInventory.reserve(locale: locale)
        }
        return DictationTranscriber(locale: locale, contentHints: [.farField], transcriptionOptions: [.punctuation],
                                    reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
    }

    static func make(language: String) async -> Ear? {
        guard let module = await module(language), await AssetInventory.status(forModules: [module]) == .installed,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { return nil }
        return Ear(module: module, format: format)
    }

    private init(module: DictationTranscriber, format: AVAudioFormat) {
        self.module = module; self.format = format
        analyzer = SpeechAnalyzer(modules: [module])
        (stream, feed) = AsyncStream.makeStream()
    }

    func listen(heard: @escaping @MainActor ([PocketMeeting.Line]) -> Void, hearing: @escaping @MainActor (String) -> Void) {
        let module = module
        results = Task { @MainActor in
            do {
                for try await result in module.results {
                    guard result.isFinal else { hearing(String(result.text.characters)); continue }
                    let start = result.range.start.seconds
                    let words = result.text.runs.map { run in
                        PocketMeeting.Line(at: run.audioTimeRange?.start.seconds ?? start, text: String(result.text[run.range].characters))
                    }
                    hearing("")
                    heard(PocketMeetingFormat.lines(words))
                }
            } catch {}
        }
        let analyzer = analyzer, stream = stream
        Task { try? await analyzer.start(inputSequence: stream) }
    }

    func finish() async {
        feed.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await results?.value
    }

    func read(_ file: AVAudioFile) async {
        feed.finish()
        if let last = try? await analyzer.analyzeSequence(from: file) { try? await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
        await results?.value
    }
}
