// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

@preconcurrency import AVFoundation
import CoreImage
import CoreMotion
import ImageIO
import Observation
import Photos
import PocketKit
import simd
import UIKit

/// Pocket Camera: the looks (its own and Lightroom's), the one in use,
/// grain, date stamp and frame, RAW, and shooting: every shot is developed
/// on the phone and sent to the Mac (Pictures › Pocket Camera), and kept in
/// Photos too unless that's turned off.
@MainActor
@Observable
final class CameraModel {
    static let shared = CameraModel()

    enum Status: Equatable { case idle, starting, running, denied, unavailable }

    let engine = CameraEngine()
    private(set) var status = Status.idle
    private(set) var zooms: [CGFloat] = [1]
    private(set) var factors: [CGFloat] = [1]
    private(set) var zoom: CGFloat = 1
    private(set) var rawAvailable = false
    private(set) var flashAvailable = false
    private(set) var macroAvailable = false
    private(set) var frontAvailable = false
    /// Pro: the controls shown, what can be set by hand here, and what is.
    private(set) var pro: Bool
    private(set) var isoRange: ClosedRange<Float>?
    private(set) var shutterRange: ClosedRange<Double>?
    private(set) var manualFocusAvailable = false
    private(set) var manualWhiteAvailable = false
    private(set) var manual = CameraEngine.Manual()
    var flash = false

    enum Mode: String, CaseIterable { case portrait, photo }
    private(set) var mode: Mode
    /// Portrait's f-number, 1.4 (most blur) … 16.
    private(set) var aperture: Double
    private(set) var aspect: Darkroom.Aspect
    /// Seconds before the shot (0, 3, 10), and the count while it runs.
    private(set) var timer: Int
    private(set) var countdown: Int?
    private(set) var macro = false
    private(set) var front = false
    /// How strongly each look is laid on (0…2), by look id; 1 when not set.
    private(set) var strengths: [String: Double]
    /// The live histogram (brightness, 64 steps, the tallest 1), while it's on.
    private(set) var showHistogram: Bool
    private(set) var histogram: [Float] = []
    private var histogramTask: Task<Void, Never>?

    /// ✦: hold still for a count, GPT finds the best picture in the view,
    /// and it stays on the viewfinder as a box pinned to the scene.
    enum Framing: Equatable {
        case holding(Int)
        case asking
        case found(PocketAnswer)
        case failed(String)
    }
    private(set) var framing: Framing?
    /// The box on the viewfinder now (view space); nil while it's behind the phone.
    private(set) var guide: CGRect?
    /// Lined up: the box is the viewfinder.
    private(set) var ready = false
    @ObservationIgnored private var pin: PocketFraming.Pin?
    @ObservationIgnored private var framingTask: Task<Void, Never>?
    @ObservationIgnored private let motion = CMMotionManager()
    /// The phone's turn, device to world, and which way Core Motion's matrix goes.
    @ObservationIgnored private var attitude: simd_double3x3?
    @ObservationIgnored private var attitudeIsTransposed: Bool?
    @ObservationIgnored private var attitudeGuess = false
    /// When the guide last zoomed, and whether a zoom chip was tapped since (then it leaves zoom alone).
    @ObservationIgnored private var autoZoomed: Date?
    @ObservationIgnored private var zoomByHand = false
    /// Counts shots as they land in the gallery (the thumbnail flies in), and the last one's name for the Mac.
    private(set) var shotCount = 0
    private(set) var landing: String?
    private var countdownTask: Task<Void, Never>?

    private(set) var looks: [PocketCameraLook]
    private(set) var lookID: String
    private(set) var extras: Darkroom.Extras
    private(set) var raw: Bool
    private(set) var keepInPhotos: Bool
    /// The grid of thirds and the level over the viewfinder.
    private(set) var grid: Bool
    /// Brighter or darker than the camera would pick, in stops (−2…2).
    private(set) var bias: Float = 0
    /// Where focus was last put, 0…1 across the upright picture, and a count that moves each time.
    private(set) var focusPoint: CGPoint?
    private(set) var focusCount = 0
    private(set) var lastShot: UIImage?
    /// Shots on their way through the darkroom.
    private(set) var developing = 0
    /// The shutter's blink.
    private(set) var blink = 0

