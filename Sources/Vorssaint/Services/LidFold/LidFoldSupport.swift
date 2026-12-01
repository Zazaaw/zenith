// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual
//
// Lid Fold's motion and sensor cadence are ported from Softfold by Reff Wu
// (https://github.com/ReffWu/softfold, MIT License, Copyright (c) 2026 Reff Wu
// (Softfold) and Copyright (c) 2026 Noveum.ai (Hinge)): `LidFoldMotion` from
// Sources/LidMotion.swift, `LidFoldCadence` from LidConnection in
// Sources/LidSensor.swift, the report layout from LidSensor.read and the
// timing from MOTION.md. `LidFoldSafetyGate` is ported from DisplaySafetyGate
// in Lid Plane by Jhey (https://github.com/jh3y/lid-plane, GPL-3.0-or-later,
// Sources/LidPlaneCore/MotionPolicy.swift). Both notices are in About.

import Foundation

// Zenith fork: Lid Fold's decisions, without IOKit, windows, capture or the
// GPU, so the tests reach every one: the preferences, the sensor's reports,
// when the sensor is read, the critically damped follow of the lid and the
// pause that brings the desktop back into focus, which angle folds how far,
// when it must not draw at all, when capture runs, and the frame rate.

/// Lid Fold's preferences. Kept here, not in `DefaultsKey`, so the feature's
/// files never edit a shared registry.
enum LidFoldDefaults {
    static let enabled = "zenithLidFoldEnabled"       // Bool, default false
    static let openAngle = "zenithLidFoldOpenAngle"   // Double, degrees; default `LidFoldAngles.defaultOpen`
    static let tilt = "zenithLidFoldTilt"             // Double 0...1, default 1 (Softfold's geometry)
    static let blur = "zenithLidFoldBlur"             // Double 0...1, default 1 (Softfold's 36 px at the top)
    static let shade = "zenithLidFoldShade"           // Double 0...1, default 1 (Softfold's dark corners)
    static let refocus = "zenithLidFoldRefocus"       // Bool, default true: sharpen when the lid stops
    static let shortcut = "zenithLidFoldShortcut"     // GlobalShortcut.storageValue, "" for none
    /// Machine state: the open angle was taken from this Mac's lid once.
    static let calibrated = "zenithLidFoldCalibrated" // Bool, default false

    /// The preferences that travel in the settings backup (not `calibrated`).
    static let backupKeys: Set<String> = [enabled, openAngle, tilt, blur, shade, refocus, shortcut]
}

/// The angles Lid Fold works with, in degrees.
enum LidFoldAngles {
    /// Softfold's default open position (MOTION.md).
    static let defaultOpen = 100.0
    /// Where an open angle may sit; "Use Current Angle" refuses a lid outside it.
    static let openRange: ClosedRange<Double> = 30...160
    /// The fold is complete here (Softfold maps closure toward eight degrees).
    static let fullFold = 8.0
    /// At or below this the lid counts as closed: nothing is drawn.
    static let closed = 5.0
    /// Readings the sensor can give; anything else is a bad report.
    static let valid: ClosedRange<Double> = 0...180

    static func sanitizedOpen(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return defaultOpen }
        return min(openRange.upperBound, max(openRange.lowerBound, value))
    }

    /// The open angle "Use Current Angle" takes from the lid, or nil when the
    /// lid is too far closed or open to be a viewing position.
    static func calibrated(from angle: Double?) -> Double? {
        guard let angle, angle.isFinite, openRange.contains(angle) else { return nil }
        return (angle * 10).rounded() / 10
    }
}

/// How the fold looks: three amounts, each 0...1, where 1 is Softfold's look.
struct LidFoldLook: Equatable {
    var tilt: Double
    var blur: Double
    var shade: Double

    static let standard = LidFoldLook(tilt: 1, blur: 1, shade: 1)

    init(tilt: Double, blur: Double, shade: Double) {
        func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
        self.tilt = clamp(tilt)
        self.blur = clamp(blur)
        self.shade = clamp(shade)
    }

