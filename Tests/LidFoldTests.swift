// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Lid Fold's decisions. The sensor's reports, when it is read
/// (callbacks at rest, the sensor's cadence while folding), the angle to fold
/// mapping, the critically damped follow and the pause that brings the
/// desktop back into focus, when it must not draw, when capture runs and
/// stops, the frame rate, the fold's shape, the preferences, the words and
/// the registries. No sensor, window, capture or GPU.
enum LidFoldTests {
    static func run(_ suite: TestSuite) {
        reports(suite)
        readout(suite)
        cadence(suite)
        readMode(suite)
        mapping(suite)
        following(suite)
        holding(suite)
        availability(suite)
        safety(suite)
        capture(suite)
        frameRate(suite)
        shape(suite)
        preferences(suite)
        words(suite)
        registries(suite)
        quiet(suite)
    }

    // MARK: Reports

    private static func reports(_ suite: TestSuite) {
        // Read from this Mac's sensor (MacBook Pro 14" M4): feature report 7 and report 1.
        suite.expect(LidFoldReport.angle([0x07, 0x3E, 0x2D, 0x00, 0x00]) == 115.82,
                     "report 7 carries hundredths of a degree, little-endian")
        suite.expect(LidFoldReport.angle([0x01, 0x74, 0x00]) == 116, "report 1 carries whole degrees")
        suite.expect(LidFoldReport.angle([0x01, 0x74, 0xFE]) == 116, "report 1's padding bits are ignored")
        suite.expect(LidFoldReport.angle([0x07, 0x3E, 0x2D]) == nil && LidFoldReport.angle([0x01, 0x74]) == nil
                        && LidFoldReport.angle([]) == nil,
                     "a short report gives no angle")
        suite.expect(LidFoldReport.angle([0x02, 0x10, 0x00]) == nil && LidFoldReport.angle([0x08, 1, 0, 0, 0]) == nil,
                     "the sensor's other reports give no angle")
        suite.expect(LidFoldReport.angle([0x07, 0x20, 0x4E, 0x00, 0x00]) == nil
                        && LidFoldReport.angle([0x07, 0x00, 0x00, 0x00, 0x00]) == 0,
                     "a value no lid can have (200°) is refused; a closed lid reads 0")
        suite.expect(LidFoldReport.vendorID == 0x05AC && LidFoldReport.usagePage == 0x20 && LidFoldReport.usage == 0x8A,
                     "the sensor is matched as hidutil lists it: Apple, sensor page, usage 138")
    }

    private static func readout(_ suite: TestSuite) {
        suite.expect(LidFoldReadout.degree(115.82, shown: nil) == 116, "the first reading rounds")
        suite.expect(LidFoldReadout.degree(115.4, shown: 116) == 116 && LidFoldReadout.degree(116.6, shown: 116) == 116,
                     "a lid between two degrees does not flicker the readout")
        suite.expect(LidFoldReadout.degree(115.1, shown: 116) == 115 && LidFoldReadout.degree(nil, shown: 116) == nil,
                     "it moves on 0.8° away, and clears without a reading")
    }

    // MARK: Cadence

    /// A sensor that refreshes every 98 ms with a change each time.
    private static func cadence(_ suite: TestSuite) {
        let period: UInt64 = 98_000_000
        let phase: UInt64 = 37_000_000
        var cadence = LidFoldCadence(last: 0)
        var now: UInt64 = 1_000_000_000
        var reads = 0
        var lags: [UInt64] = []
        let end = now + 3_000_000_000
        while now < end {
            let refreshes = (now - phase) / period
            let value = Double(refreshes)
            let reading = cadence.read(value, at: now)
            reads += 1
            if reading.changed, now > 1_500_000_000 {
                lags.append(now - (refreshes * period + phase))
            }
            now += max(reading.wait, 1_000_000)
        }
        let perSecond = Double(reads) / 3
        suite.expect(perSecond < 60 && perSecond > 10,
                     "following the sensor's own refresh reads far less than a fixed fast poll (\(perSecond)/s)")
        suite.expect(!lags.isEmpty && lags.allSatisfy { $0 <= 8_000_000 },
                     "once locked, each change is read within a few milliseconds (\(lags.max() ?? 0) ns)")
        suite.expect(lags.count >= 12, "every refresh is caught (\(lags.count) in 1.5 s)")

        var quiet = LidFoldCadence(last: 5)
        var wait: UInt64 = 0
        var t: UInt64 = 0
        for _ in 0..<200 {
            wait = quiet.read(5, at: t).wait
            t += wait
        }
        suite.expect(wait == LidFoldCadence.fallback, "a lid at rest falls back to every 25 ms while tracking")
    }