    /// What the Mac offers: its Lightroom presets (read) and the shots folder.
    private(set) var macLooks: [PocketCameraLook]?
    private(set) var shotsFolder: String?
    private(set) var askingMac = false

    private let defaults = UserDefaults.standard
    private var sceneWatch: (any NSObjectProtocol)?

    private init() {
        let saved = Self.loadImported()
        imported = saved
        looks = Self.ordered(PocketCameraLook.builtIn + saved, by: defaults.stringArray(forKey: Keys.order) ?? [])
        grid = defaults.bool(forKey: Keys.grid)
        mode = Mode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .photo
        aperture = defaults.object(forKey: Keys.aperture) as? Double ?? 2.8
        aspect = Darkroom.Aspect(rawValue: defaults.string(forKey: Keys.aspect) ?? "") ?? .standard
        timer = defaults.integer(forKey: Keys.timer)
        strengths = defaults.dictionary(forKey: Keys.strengths) as? [String: Double] ?? [:]
        showHistogram = defaults.bool(forKey: Keys.histogram)
        pro = defaults.bool(forKey: Keys.pro)
        lookID = defaults.string(forKey: Keys.look) ?? PocketCameraLook.natural.id
        extras = Darkroom.Extras(grain: defaults.object(forKey: Keys.grain) as? Bool ?? true,
                                 date: defaults.bool(forKey: Keys.date), frame: defaults.bool(forKey: Keys.frame),
                                 info: defaults.bool(forKey: Keys.info), leak: defaults.bool(forKey: Keys.leak),
                                 dust: defaults.bool(forKey: Keys.dust))
        raw = defaults.bool(forKey: Keys.raw)
        keepInPhotos = defaults.object(forKey: Keys.photos) as? Bool ?? true
        if !looks.contains(where: { $0.id == lookID }) { lookID = PocketCameraLook.natural.id }
    }

    private var imported: [PocketCameraLook]

    private enum Keys {
        static let look = "camera.look", grain = "camera.grain", date = "camera.date", frame = "camera.frame"
        static let raw = "camera.raw", photos = "camera.photos", grid = "camera.grid", order = "camera.order"
        static let mode = "camera.mode", aperture = "camera.aperture", aspect = "camera.aspect", timer = "camera.timer"
        static let strengths = "camera.strengths", histogram = "camera.histogram", info = "camera.info", pro = "camera.pro"
        static let leak = "camera.leak", dust = "camera.dust"
    }

    var look: PocketCameraLook { looks.first { $0.id == lookID } ?? .natural }

    // MARK: Running