    /// Softfold's shader constants, scaled by the amounts.
    var shape: LidFoldShape {
        LidFoldShape(taper: Float(0.30 * tilt), crop: Float(0.85 * tilt), blurPixels: Float(36 * blur),
                     cornerShade: Float(0.50 * shade), topShade: Float(0.10 * shade))
    }
}

/// The numbers the fold shader draws with (see `LidFoldRenderer.shader`).
struct LidFoldShape: Equatable {
    /// The top edge's homogeneous taper at full fold (0.30 ≈ an 11.5% inset each side).
    var taper: Float
    /// The share of a quarter turn the desktop is cropped by, `cos(crop × 90° × progress)`.
    var crop: Float
    /// The blur at the top edge of a fully folded desktop, in pixels of a 786 px reference width.
    var blurPixels: Float
    var cornerShade: Float
    var topShade: Float

    /// Where the open screen stood, for one row: the blur a point gets, its
    /// height above the hinge (0 at the hinge, 1 at the top) times
    /// sin(90° × progress). The hinge stays sharp.
    func blur(heightAboveHinge height: Double, progress: Double) -> Double {
        let p = min(1, max(0, progress)), h = min(1, max(0, height))
        return Double(blurPixels) * sin(p * .pi / 2) * h
    }

    /// The source row (height above the hinge, 0...1) a displayed row shows:
    /// a page tilted away seen from the front, cropped from the top. The
    /// hinge row keeps its size; rows above it stretch more.
    func sourceHeight(displayed height: Double, progress: Double) -> Double {
        let p = min(1, max(0, progress)), h = min(1, max(0, height))
        let share = cos(Double(crop) * p * .pi / 2)
        guard share > 0.0001 else { return 0 }
        return h / (1 + (1 / share - 1) * h)
    }
}

/// Lid Fold's preferences, read in one place.
struct LidFoldPreferences: Equatable {
    var enabled: Bool
    var openAngle: Double
    var look: LidFoldLook
    var refocus: Bool
    var shortcut: String
    var calibrated: Bool

    init(defaults: UserDefaults) {
        enabled = defaults.object(forKey: LidFoldDefaults.enabled) as? Bool ?? false
        openAngle = LidFoldAngles.sanitizedOpen(defaults.object(forKey: LidFoldDefaults.openAngle) as? Double)
        look = LidFoldLook(tilt: defaults.object(forKey: LidFoldDefaults.tilt) as? Double ?? 1,
                           blur: defaults.object(forKey: LidFoldDefaults.blur) as? Double ?? 1,
                           shade: defaults.object(forKey: LidFoldDefaults.shade) as? Double ?? 1)
        refocus = defaults.object(forKey: LidFoldDefaults.refocus) as? Bool ?? true
        shortcut = defaults.string(forKey: LidFoldDefaults.shortcut) ?? ""
        calibrated = defaults.bool(forKey: LidFoldDefaults.calibrated)
    }
}

// MARK: - Sensor reports

/// The lid angle sensor (`las`, an AppleSPUHIDDevice): Apple's vendor ID on
/// the HID sensor page, usage 0x8A. Its reports carry the report ID first.
enum LidFoldReport {
    static let vendorID = 0x05AC
    static let usagePage = 0x20
    static let usage = 0x8A
    /// Hundredths of a degree, little-endian (newer sensors).
    static let preciseID = 7
    /// Whole degrees in nine bits (every sensor).
    static let wholeID = 1

    /// The angle in a report, or nil for another report, a short one or a
    /// value no lid can have.
    static func angle(_ bytes: [UInt8]) -> Double? {
        guard let id = bytes.first else { return nil }
        let value: Double
        switch Int(id) {
        case preciseID:
            guard bytes.count >= 5 else { return nil }
            let raw = UInt32(bytes[1]) | UInt32(bytes[2]) << 8 | UInt32(bytes[3]) << 16 | UInt32(bytes[4]) << 24
            value = Double(raw) / 100
        case wholeID:
            guard bytes.count >= 3 else { return nil }
            value = Double((UInt16(bytes[1]) | UInt16(bytes[2]) << 8) & 0x1FF)
        default:
            return nil
        }
        return LidFoldAngles.valid.contains(value) ? value : nil
    }
}