    private static func readMode(_ suite: TestSuite) {
        func mode(_ angle: Double?, closing: Bool = false, until: Double = 0) -> LidFoldReadMode {
            LidFoldReadMode.mode(angle: angle, openAngle: 100, closing: closing, trackUntil: until, now: 10)
        }
        suite.expect(mode(110) == .callbacks && mode(100) == .callbacks && mode(nil) == .callbacks,
                     "above the open angle only the sensor's callbacks run: nothing polls")
        suite.expect(mode(90, closing: true) == .tracking && mode(101, closing: true) == .tracking,
                     "while the fold moves the sensor is read at its own cadence")
        suite.expect(mode(90) == .watching, "a lid resting below the open angle is watched every 100 ms")
        suite.expect(mode(102, until: 11) == .tracking && mode(102, until: 9) == .callbacks,
                     "a lid starting to close is tracked for a moment")
        suite.expect(LidFoldReadMode.isMoving(from: 104, to: 102.5, openAngle: 100)
                        && !LidFoldReadMode.isMoving(from: 104, to: 103.6, openAngle: 100)
                        && !LidFoldReadMode.isMoving(from: 130, to: 120, openAngle: 100)
                        && !LidFoldReadMode.isMoving(from: nil, to: 99, openAngle: 100),
                     "only a degree down near the open angle counts as the lid starting to close")
        suite.expect(LidFoldReadMode.watchInterval == 100_000_000, "watching matches the sensor's ~98 ms refresh")
    }

    // MARK: Mapping