    func start() {
        guard status != .running, status != .starting else { return }
        status = .starting
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        // The first look in the strip is the one the camera opens with.
        if let first = looks.first, first.id != lookID {
            lookID = first.id
            defaults.set(first.id, forKey: Keys.look)
        }
        bias = 0
        focusPoint = nil
        engine.findPeople(mode == .portrait)
        if showHistogram { watchHistogram() }
        if let last = ShotLibrary.shared.shots.first { lastShot = ShotLibrary.shared.thumbnail(last) }
        engine.start { result in
            Task { @MainActor in CameraModel.shared.started(result) }
        }
        if sceneWatch == nil {
            sceneWatch = NotificationCenter.default.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification,
                                                                object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { CameraModel.shared.sceneChanged() }
            }
        }
    }

    func stop() {
        histogramTask?.cancel()
        histogramTask = nil
        endFraming()
        cancelCountdown()
        macro = false
        if let sceneWatch { NotificationCenter.default.removeObserver(sceneWatch) }
        sceneWatch = nil
        engine.stop()
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        if status == .running || status == .starting { status = .idle }
    }

    private func started(_ result: Result<CameraEngine.Setup, CameraEngine.Failure>) {
        switch result {
        case .success(let setup):
            apply(setup)
            status = .running
            // Pro holds a lens of its own.
            if pro { holdLens() }
        case .failure(.denied): status = .denied
        case .failure(.noCamera): status = .unavailable
        }
    }

    /// `keepZoom`: Pro changed lens, so the chip it's on stays and what's held by hand stays held.
    private func apply(_ setup: CameraEngine.Setup, keepZoom: Bool = false) {
        zooms = setup.zooms
        factors = setup.factors
        if !keepZoom || !setup.zooms.contains(zoom) { zoom = setup.zooms.contains(1) ? 1 : setup.zooms.first ?? 1 }
        rawAvailable = setup.raw
        flashAvailable = setup.flash
        macroAvailable = setup.macro
        frontAvailable = setup.front
        isoRange = setup.iso
        shutterRange = setup.shutter
        manualFocusAvailable = setup.manualFocus
        manualWhiteAvailable = setup.manualWhite
        if keepZoom {
            // The new lens's ranges: what's held is clamped to them.
            if manual.iso != nil && isoRange == nil { manual.iso = nil }
            if manual.shutter != nil && shutterRange == nil { manual.shutter = nil }
            if manual.kelvin != nil && !manualWhiteAvailable { manual.kelvin = nil }
            if manual.lens != nil && !manualFocusAvailable { manual.lens = nil }
            if manual != CameraEngine.Manual() { engine.manual(manual) }
        } else {
            // A new camera starts on automatic.
            manual = CameraEngine.Manual()
        }
        if !rawAvailable { raw = false }
    }

    /// Pro: the back camera's lens for the chip in use, held, so exposure,
    /// focus and white balance can be set by hand.
    private func holdLens() {
        let chip = zooms.lastIndex { $0 <= zoom + 0.01 } ?? zooms.firstIndex(of: 1) ?? 0
        engine.hold(lens: chip) { setup in
            Task { @MainActor in
                guard let setup else { return }
                CameraModel.shared.apply(setup, keepZoom: true)
            }
        }
    }

    func setZoom(_ value: CGFloat) {
        guard zooms.contains(value) else { return }
        if macro { setMacro(false) }
        zoom = value
        if framing != nil { zoomByHand = true }
        Haptics.select()
        // Pro changes lens; otherwise the camera zooms (and picks its lens).
        if pro { return holdLens() }
        guard let index = zooms.firstIndex(of: value) else { return }
        engine.zoom(to: factors[index])
    }

    /// Back camera ⇄ front.
    func flip() {
        guard status == .running, frontAvailable else { return }
        Haptics.press()
        macro = false
        focusPoint = nil
        bias = 0
        endFraming()
        engine.flip { setup in
            Task { @MainActor in
                guard let setup else { return }
                CameraModel.shared.front.toggle()
                CameraModel.shared.apply(setup)
                if CameraModel.shared.pro { CameraModel.shared.holdLens() }
            }
        }
    }

    func setMacro(_ on: Bool) {
        guard macroAvailable else { return }
        macro = on
        let one = factors[zooms.firstIndex(of: 1) ?? 0]
        if on { zoom = 1 }
        engine.macro(on, oneTimes: one)
        Haptics.select()
    }

    func setMode(_ next: Mode) {
        guard next != mode else { return }
        mode = next
        defaults.set(next.rawValue, forKey: Keys.mode)
        engine.findPeople(next == .portrait)
        Haptics.select()
    }

    func setAperture(_ value: Double) {
        let stops: [Double] = [1.4, 2, 2.8, 4, 5.6, 8, 11, 16]
        let nearest = stops.min { abs($0 - value) < abs($1 - value) } ?? 2.8
        guard nearest != aperture else { return }
        aperture = nearest
        defaults.set(nearest, forKey: Keys.aperture)
        Haptics.select()
    }

    func setAspect(_ next: Darkroom.Aspect) {
        aspect = next
        defaults.set(next.rawValue, forKey: Keys.aspect)
        focusPoint = nil
        // GPT framed the old shape.
        endFraming()
        Haptics.select()
    }

    /// How strongly the look in use is laid on.
    var strength: Double { strengths[lookID] ?? 1 }

    func setStrength(_ value: Double) {
        let stepped = (min(2, max(0, value)) * 20).rounded() / 20
        guard stepped != strength else { return }
        if stepped == 1 || stepped == 0 || stepped == 2 { Haptics.select() }
        strengths[lookID] = stepped == 1 ? nil : stepped
        defaults.set(strengths, forKey: Keys.strengths)
    }

    func setHistogram(_ on: Bool) {
        showHistogram = on
        defaults.set(on, forKey: Keys.histogram)
        if on { watchHistogram() } else { histogramTask?.cancel(); histogramTask = nil; histogram = [] }
        Haptics.select()
    }

    /// Four times a second, how bright the picture is, step by step.
    private func watchHistogram() {
        histogramTask?.cancel()
        histogramTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, let frame = self.engine.frame else { continue }
                let look = self.look, strength = self.strength
                let bins = await Task.detached(priority: .utility) {
                    Darkroom.shared.histogram(frame, look: look, strength: strength)
                }.value
                if !Task.isCancelled { self.histogram = bins }
            }
        }
    }

    func setPro(_ on: Bool) {
        pro = on
        defaults.set(on, forKey: Keys.pro)
        if !on, manual != CameraEngine.Manual() {
            manual = CameraEngine.Manual()
            engine.manual(manual)
        }
        Haptics.select()
        guard status == .running else { return }
        if macro { setMacro(false) }
        if on {
            holdLens()
        } else {
            // The camera chooses its lens again, at the chip it was on.
            let chip = zoom
            engine.hold(lens: nil) { setup in
                Task { @MainActor in
                    guard let setup else { return }
                    let camera = CameraModel.shared
                    camera.apply(setup)
                    let index = camera.zooms.firstIndex(of: chip) ?? camera.zooms.firstIndex(of: 1) ?? 0
                    camera.zoom = camera.zooms[index]
                    camera.engine.zoom(to: camera.factors[index])
                }
            }
        }
    }

    /// Changes one Pro setting (nil gives it back to the camera).
    func setManual(_ change: (inout CameraEngine.Manual) -> Void) {
        var next = manual
        change(&next)
        guard next != manual else { return }
        manual = next
        engine.manual(next)
    }

    func setTimer(_ seconds: Int) {
        timer = seconds
        defaults.set(seconds, forKey: Keys.timer)
        Haptics.select()
    }

    // MARK: Focus and exposure

    /// Focus and exposure on what was tapped; the bias starts again from 0.
    func focus(at point: CGPoint) {
        guard status == .running else { return }
        focusPoint = point
        focusCount += 1
        bias = 0
        // From the shown shape back to the whole (3:4) frame it's cut from.
        let shown = aspect.upright, whole: CGFloat = 3 / 4
        var frame = point
        if shown > whole { frame.y = 0.5 + (point.y - 0.5) * whole / shown } else { frame.x = 0.5 + (point.x - 0.5) * shown / whole }
        engine.focus(at: frame)
        // What Pro holds by hand stays held.
        if manual != CameraEngine.Manual() { engine.manual(manual) }
        Haptics.select()
    }

    /// The bias, as the finger slides up (brighter) or down.
    func setBias(_ stops: Float) {
        let value = (min(2, max(-2, stops)) * 10).rounded() / 10
        guard value != bias else { return }
        if value == 0 || abs(value) == 2 { Haptics.select() }
        bias = value
        engine.bias(value)
    }

    /// The scene moved on from what was tapped: the whole picture again.
    private func sceneChanged() {
        guard focusPoint != nil else { return }
        focusPoint = nil
        engine.refocus()
        engine.bias(bias)
    }

    func setGrid(_ on: Bool) {
        grid = on
        defaults.set(on, forKey: Keys.grid)
        Haptics.select()
    }

    // MARK: Choosing

    func choose(_ look: PocketCameraLook) {
        guard look.id != lookID else { return }
        lookID = look.id
        defaults.set(look.id, forKey: Keys.look)
        Haptics.select()
    }

    /// `id` moved to sit where `target` is (the strip, dragged); the first is the one the camera opens with.
    func move(_ id: String, to target: String) {
        guard id != target, let from = looks.firstIndex(where: { $0.id == id }),
              let to = looks.firstIndex(where: { $0.id == target }) else { return }
        let look = looks.remove(at: from)
        looks.insert(look, at: to)
        defaults.set(looks.map(\.id), forKey: Keys.order)
        Haptics.select()
    }

    private static func ordered(_ looks: [PocketCameraLook], by order: [String]) -> [PocketCameraLook] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return looks.enumerated().sorted { a, b in
            let ra = rank[a.element.id] ?? order.count + a.offset, rb = rank[b.element.id] ?? order.count + b.offset
            return ra < rb
        }.map(\.element)
    }

    /// The next or previous look, for a swipe across the preview.
    func step(_ by: Int) {
        guard let index = looks.firstIndex(where: { $0.id == lookID }) else { return }
        let next = index + by
        guard looks.indices.contains(next) else { return }
        choose(looks[next])
    }

    func setExtras(_ change: (inout Darkroom.Extras) -> Void) {
        change(&extras)
        defaults.set(extras.grain, forKey: Keys.grain)
        defaults.set(extras.date, forKey: Keys.date)
        defaults.set(extras.frame, forKey: Keys.frame)
        defaults.set(extras.info, forKey: Keys.info)
        defaults.set(extras.leak, forKey: Keys.leak)
        defaults.set(extras.dust, forKey: Keys.dust)
        Haptics.select()
    }

    func setRaw(_ on: Bool) {
        raw = on && rawAvailable
        defaults.set(raw, forKey: Keys.raw)
    }

    func setKeepInPhotos(_ on: Bool) {
        keepInPhotos = on
        defaults.set(on, forKey: Keys.photos)
    }

    // MARK: Asking GPT

    /// GPT waits on the Mac and then on OpenAI, so this waits longer than Files.
    static let gptTimeout: TimeInterval = 60

    /// ✦ (again: stop, or look afresh). A count to hold still, then the view
    /// goes to GPT through the Mac; its best picture comes back as a box,
    /// pinned to where the phone pointed when the frame went out.
    func frame(_ model: PocketModel) {
        if case .holding = framing { return endFraming() }
        if framing == .asking { return endFraming() }
        guard status == .running else { return }
        endFraming()
        watchMotion()
        Haptics.select()
        framingTask = Task { [weak self] in
            for left in [3, 2, 1] {
                self?.framing = .holding(left)
                Haptics.select()
                try? await Task.sleep(for: .milliseconds(550))
                if Task.isCancelled { return }
            }
            await self?.ask(model)
        }
    }

    private func ask(_ model: PocketModel) async {
        // Core Motion's matrix one way or the other: settled now, before anything is pinned to it.
        if attitudeIsTransposed == nil { attitudeIsTransposed = attitudeGuess }
        guard let frame = engine.frame, let lens = engine.lens, let turned = attitude else {
            framing = .failed("Pocket couldn't read the camera. Try again.")
            return
        }
        let attitudeThen = attitudeIsTransposed == true ? turned.transpose : turned
        framing = .asking
        let names = looks.map(\.name)
        let shape = aspect.upright
        // What the viewfinder shows, so GPT's box is in the view's space.
        let view = frame.cropped(to: PocketFraming.visible(frame: frame.extent.size, aspect: shape)
            .offsetBy(dx: frame.extent.minX, dy: frame.extent.minY))
        let jpeg = await Task.detached(priority: .userInitiated) { Self.askable(view) }.value
        guard !Task.isCancelled else { return }
        guard let jpeg else { framing = .failed("Pocket couldn't read the frame."); return }
        let body = await FilesStore.shared.ask(.ask(PocketAsk(kind: .shot, jpeg: jpeg, looks: names, aspect: Double(shape))),
                                               model: model, timeout: Self.gptTimeout)
        guard !Task.isCancelled, framing == .asking else { return }
        switch body {
        case .answer(let answer)?:
            let box = PocketFraming.shaped(answer.crop?.rect ?? CGRect(x: 0, y: 0, width: 1, height: 1), aspect: shape)
            guard shape == aspect.upright,
                  let pinned = PocketFraming.pin(box, aspect: shape, lens: lens, attitude: attitudeThen) else {
                framing = .failed(PocketPresentation.noAnswer)
                return
            }
            pin = pinned
            zoomByHand = false
            autoZoomed = nil
            ready = false
            framing = .found(answer)
            Haptics.success()
            updateGuide()
        case .failed(let line)?:
            framing = .failed(line)
        default:
            framing = .failed(FilesStore.shared.problem ?? PocketPresentation.noAnswer)
        }
    }

    /// Takes the look and exposure GPT picked; the box stays.
    func useSuggestion() {
        guard case .found(var answer) = framing else { return }
        if let name = answer.look, let look = looks.first(where: { $0.name == name }) { choose(look) }
        if let stops = answer.exposure { setBias(Float(stops)) }
        answer.look = nil
        answer.exposure = nil
        framing = .found(answer)
    }

    /// Closes the framing: no box, no count, no motion.
    func endFraming() {
        framingTask?.cancel()
        framingTask = nil
        framing = nil
        pin = nil
        guide = nil
        ready = false
        autoZoomed = nil
        zoomByHand = false
        motion.stopDeviceMotionUpdates()
        attitude = nil
    }

    // MARK: The box, pinned

    /// Sixty times a second while framing, which way the phone points.
    private func watchMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { data, _ in
            guard let data else { return }
            MainActor.assumeIsolated { CameraModel.shared.moved(data) }
        }
    }

    private func moved(_ data: CMDeviceMotion) {
        let m = data.attitude.rotationMatrix
        let matrix = simd_double3x3(rows: [SIMD3(m.m11, m.m12, m.m13), SIMD3(m.m21, m.m22, m.m23), SIMD3(m.m31, m.m32, m.m33)])
        if attitudeIsTransposed == nil {
            // Gravity, in the device's own axes, says which way the matrix turns: world to device, it
            // carries straight down onto gravity.
            let gravity = SIMD3(data.gravity.x, data.gravity.y, data.gravity.z), down = SIMD3<Double>(0, 0, -1)
            let worldToDevice = simd_length(matrix * down - gravity), deviceToWorld = simd_length(matrix.transpose * down - gravity)
            attitudeGuess = worldToDevice < deviceToWorld
            if abs(worldToDevice - deviceToWorld) > 0.3 { attitudeIsTransposed = attitudeGuess }
        }
        attitude = matrix
        updateGuide()
    }

    /// The pinned box where the phone points now; zooms once it's centred;
    /// a tap of the haptics as it lines up.
    private func updateGuide() {
        guard case .found = framing, let pin, let turned = attitude, let lens = engine.lens else { return }
        let now = attitudeIsTransposed == true ? turned.transpose : turned
        let box = PocketFraming.place(pin, aspect: aspect.upright, lens: lens, attitude: now)
        if box != guide { guide = box }
        guard let box else {
            if ready { ready = false }
            return
        }
        let line = PocketFraming.guide(box)
        // Close to a lens, its own zoom: a 2.5× box is taken at the telephoto's 3×, sharp.
        let take = PocketFraming.lensZoom(lens.zoom * line.zoom, lenses: factors.map(Double.init))
        let atTake = abs(lens.zoom - take) / take < 0.04
        let fits = line.fills || atTake
        // Pro holds a lens: the zoom there is the person's.
        if line.centred, !fits, !zoomByHand, !pro, autoZoomed.map({ Date().timeIntervalSince($0) > 1.2 }) ?? true {
            autoZoomed = Date()
            if macro { setMacro(false) }
            engine.ramp(to: CGFloat(take))
        }
        // The zoom shown follows the ramp: 1.6×.
        if autoZoomed != nil, !zoomByHand, !pro, let ratio = zooms.first.flatMap({ first in factors.first.map { first / $0 } }) {
            let shown = (CGFloat(lens.zoom) * ratio * 10).rounded() / 10
            if shown != zoom { zoom = shown }
        }
        if !ready, line.centred, fits {
            ready = true
            Haptics.success()
        } else if ready, hypot(line.offset.dx, line.offset.dy) > 0.09 || (!atTake && line.drifted) {
            ready = false
        }
    }

    /// A picture small enough to ask about: the long edge at
    /// `PocketAsk.pixels`, a JPEG under `PocketAsk.maxBytes`.
    nonisolated static func askable(_ image: CIImage) -> Data? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, extent.width.isFinite else { return nil }
        let scale = min(1, PocketAsk.pixels / max(extent.width, extent.height))
        let small = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for quality in [0.7, 0.55, 0.4, 0.3] {
            let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
            if let data = Darkroom.shared.context.jpegRepresentation(of: small, colorSpace: space, options: options),
               data.count <= PocketAsk.maxBytes { return data }
        }
        return nil
    }

    // MARK: Looks from Lightroom

    /// Asks the Mac for its Lightroom presets (and where shots go).
    func askMac(_ model: PocketModel) async {
        askingMac = true
        defer { askingMac = false }
        guard case .looks(let shelf)? = await FilesStore.shared.ask(.looks, model: model) else {
            if macLooks == nil { macLooks = [] }
            return
        }
        shotsFolder = shelf.shots
        macLooks = shelf.presets.compactMap { file in
            PocketCameraLook.lightroom(file.data, fallbackName: (file.name as NSString).deletingPathExtension)
        }
    }

    /// A look from a file on the phone: a preset (.xmp, or a .dng from
    /// Lightroom, which carries its profile too), or a .cube LUT.
    func read(file url: URL) -> PocketCameraLook? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "cube" { return PocketCameraLook.lut(data, fallbackName: name) }
        return PocketCameraLook.lightroom(data, fallbackName: name)
    }

    func isAdded(_ look: PocketCameraLook) -> Bool { looks.contains { $0.id == look.id } }

    func add(_ look: PocketCameraLook) {
        imported.removeAll { $0.id == look.id }
        imported.append(look)
        saveImported()
        choose(look)
    }

    func remove(_ look: PocketCameraLook) {
        imported.removeAll { $0.id == look.id }
        saveImported()
        if lookID == look.id { choose(.natural) }
    }

    var importedLooks: [PocketCameraLook] { imported }

    private static var importedFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Camera", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("looks.json")
    }

    private static func loadImported() -> [PocketCameraLook] {
        guard let data = try? Data(contentsOf: importedFile) else { return [] }
        return (try? JSONDecoder().decode([PocketCameraLook].self, from: data)) ?? []
    }

    private func saveImported() {
        looks = Self.ordered(PocketCameraLook.builtIn + imported, by: defaults.stringArray(forKey: Keys.order) ?? looks.map(\.id))
        if let data = try? JSONEncoder().encode(imported) { try? data.write(to: Self.importedFile, options: .atomic) }
    }

    // MARK: Shooting

    /// The rotation for a photo, from the way the phone is held.
    private var angle: CGFloat {
        switch UIDevice.current.orientation {
        case .landscapeLeft: 0
        case .landscapeRight: 180
        case .portraitUpsideDown: 270
        default: 90
        }
    }

    /// The shutter: now, or after the timer (pressing again stops the count).
    func shutter(_ model: PocketModel) {
        guard status == .running else { return }
        if countdown != nil { return cancelCountdown() }
        guard timer > 0 else { return shoot(model) }
        Haptics.press()
        countdownTask = Task { [weak self] in
            for left in stride(from: self?.timer ?? 0, to: 0, by: -1) {
                self?.countdown = left
                Haptics.select()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            self?.countdown = nil
            self?.shoot(model)
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    private func shoot(_ model: PocketModel) {
        guard status == .running else { return }
        Haptics.press()
        blink += 1
        developing += 1
        var chosen = self.extras
        chosen.aspect = aspect
        chosen.aperture = mode == .portrait ? aperture : nil
        chosen.strength = strength
        let look = self.look, extras = chosen, raw = self.raw && rawAvailable
        engine.capture(flash: flash && flashAvailable, raw: raw, angle: angle) { captured in
            Task { @MainActor in await CameraModel.shared.develop(captured, look: look, extras: extras, model: model) }
        }
    }

    private func develop(_ captured: CameraEngine.Captured?, look: PocketCameraLook, extras: Darkroom.Extras,
                         model: PocketModel) async {
        defer { developing -= 1 }
        guard let captured else { return model.show("The camera couldn't take that one. Try again.", ok: false) }
        let date = Date()
        let info = ShotInfo(photo: captured.processed)
        let jpeg = await Task.detached(priority: .userInitiated) {
            Darkroom.shared.finish(captured.processed, look: look, extras: extras, at: date, info: info)
        }.value
        guard let jpeg else { return model.show("Pocket couldn't develop that shot.", ok: false) }
        let name = Self.name(date)
        let shot = ShotLibrary.Shot(id: name, date: date, look: look, extras: extras, info: info, hasRaw: captured.raw != nil)
        await ShotLibrary.shared.add(shot, original: captured.processed, photo: jpeg)
        lastShot = ShotLibrary.shared.thumbnail(shot)
        shotCount += 1
        landing = PocketFiles.safeName(name + ".jpg")
        let kept = keepInPhotos ? await Self.saveToPhotos(jpeg) : false
        if shotsFolder == nil { await askMac(model) }
        // The gallery keeps it; this copy is only for the trip.
        _ = kept
        if let file = Self.write(jpeg, name: name + ".jpg") {
            FilesStore.shared.upload(file, name: name + ".jpg", to: shotsFolder, temporary: true, model: model)
        }
        if let rawData = captured.raw, let file = Self.write(rawData, name: name + ".dng") {
            FilesStore.shared.upload(file, name: name + ".dng", to: shotsFolder, temporary: false, model: model)
        }
    }

    /// A shot from the gallery, developed again (another look, an edit) and sent to the Mac again.
    func redevelop(_ shot: ShotLibrary.Shot, look: PocketCameraLook, extras: Darkroom.Extras, model: PocketModel) async -> Bool {
        guard let original = ShotLibrary.shared.originalData(shot) else { return false }
        let jpeg = await Task.detached(priority: .userInitiated) {
            Darkroom.shared.finish(original, look: look, extras: extras, at: shot.date, info: shot.info)
        }.value
        guard let jpeg else { return false }
        var updated = shot
        updated.look = look
        updated.extras = extras
        await ShotLibrary.shared.replace(updated, photo: jpeg)
        if shot.id == ShotLibrary.shared.shots.first?.id { lastShot = ShotLibrary.shared.thumbnail(updated) }
        if keepInPhotos { _ = await Self.saveToPhotos(jpeg) }
        if shotsFolder == nil { await askMac(model) }
        if let file = Self.write(jpeg, name: shot.id + ".jpg") {
            FilesStore.shared.upload(file, name: shot.id + ".jpg", to: shotsFolder, temporary: true, model: model)
        }
        return true
    }

    /// Edits kept as a look of their own, next to the Lightroom ones.
    func saveAsLook(_ look: PocketCameraLook, name: String) {
        var made = look
        made.id = "made-" + UUID().uuidString
        made.name = name
        made.origin = .lightroom
        imported.append(made)
        saveImported()
        Haptics.success()
    }

    private static func name(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return "Pocket " + format.string(from: date)
    }

    private static func write(_ data: Data, name: String) -> URL? {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        return (try? data.write(to: file, options: .atomic)) == nil ? nil : file
    }

    /// Photos runs the change and its answer on its own queue, so none of
    /// this may belong to the main actor.
    nonisolated private static func saveToPhotos(_ jpeg: Data) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: jpeg, options: nil)
            }
            return true
        } catch {
            return false
        }
    }
}