/// The degree the page shows: it moves on only once the reading is 0.8°
/// away, so a lid between two degrees does not flicker (Softfold).
enum LidFoldReadout {
    static func degree(_ value: Double?, shown: Int?) -> Int? {
        guard let value, value.isFinite else { return nil }
        if let shown, abs(value - Double(shown)) < 0.8 { return shown }
        return Int(value.rounded())
    }
}

// MARK: - Reading cadence

/// When to read the sensor while the desktop is folding. The sensor refreshes
/// about every 98 ms; reading at a fixed fast rate mostly reads the same value
/// again. Ported from Softfold's LidConnection: a change seen right after an
/// unchanged read fixes the refresh period and phase, the next read happens
/// 6 ms before the following refresh, and reads repeat every 3 ms until the
/// value changes. After five quiet periods it falls back to every 25 ms.
/// Times are nanoseconds of uptime.
struct LidFoldCadence: Equatable {
    private(set) var period: UInt64 = 98_000_000
    private var last: Double?
    private var quietAt: UInt64 = 0
    private var lockedAt: UInt64 = 0
    private var windowStart: UInt64 = 0
    private var windowEnd: UInt64 = 0
    private var missed: UInt64 = 0

    static let fallback: UInt64 = 25_000_000
    static let retry: UInt64 = 3_000_000
    /// After a failed read.
    static let afterFailure: UInt64 = 8_333_333

    init(last: Double? = nil) { self.last = last }

    /// Records one read; returns whether the value changed and how long to
    /// wait before the next read.
    mutating func read(_ value: Double, at now: UInt64) -> (changed: Bool, wait: UInt64) {
        let changed = value != last
        if changed {
            locate(changeAt: now)
            last = value
        } else {
            quietAt = now
            if windowStart > 0, now > windowEnd {
                let skipped = (now - windowEnd) / period + 1
                missed += skipped
                windowStart = missed > 5 ? 0 : windowStart + skipped * period
                windowEnd += skipped * period
            }
        }
        return (changed, next(at: now))
    }

    private mutating func locate(changeAt now: UInt64) {
        missed = 0
        if quietAt > 0, now - quietAt <= 6_000_000 {
            if lockedAt > 0 {
                let cycles = (now - lockedAt + period / 2) / period
                let length = (now - lockedAt) / max(cycles, 1)
                if (1...20).contains(cycles), length > period * 9 / 10, length < period * 11 / 10 {
                    period = (period * 3 + length) / 4
                }
            }
            lockedAt = now
            windowStart = now + period - 6_000_000
            windowEnd = now + period + 6_000_000
        } else if quietAt > 0, now - quietAt < period {
            windowStart = quietAt + period - 3_000_000
            windowEnd = now + period + 3_000_000
        } else {
            windowStart = now + period - 30_000_000
            windowEnd = now + period + 3_000_000
        }
    }

    private func next(at now: UInt64) -> UInt64 {
        guard windowStart > 0 else { return Self.fallback }
        return windowStart > now + 1_000_000 ? windowStart - now : Self.retry
    }
}

/// How the sensor is read. Above the open angle only the device's own
/// reports arrive (about once a second at rest, by callback); nothing polls.
/// While the fold moves it is read at the sensor's cadence above; while the
/// lid rests below the open angle (the desktop back in focus) every 100 ms,
/// the sensor's own refresh, to notice it closing further.
enum LidFoldReadMode: Equatable {
    case callbacks, watching, tracking

    static func mode(angle: Double?, openAngle: Double, closing: Bool, trackUntil: Double, now: Double) -> Self {
        guard let angle else { return .callbacks }
        if closing || now < trackUntil { return .tracking }
        if angle < openAngle - LidFoldMotion.noiseBand { return .watching }
        return .callbacks
    }

    /// The watching interval, in nanoseconds.
    static let watchInterval: UInt64 = 100_000_000