    private static func mapping(_ suite: TestSuite) {
        let open = 100.0
        suite.expect(LidFoldMotion.progress(angle: 120, openAngle: open) == 0
                        && LidFoldMotion.progress(angle: 100, openAngle: open) == 0
                        && LidFoldMotion.progress(angle: 99.5, openAngle: open) == 0,
                     "at and above the open angle (within the noise band) the desktop is untouched")
        suite.expect(LidFoldMotion.progress(angle: 8, openAngle: open) == 1
                        && LidFoldMotion.progress(angle: 2, openAngle: open) == 1,
                     "the fold is complete at 8°")
        let middle = LidFoldMotion.progress(angle: (open - 0.6 + 8) / 2, openAngle: open)
        suite.expectClose(middle, 0.5, "half way down is half folded", tol: 0.01)
        let steps = stride(from: 100.0, through: 5, by: -5).map { LidFoldMotion.progress(angle: $0, openAngle: open) }
        suite.expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 }, "every degree down folds a little more")
        suite.expect(LidFoldMotion.progress(angle: 50, openAngle: 8) == 0, "an open angle at the fold's end folds nothing")
    }

    // MARK: Motion

    /// Feeds a close from 100° to `to` over `seconds` as 10 Hz sensor
    /// readings, drawing at 60 fps, and returns the progress per frame.
    private static func close(_ motion: inout LidFoldMotion, to: Double, over seconds: Double,
                              hold: Double = 0, start: Double = 100) -> [(Double, Double)] {
        var frames: [(Double, Double)] = []
        var nextReading = 0.0
        var t = 0.0
        let end = seconds + hold
        while t <= end {
            if t >= nextReading {
                let share = min(1, t / seconds)
                _ = motion.receive((start + (to - start) * share).rounded(toPlaces: 2), at: 100 + t)
                nextReading += 0.1
            }
            frames.append((t, motion.sample(at: 100 + t)))
            t += 1.0 / 60
        }
        return frames
    }

    private static func freshMotion(refocuses: Bool = true) -> LidFoldMotion {
        var motion = LidFoldMotion(openAngle: 100)
        _ = motion.receive(100, at: 99)
        motion.setEnabled(true, at: 99)
        motion.refocuses = refocuses
        _ = motion.receive(100, at: 99.9)
        return motion
    }

    private static func following(_ suite: TestSuite) {
        var disabled = LidFoldMotion(openAngle: 100)
        _ = disabled.receive(60, at: 1)
        suite.expect(disabled.sample(at: 1.1) == 0 && !disabled.isClosing, "off, nothing folds whatever the lid does")

        var slow = freshMotion()
        var quick = freshMotion()
        let slowFrames = close(&slow, to: 50, over: 4, hold: 0.3)
        let quickFrames = close(&quick, to: 50, over: 0.5, hold: 0.5)
        func progress(_ frames: [(Double, Double)], at time: Double) -> Double {
            frames.first { $0.0 >= time }?.1 ?? frames.last?.1 ?? 0
        }
        let goal = LidFoldMotion.progress(angle: 50, openAngle: 100)
        suite.expect(progress(quickFrames, at: 0.6) > goal * 0.75 && progress(quickFrames, at: 0.9) > goal * 0.95,
                     "a quick close folds quickly (\(progress(quickFrames, at: 0.6)) of \(goal) at 0.6 s)")
        suite.expect(progress(slowFrames, at: 0.6) < goal * 0.25 && progress(slowFrames, at: 2) < goal * 0.6
                        && progress(slowFrames, at: 4.1) > goal * 0.9,
                     "a slow tilt folds slowly, keeping up with the lid")
        let values = slowFrames.map(\.1)
        suite.expect(values.allSatisfy { (0...1).contains($0) }, "the fold stays between open and closed")
        suite.expect(zip(values, values.dropFirst()).allSatisfy { $1 >= $0 - 0.0001 },
                     "while the lid closes the fold never steps back")
        suite.expect(slow.isClosing, "a lid moving below the open angle is folding")

        // The lid lifts back above the open angle: the desktop comes back sharp.
        var open = freshMotion()
        _ = close(&open, to: 60, over: 0.5)
        var t = 101.0
        _ = open.receive(80, at: t)
        _ = open.receive(105, at: t + 0.1)
        var last = 1.0
        for _ in 0..<60 {
            t += 1.0 / 60
            last = open.sample(at: t + 0.1)
        }
        suite.expect(last == 0 && !open.isClosing, "lifting the lid above the open angle clears the fold")
    }

    private static func holding(_ suite: TestSuite) {
        var motion = freshMotion()
        let frames = close(&motion, to: 70, over: 0.4, hold: 1.8)
        let folded = frames.first { $0.0 >= 0.8 }?.1 ?? 0
        let after = frames.last?.1 ?? 1
        suite.expect(folded > 0.2, "the fold reaches the stopped lid's angle first (\(folded))")
        suite.expect(after < 0.001 && motion.isHeldInFocus && !motion.isClosing,
                     "a lid that rests partway for a second eases back into focus (\(after))")
        let easing = frames.filter { $0.0 > 1.4 && $0.0 < 1.75 }.map(\.1)
        suite.expect(easing.contains { $0 > 0.01 && $0 < folded - 0.01 }, "it eases back, not in one jump")

        // Closing on past the held angle folds again.
        var t = 100 + 2.3
        let update = motion.receive(68.5, at: t)
        var resumed = 0.0
        for _ in 0..<20 {
            t += 1.0 / 60
            resumed = motion.sample(at: t)
        }
        suite.expect(update.beganClosing && motion.isClosing && resumed > 0.2,
                     "closing a degree further folds again (\(resumed))")

        var staying = freshMotion(refocuses: false)
        let held = close(&staying, to: 70, over: 0.4, hold: 1.8)
        suite.expect((held.last?.1 ?? 0) > 0.2 && staying.isClosing,
                     "with Sharpen when the lid stops off, the fold holds")

        // Jitter between two readings at rest does not refold a held desktop.
        var jitter = freshMotion()
        _ = close(&jitter, to: 70, over: 0.4, hold: 1.8)
        var j = 100 + 2.3
        var jittered = 0.0
        for index in 0..<30 {
            _ = jitter.receive(index % 2 == 0 ? 70.3 : 69.8, at: j)
            j += 0.05
            jittered = max(jittered, jitter.sample(at: j))
        }
        suite.expect(jittered < 0.01 && jitter.isHeldInFocus, "sensor jitter keeps a held desktop sharp")
    }

    private static func availability(_ suite: TestSuite) {
        var motion = freshMotion()
        _ = close(&motion, to: 60, over: 0.3)
        let lost = motion.receive(nil, at: 101)
        suite.expect(lost.availabilityChanged && !lost.available && motion.sample(at: 101.02) == 0,
                     "a sensor that stops answering clears the fold at once")
        let back = motion.receive(60, at: 102)
        suite.expect(back.availabilityChanged && back.available, "and says so when it answers again")

        var approaching = LidFoldMotion(openAngle: 100)
        approaching.setEnabled(true, at: 0)
        _ = approaching.receive(103, at: 0)
        _ = approaching.receive(103, at: 2)
        let dip = approaching.receive(102.3, at: 2.1)
        suite.expect(dip.approaching && !approaching.isClosing,
                     "a lid dipping toward the open angle lets the overlay prepare before any capture")
    }

    // MARK: Safety

    private static func safety(_ suite: TestSuite) {
        var gate = LidFoldSafetyGate()
        suite.expect(!gate.update(angle: 3, display: .usable, now: 0) && gate.state == .lidClosed
                        && !gate.update(angle: 5, display: .usable, now: 0),
                     "a lid at or below 5° counts as closed: nothing is drawn")
        suite.expect(!gate.update(angle: 80, display: .missing, now: 0) && gate.state == .externalOnly,
                     "with only an external display (clamshell) nothing is drawn")
        suite.expect(!gate.update(angle: 80, display: .asleep, now: 0) && gate.state == .displayAsleep
                        && !gate.update(angle: 80, display: .mirrored, now: 0) && gate.state == .mirrored,
                     "a sleeping or mirrored built-in display is left alone")
        suite.expect(!gate.update(angle: nil, display: .usable, now: 0) && gate.state == .noSensor,
                     "a silent sensor draws nothing")
        suite.expect(!gate.update(angle: 80, display: .usable, now: 1) && gate.state == .recovering
                        && !gate.update(angle: 80, display: .usable, now: 1.3)
                        && gate.update(angle: 80, display: .usable, now: 1.6) && gate.state == .ready,
                     "the display must stay usable for half a second before drawing again")
        suite.expect(!gate.update(angle: 80, display: .mirrored, now: 2) && !gate.update(angle: 80, display: .usable, now: 2.1),
                     "any interruption starts the wait over")
    }

    // MARK: Capture

    private static func capture(_ suite: TestSuite) {
        var gate = LidFoldCaptureGate()
        suite.expect(gate.update(wanted: false, now: 0) == .none && !gate.running,
                     "nothing is captured while the desktop rests")
        suite.expect(gate.update(wanted: true, now: 1) == .start && gate.update(wanted: true, now: 1.1) == .none,
                     "folding starts one stream")
        suite.expect(gate.update(wanted: false, now: 2) == .none && gate.running && gate.releaseAt == 2 + LidFoldCaptureGate.linger,
                     "resting keeps the stream a moment")
        suite.expect(gate.update(wanted: false, now: 3) == .none && gate.update(wanted: false, now: 4.6) == .stop
                        && !gate.running,
                     "then it stops, clearing the recording indicator")
        _ = gate.update(wanted: true, now: 5)
        _ = gate.update(wanted: false, now: 6)
        suite.expect(gate.update(wanted: true, now: 7) == .none && gate.releaseAt == nil && gate.running,
                     "a fold that starts again within the moment keeps the same stream")
        suite.expect(gate.stopNow() == .stop && gate.stopNow() == .none, "unsafe, asleep or off stops it at once")
        suite.expect(LidFoldCaptureGate.linger >= 1.5 && LidFoldCaptureGate.linger <= 3,
                     "capture stops a couple of seconds after the lid rises")
    }

    private static func frameRate(_ suite: TestSuite) {
        suite.expect(LidFoldFrameRate.draw(displayMaximum: 120, savingBattery: false) == 120
                        && LidFoldFrameRate.draw(displayMaximum: 60, savingBattery: false) == 60
                        && LidFoldFrameRate.draw(displayMaximum: 240, savingBattery: false) == 120,
                     "the fold draws at the display's rate, up to 120")
        suite.expect(LidFoldFrameRate.draw(displayMaximum: 120, savingBattery: true) == 30
                        && LidFoldFrameRate.capture(savingBattery: true) == 30
                        && LidFoldFrameRate.capture(savingBattery: false) == 60,
                     "while Appearance saves battery it draws and captures at 30")
        let size = LidFoldFrameRate.captureSize(width: 3024, height: 1964)
        suite.expect(size.width == 2400 && size.height == 1558 && size.height % 2 == 0,
                     "a Retina display is captured at most 2400 px wide, even sides (\(size))")
        let small = LidFoldFrameRate.captureSize(width: 1440, height: 900)
        suite.expect(small.width == 1440 && small.height == 900, "a smaller one at its own size")
        suite.expect(LidFoldFrameRate.opacity(progress: 0, sinceFirstFrame: 1) == 0
                        && LidFoldFrameRate.opacity(progress: 0.5, sinceFirstFrame: 0) == 0
                        && LidFoldFrameRate.opacity(progress: 0.5, sinceFirstFrame: 1) == 1
                        && LidFoldFrameRate.opacity(progress: 0.01, sinceFirstFrame: 1) < 0.5,
                     "the overlay blends in over the first bit of the fold and the first frame fades in")
    }

    // MARK: Shape

    private static func shape(_ suite: TestSuite) {
        let standard = LidFoldLook.standard.shape
        suite.expect(standard == LidFoldShape(taper: 0.30, crop: 0.85, blurPixels: 36, cornerShade: 0.5, topShade: 0.1),
                     "the full look is Softfold's: 0.30 taper, 0.85 crop, 36 px blur, dark corners")
        suite.expect(standard.blur(heightAboveHinge: 0, progress: 1) == 0
                        && standard.blur(heightAboveHinge: 1, progress: 1) == 36
                        && standard.blur(heightAboveHinge: 1, progress: 0) == 0,
                     "the hinge stays sharp and a fully folded top reaches 36 px")
        suite.expect(standard.blur(heightAboveHinge: 0.5, progress: 1) < standard.blur(heightAboveHinge: 0.9, progress: 1),
                     "blur builds from the bottom up")
        suite.expect(standard.sourceHeight(displayed: 0.4, progress: 0) == 0.4,
                     "an open lid shows the desktop as it is")
        let top = standard.sourceHeight(displayed: 1, progress: 0.8)
        suite.expect(top < 0.75 && standard.sourceHeight(displayed: 0, progress: 0.8) == 0,
                     "folding crops the top away while the hinge row stays put (\(top))")
        let flat = LidFoldLook(tilt: 0, blur: 0, shade: 0).shape
        suite.expect(flat.taper == 0 && flat.crop == 0 && flat.blurPixels == 0
                        && flat.sourceHeight(displayed: 0.7, progress: 1) == 0.7,
                     "with every amount at zero the fold changes nothing")
        let odd = LidFoldLook(tilt: 3, blur: -1, shade: .nan)
        suite.expect(odd.tilt == 1 && odd.blur == 0 && odd.shade == 1, "amounts stay within 0…1")
    }

    // MARK: Preferences

    private static func preferences(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.lid-fold"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        let fresh = LidFoldPreferences(defaults: defaults)
        suite.expect(!fresh.enabled && fresh.openAngle == LidFoldAngles.defaultOpen && fresh.look == .standard
                        && fresh.refocus && fresh.shortcut.isEmpty && !fresh.calibrated,
                     "off by default, folding below 100°, Softfold's look, sharpening when the lid stops")
        defaults.set(true, forKey: LidFoldDefaults.enabled)
        defaults.set(112.4, forKey: LidFoldDefaults.openAngle)
        defaults.set(0.5, forKey: LidFoldDefaults.tilt)
        defaults.set(false, forKey: LidFoldDefaults.refocus)
        let stored = LidFoldPreferences(defaults: defaults)
        suite.expect(stored.enabled && stored.openAngle == 112.4 && stored.look.tilt == 0.5 && !stored.refocus,
                     "the stored choices are read back")
        defaults.set(400.0, forKey: LidFoldDefaults.openAngle)
        suite.expect(LidFoldPreferences(defaults: defaults).openAngle == LidFoldAngles.openRange.upperBound,
                     "an open angle out of range is held to it")
        suite.expect(LidFoldAngles.calibrated(from: 115.82) == 115.8 && LidFoldAngles.calibrated(from: 12) == nil
                        && LidFoldAngles.calibrated(from: 175) == nil && LidFoldAngles.calibrated(from: nil) == nil,
                     "Use Current Angle takes a viewing position, never a nearly closed or flat lid")
        suite.expect(!LidFoldDefaults.backupKeys.contains(LidFoldDefaults.calibrated)
                        && LidFoldDefaults.backupKeys.count == 7
                        && SettingsBackupSupport.exportKeys().isSuperset(of: LidFoldDefaults.backupKeys),
                     "every Lid Fold preference travels in the backup, this Mac's calibration mark does not")
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        let text = ZenithStrings.lidFold(.enUS)
        suite.expect(text.all.count > 40 && text.all.allSatisfy { !$0.isEmpty }, "every Lid Fold string has words")
        let statuses: [LidFoldStatus] = [.off, .checking, .noSensor, .needsPermission, .waiting, .folding, .inFocus,
                                         .paused(.lidClosed), .paused(.externalOnly), .paused(.displayAsleep),
                                         .paused(.mirrored), .paused(.noSensor), .paused(.recovering)]
        let words = statuses.map(text.status)
        suite.expect(Set(words).count == words.count && words.allSatisfy { !$0.isEmpty },
                     "each state reads differently on the page")
        suite.expect(text.lidFooter.contains("recording indicator"),
                     "the page says macOS shows its recording indicator while the desktop folds")
        suite.expect(AppLanguage.allCases.allSatisfy { ZenithStrings.lidFold($0).title == "Lid Fold" },
                     "English in every language, as Zenith's other new pages")
        suite.expect(LidFoldSearch.aliases.contains("tutup laptop") && LidFoldSearch.aliases.contains("softfold")
                        && !LidFoldSearch.keywords(.enUS).isEmpty,
                     "search finds the page in English and Indonesian")
        suite.expect(text.openChip(99.6) == "Folds below 100°" && text.degrees(116) == "116°", "angles read in degrees")
    }

    // MARK: Registries

    private static func registries(_ suite: TestSuite) {
        let item = OrbitCatalog.item(.page(.lidFold))
        suite.expect(item?.category == .system && item?.iconName == "Lid Fold" && item?.switchKey == LidFoldDefaults.enabled
                        && item?.switchDefault == false && item?.permissions == [.screenRecording],
                     "Lid Fold sits on Orbit's System shelf, off until its page turns it on, asking for Screen Recording")
        suite.expect(OrbitIcons.named("Lid Fold")?.group == "System", "it draws the Lid Fold icon")
        suite.expect(SettingsSidebarGroup.of(page: .lidFold) == .system
                        && SettingsSidebarIcons.orbitName(for: .page(.lidFold)) == "Lid Fold",
                     "one sidebar row in System, with its Orbit icon")
        suite.expect(ZenithStrings.orbit.summary(.page(.lidFold)).count <= 60
                        && ZenithStrings.orbit.name(.page(.lidFold)) == "Lid Fold",
                     "Orbit names it and sums it up in a line")
        suite.expect([SettingsSectionAnchor.zenithLidFold, .zenithLidFoldLid, .zenithLidFoldLook, .zenithLidFoldMore]
                        .allSatisfy { $0.page == .lidFold },
                     "its search anchors land on its page")
        suite.expect(FeatureVisibilitySupport.features(for: .lidFold).isEmpty, "no hub feature hides the page")
    }

    // MARK: Quiet runs

    /// The parts that open the sensor, capture or draw stand down while `ZenithQuiet` is on.
    private static func quiet(_ suite: TestSuite) {
        let service = (try? String(contentsOfFile: "Sources/Vorssaint/Services/LidFold/LidFoldService.swift",
                                   encoding: .utf8)) ?? ""
        func guarded(_ function: String) -> Bool {
            guard let range = service.range(of: function) else { return false }
            let body = service[range.upperBound...].prefix(260)
            return body.contains("ZenithQuiet.isOn")
        }
        suite.expect(!service.isEmpty, "the service's source reads")
        for function in ["static func launch()", "func sync()", "func setEnabled(_ on: Bool)", "func watch(_ on: Bool)",
                         "func syncShortcut(force: Bool = false)"] {
            suite.expect(guarded(function), "\(function) stands down in tests, the selftest and the catalog")
        }
        suite.expect(ZenithQuiet.isOn, "the test run is quiet")
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