    /// How long a downward report near the open angle keeps the reader
    /// tracking, so the start of a close is followed closely.
    static let moveWindow = 2.0

    /// Whether a callback reading is the lid starting to close: down by a
    /// degree since the last report, within four degrees above the open angle.
    static func isMoving(from previous: Double?, to angle: Double, openAngle: Double) -> Bool {
        guard let previous else { return false }
        return previous - angle >= 1 && angle < openAngle + 4
    }

    /// Consecutive failed reads before the sensor counts as silent.
    static let failuresBeforeSilent = 12
}

// MARK: - Motion

/// The lid's motion and the fold's progress, ported from Softfold's
/// LidMotion: a 0.6° noise band, angular velocity with a 60 ms time constant,
/// 35 ms of prediction capped at 0.75°, and a critically damped second-order
/// follow whose response rises from 30 to 55 rad/s as the lid moves faster
/// (slow tilt, slow fold; quick, quick). When the lid stays within a degree
/// for a second partway, the fold eases out over 350 ms so the desktop comes
/// back into focus; closing a degree past that angle returns it over 180 ms.
/// Times are seconds; values are degrees, progress 0...1.
struct LidFoldMotion {
    struct Update: Equatable {
        var availabilityChanged = false
        var available = false
        /// The fold left rest: capture and drawing must start.
        var beganClosing = false
        /// The lid is heading for the open angle: prepare without capturing.
        var approaching = false
    }

    static let noiseBand = 0.6
    static let velocityTimeConstant = 0.06
    static let lookAhead = 0.035
    static let lookAheadLimit = 0.75
    static let holdBand = 1.0
    static let holdTime = 1.0
    static let focusIn = 0.35
    static let focusOut = 0.18
    /// A gap between frames longer than this restarts the integration step.
    static let longGap = 0.1

    private(set) var angle: Double?
    private var trackedAngle: Double?
    private var angularVelocity = 0.0
    private var direction = 0
    private(set) var baseline: Double
    private(set) var enabled = false
    private(set) var target = 0.0
    private(set) var displayed = 0.0
    private var displayVelocity = 0.0
    private var lastFrame = 0.0
    private var lastSample = 0.0
    var refocuses = true {
        didSet { if !refocuses { held = false } }
    }
    private var anchor: Double?
    private var movedAt = 0.0
    private(set) var held = false
    private(set) var focus = 0.0
    private var restAngle: Double?
    private var prewarmed = false

    init(openAngle: Double = LidFoldAngles.defaultOpen) {
        baseline = openAngle
    }

    mutating func receive(_ value: Double?, at time: Double) -> Update {
        let changed = (angle == nil) != (value == nil)
        let wasResting = resting
        var approaching = false
        if let value {
            let rest = restAngle ?? value
            let step = lastSample > 0 ? max(time - lastSample, 0.001) : 0
            restAngle = value > rest ? value : rest + (value - rest) * (1 - exp(-step / 1.5))
            if enabled, target == 0, !prewarmed, value < baseline + 4, value <= rest - 0.45 {
                prewarmed = true
                approaching = true
            } else if prewarmed, target == 0, abs(value - rest) < 0.15 {
                prewarmed = false
            }
        } else {
            restAngle = nil
            prewarmed = false
        }
        angle = value
        if let value, let trackedAngle, lastSample > 0, time >= lastSample {
            let delta = max(time - lastSample, 0.001)
            let next = min(max(trackedAngle, value - Self.noiseBand), value + Self.noiseBand)
            if next < trackedAngle {
                direction = 1
            } else if next > trackedAngle {
                direction = -1
            }
            let measured = (next - trackedAngle) / delta
            angularVelocity += (measured - angularVelocity) * (1 - exp(-delta / Self.velocityTimeConstant))
            self.trackedAngle = next
        } else {
            trackedAngle = value
            angularVelocity = 0
            direction = 0
        }
        lastSample = time
        updateTarget(at: time)
        if held, focus >= 1 {
            displayed = target
            displayVelocity = 0
            if target == 0 {
                held = false
                focus = 0
            }
        }
        if let trackedAngle, anchor.map({ abs(trackedAngle - $0) >= Self.holdBand }) ?? true {
            if held, let anchor, trackedAngle < anchor { held = false }
            anchor = trackedAngle
            movedAt = time
        }
        return Update(availabilityChanged: changed, available: value != nil,
                      beganClosing: wasResting && !resting, approaching: approaching)
    }

    mutating func setBaseline(_ value: Double, at time: Double) {
        baseline = value
        reset(at: time)
    }

    mutating func setEnabled(_ value: Bool, at time: Double) {
        enabled = value
        reset(at: time)
        updateTarget(at: time)
    }

    private mutating func reset(at time: Double) {
        trackedAngle = angle
        angularVelocity = 0
        direction = 0
        target = 0
        displayed = 0
        displayVelocity = 0
        lastFrame = 0
        anchor = angle
        movedAt = time
        held = false
        focus = 0
    }

    /// The fold's goal for the lid's current angle: 0 at the open angle (less
    /// the noise band), 1 at `LidFoldAngles.fullFold`.
    static func progress(angle: Double, openAngle: Double) -> Double {
        let span = openAngle - LidFoldAngles.fullFold - noiseBand
        guard span > 0 else { return 0 }
        return min(max((openAngle - noiseBand - angle) / span, 0), 1)
    }

    private mutating func updateTarget(at time: Double) {
        guard enabled, baseline > LidFoldAngles.fullFold, let angle, let trackedAngle, angle < baseline else {
            target = 0
            if enabled { direction = -1 }
            return
        }
        let prediction = min(max(velocity(at: time) * Self.lookAhead, -Self.lookAheadLimit), Self.lookAheadLimit)
        target = Self.progress(angle: trackedAngle + prediction, openAngle: baseline)
    }

    /// The progress to draw at `time` (the frame's presentation time).
    mutating func sample(at time: Double) -> Double {
        guard enabled, angle != nil else {
            displayed = 0
            displayVelocity = 0
            held = false
            focus = 0
            return 0
        }
        updateTarget(at: time)
        let elapsed = time - lastFrame
        let delta = lastFrame > 0 && elapsed < Self.longGap ? min(max(elapsed, 0), 0.025) : 1.0 / 120
        lastFrame = time
        let frequency = 30 + min(abs(velocity(at: time)) * 0.55, 25)
        let offset = displayed - target
        let travel = (displayVelocity + frequency * offset) * delta
        let decay = exp(-frequency * delta)
        let previous = displayed
        displayed = target + (offset + travel) * decay
        displayVelocity = (displayVelocity - frequency * travel) * decay
        if (direction > 0 && displayed < previous) || (direction < 0 && displayed > previous) {
            displayed = previous
            displayVelocity = 0
        }
        let canSettle = direction == 0 || (direction > 0 && target >= displayed) || (direction < 0 && target <= displayed)
        if canSettle, abs(displayed - target) < 0.00001, abs(displayVelocity) < 0.0001 {
            displayed = target
            displayVelocity = 0
        }
        if displayed < 0 || displayed > 1 {
            displayed = min(max(displayed, 0), 1)
            displayVelocity = 0
        }
        if refocuses, !held, target > 0, time - movedAt >= Self.holdTime { held = true }
        focus = held ? min(focus + delta / Self.focusIn, 1) : max(focus - delta / Self.focusOut, 0)
        return displayed * (1 - focus * focus * (3 - 2 * focus))
    }

    private func velocity(at time: Double) -> Double {
        angularVelocity * exp(-max(time - lastSample - 0.12, 0) / 0.08)
    }

    /// Folding (or about to): the overlay must show and capture must run.
    var isClosing: Bool { !resting }

    /// The lid stopped partway and the desktop is back in focus.
    var isHeldInFocus: Bool { held && focus >= 1 }

    private var resting: Bool { target == 0 || isHeldInFocus }
}

// MARK: - Safety

/// What the built-in display is doing, read from CoreGraphics by the service.
enum LidFoldBuiltInDisplay: Equatable {
    case usable
    /// No built-in display among the online ones: clamshell, an external
    /// display only, or a Mac without one.
    case missing
    /// Asleep or switched off.
    case asleep
    case mirrored
}

/// Whether Lid Fold may draw at all. It fails closed, then waits for the
/// built-in display to stay usable for a moment before drawing again.
/// Ported from Lid Plane's DisplaySafetyGate.
struct LidFoldSafetyGate: Equatable {
    enum State: Equatable {
        case ready, recovering, lidClosed, externalOnly, displayAsleep, mirrored, noSensor
    }

    private(set) var state: State = .recovering
    var recoveryDelay = 0.5
    private var readySince: Double?

    mutating func reset() {
        readySince = nil
        state = .recovering
    }

    /// Updates the state; returns whether drawing is allowed.
    @discardableResult
    mutating func update(angle: Double?, display: LidFoldBuiltInDisplay, now: Double) -> Bool {
        if let angle, angle <= LidFoldAngles.closed {
            state = .lidClosed
        } else {
            switch display {
            case .missing: state = .externalOnly
            case .asleep: state = .displayAsleep
            case .mirrored: state = .mirrored
            case .usable:
                guard angle != nil else {
                    state = .noSensor
                    readySince = nil
                    return false
                }
                if readySince == nil { readySince = now }
                state = now - (readySince ?? now) >= recoveryDelay ? .ready : .recovering
                return state == .ready
            }
        }
        readySince = nil
        return false
    }
}

// MARK: - Capture

/// Capture runs while the desktop is folding and stops a little after it
/// rests again (the lid back above the open angle, or held in focus), which
/// also clears the macOS recording indicator. A fold that starts again
/// within that time keeps the same stream.
struct LidFoldCaptureGate: Equatable {
    enum Action: Equatable { case none, start, stop }

    static let linger = 2.5

    private(set) var running = false
    /// When a lingering stream stops, unless wanted again first.
    private(set) var releaseAt: Double?

    mutating func update(wanted: Bool, now: Double) -> Action {
        if wanted {
            releaseAt = nil
            guard !running else { return .none }
            running = true
            return .start
        }
        guard running else {
            releaseAt = nil
            return .none
        }
        if let releaseAt {
            guard now >= releaseAt else { return .none }
            self.releaseAt = nil
            running = false
            return .stop
        }
        releaseAt = now + Self.linger
        return .none
    }

    /// Stops at once: off, asleep, unsafe.
    mutating func stopNow() -> Action {
        releaseAt = nil
        guard running else { return .none }
        running = false
        return .stop
    }
}

/// Drawing and capture rates. The overlay draws at the built-in display's
/// rate while folding; Appearance's battery saver halves it to 30 fps, and
/// the desktop is captured at 60 fps (30 while saving).
enum LidFoldFrameRate {
    static func draw(displayMaximum: Int, savingBattery: Bool) -> Int {
        let display = min(max(displayMaximum, 30), 120)
        return savingBattery ? min(display, 30) : display
    }

    static func capture(savingBattery: Bool) -> Int { savingBattery ? 30 : 60 }

    /// The capture size for a display of `width` × `height` pixels: native
    /// up to 2400 px wide, even sides.
    static func captureSize(width: Int, height: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (2, 2) }
        let scale = min(1, 2400 / Double(width))
        return (max(2, Int(Double(width) * scale) / 2 * 2), max(2, Int(Double(height) * scale) / 2 * 2))
    }

    /// The first part of the fold blends the captured image into the live
    /// desktop, and the first captured frame fades in.
    static let blendIn = 0.025
    static let firstFrameFade = 0.06

    static func opacity(progress: Double, sinceFirstFrame: Double) -> Double {
        let blend = min(max(progress / blendIn, 0), 1)
        let appear = min(max(sinceFirstFrame / firstFrameFade, 0), 1)
        return blend * blend * (3 - 2 * blend) * appear
    }
}

/// What the page says Lid Fold is doing.
enum LidFoldStatus: Equatable {
    case off, checking, noSensor, needsPermission, waiting, folding, inFocus
    case paused(LidFoldSafetyGate.State)
}
