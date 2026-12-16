// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation

/// Zenith fork: Pocket Remote on the Mac side, on fixed inputs: the switches
/// and what the Mac offers, how a stream asked by the phone is capped, what
/// each button asks for, which app may be opened, the key codes and flags,
/// how typed text is cut, where a tap on the shared screen lands, how far
/// the pointer may go, and how a scroll's phases are told. Nothing here
/// posts an event, opens an app, captures the screen or listens on a socket.
enum PocketRemoteTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-remote-settings") { settings(suite) }
        suite.run("pocket-remote-stream") { stream(suite) }
        suite.run("pocket-remote-buttons") { buttons(suite) }
        suite.run("pocket-remote-keys") { keys(suite) }
        suite.run("pocket-remote-pointer") { pointer(suite) }
        suite.run("pocket-remote-scroll") { scroll(suite) }
        suite.run("pocket-remote-text") { text(suite) }
        suite.run("pocket-remote-focus") { focus(suite) }
        suite.run("pocket-remote-extras") { extras(suite) }
    }

    // MARK: Settings and the offer

    private static func settings(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.pocket-remote"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "test defaults")
            return
        }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        let fresh = PocketRemoteSettings.current(in: defaults)
        suite.expect(fresh == PocketRemoteSettings(), "nothing written reads as the defaults")
        suite.expect(fresh.buttons && fresh.trackpad && fresh.screen, "the three modes start on")
        suite.expect(!fresh.askFirst, "the screen doesn't ask first unless asked to, like iPhone Mirroring")
        suite.expect(fresh.quality == .balanced && fresh.fps == 60 && fresh.display == 0, "balanced, 60 fps, the main display")
        suite.expect(fresh.showInNotch && fresh.idleMinutes == 10, "the island shows it; ten idle minutes")
        suite.expect(!fresh.unlock, "unlocking from the phone is off until turned on")
        suite.expect(PocketRemoteDefaults.all.allSatisfy { $0.hasPrefix("zenithPocketRemote") }
                        && Set(PocketRemoteDefaults.all).count == PocketRemoteDefaults.all.count, "Remote's own keys, each once")

        defaults.set("sharp", forKey: PocketRemoteDefaults.screenQuality)
        defaults.set(45, forKey: PocketRemoteDefaults.screenFPS)
        defaults.set(7, forKey: PocketRemoteDefaults.idleMinutes)
        defaults.set(-3, forKey: PocketRemoteDefaults.screenDisplay)
        defaults.set(true, forKey: PocketRemoteDefaults.screenAsk)
        var read = PocketRemoteSettings.current(in: defaults)
        suite.expect(read.quality == .sharp && read.askFirst, "the written choices")
        suite.expect(read.fps == 60 && read.idleMinutes == 10 && read.display == 0, "odd values land on a choice")
        defaults.set("ultra", forKey: PocketRemoteDefaults.screenQuality)
        defaults.set(24, forKey: PocketRemoteDefaults.screenFPS)
        defaults.set(0, forKey: PocketRemoteDefaults.idleMinutes)
        read = PocketRemoteSettings.current(in: defaults)
        suite.expect(read.quality == .balanced && read.fps == 30 && read.idleMinutes == 0, "unknown quality, 30 fps, never")
        suite.expect(PocketRemoteRules.idleMinutes(99) == 30 && PocketRemoteRules.idleMinutes(5) == 5, "the longest choice at most")
        suite.expect(PocketRemoteRules.idleTimeout(minutes: 0) == nil && PocketRemoteRules.idleTimeout(minutes: 5) == 300,
                     "never, or minutes in seconds")

        var off = PocketRemoteSettings()
        off.buttons = false; off.trackpad = false; off.screen = false
        suite.expect(PocketRemoteRules.offer(off, serviceName: "zp-x") == nil, "every mode off hides Remote")
        var buttonsOnly = off
        buttonsOnly.buttons = true
        suite.expect(PocketRemoteRules.offer(buttonsOnly, serviceName: "zp-x")
                        == PocketRemoteOffer(buttons: true, trackpad: false, screen: false, service: nil, unlock: false),
                     "buttons alone travel by the relay: no service")
        var screenOnly = off
        screenOnly.screen = true
        suite.expect(PocketRemoteRules.offer(screenOnly, serviceName: "zp-x")?.service == "zp-x"
                        && PocketRemoteRules.offer(PocketRemoteSettings(), serviceName: "zp-x")?.service == "zp-x",
                     "the trackpad or the screen names the local service")

        suite.expect(PocketRemoteRules.acceptsInput(screenOnly, streaming: true)
                        && !PocketRemoteRules.acceptsInput(screenOnly, streaming: false),
                     "with the trackpad off, taps count only on a shared screen")
        suite.expect(PocketRemoteRules.acceptsInput(PocketRemoteSettings(), streaming: false), "the trackpad takes input")
        far(suite)
    }

    /// Away from the Mac's network, over the internet relay.
    private static func far(_ suite: TestSuite) {
        let relay = PocketFarConfig(address: "relay.me.workers.dev", code: String(repeating: "k", count: 24))
        suite.expect(relay != nil, "a sound address and code")
        var on = PocketRemoteSettings()
        suite.expect(!on.far && PocketRemoteRules.offer(on, serviceName: "zp-x", far: relay)?.far == nil,
                     "off by default: the phone isn't told of the relay")
        on.far = true
        suite.expect(PocketRemoteRules.offer(on, serviceName: "zp-x", far: relay)?.far == relay, "on: the phone gets it")
        suite.expect(PocketRemoteRules.offer(on, serviceName: "zp-x")?.far == nil, "on without a relay offers none")
        on.trackpad = false; on.screen = false
        suite.expect(PocketRemoteRules.offer(on, serviceName: "zp-x", far: relay)?.far == nil,
                     "nothing to carry with the trackpad and the screen off")

        let size = pocketStreamSize(width: 1512, height: 982, scale: 2, maxPixels: PocketRemoteRules.farPixels)
        suite.expect(size.width == 1600 && size.height == 1038, "a little over a pixel a point: text still reads")
        suite.expect(pocketStreamSize(width: 1512, height: 982, scale: 2, quality: .balanced).width == 1920, "nearby stays as it was")
        suite.expect(PocketRemoteRules.farFPS == 15 && PocketFarPacer().bitRate <= PocketFarPacer.ceiling
                        && PocketFarPacer.ceiling * 3600 / 8 <= 450_000_000, "at most 450 MB an hour")
    }

    // MARK: The stream

    private static func stream(_ suite: TestSuite) {
        let main = PocketDisplay(id: 1, name: "Built-in", width: 1512, height: 982, main: true)
        let side = PocketDisplay(id: 7, name: "Studio Display", width: 2560, height: 1440, main: false)
        var settings = PocketRemoteSettings()
        let both = [main, side]

        var result = PocketRemoteRules.stream(for: PocketScreenRequest(quality: .sharp, fps: 60), settings: settings, displays: both)
        suite.expect(result?.display == main && result?.quality == .balanced && result?.fps == 60,
                     "the Mac's quality is the ceiling; the main display by default")
        result = PocketRemoteRules.stream(for: PocketScreenRequest(quality: .saver, fps: 30, display: 7), settings: settings,
                                          displays: both)
        suite.expect(result?.display == side && result?.quality == .saver && result?.fps == 30, "the phone may ask for less")
        settings.fps = 30
        settings.display = 7
        result = PocketRemoteRules.stream(for: PocketScreenRequest(quality: .balanced, fps: 60, display: 99), settings: settings,
                                          displays: both)
        suite.expect(result?.display == side && result?.fps == 30, "a display that's gone: the one in Settings; 30 fps cap")
        settings.display = 99
        result = PocketRemoteRules.stream(for: PocketScreenRequest(quality: .balanced, fps: 60), settings: settings,
                                          displays: [side, main])
        suite.expect(result?.display == main, "Settings' display gone too: the main one")
        result = PocketRemoteRules.stream(for: PocketScreenRequest(quality: .balanced, fps: 60), settings: settings,
                                          displays: [side])
        suite.expect(result?.display == side, "no main one: the first")
        suite.expect(PocketRemoteRules.stream(for: PocketScreenRequest(quality: .balanced, fps: 60), settings: settings,
                                              displays: []) == nil, "no display, no stream")
        suite.expect(PocketRemoteRules.keyFrameSeconds == 2 && PocketRemoteRules.videoBacklog == 2,
                     "a key frame every 2 s; 2 frames behind drops")
    }

    // MARK: Buttons

    private static func buttons(_ suite: TestSuite) {
        typealias Plan = PocketRemotePlan
        let plan = PocketRemoteActions.plan
        suite.expect(plan(.playPause) == .media(.playPause) && plan(.next) == .media(.nextTrack)
                        && plan(.previous) == .media(.previousTrack), "the player's three")
        suite.expect(plan(.volumeUp) == .systemKey(.soundUp) && plan(.volumeDown) == .systemKey(.soundDown)
                        && plan(.mute) == .systemKey(.mute), "the sound keys")
        suite.expect(plan(.brightnessUp) == .systemKey(.brightnessUp) && plan(.brightnessDown) == .systemKey(.brightnessDown),
                     "the brightness keys")
        suite.expect(PocketRemoteSystemKey.soundUp.rawValue == 0 && PocketRemoteSystemKey.soundDown.rawValue == 1
                        && PocketRemoteSystemKey.brightnessUp.rawValue == 2 && PocketRemoteSystemKey.brightnessDown.rawValue == 3
                        && PocketRemoteSystemKey.mute.rawValue == 7, "NX_KEYTYPE values")
        suite.expect(plan(.fullScreen) == .keys(PocketRemoteKeyPress(.character("f"), [.control, .command])), "⌃⌘F")
        suite.expect(plan(.closeWindow) == .keys(PocketRemoteKeyPress(.character("w"), .command))
                        && plan(.space) == .keys(PocketRemoteKeyPress(.space))
                        && plan(.appSwitcher) == .keys(PocketRemoteKeyPress(.tab, .command)), "⌘W, Space, ⌘Tab")
        suite.expect(plan(.spotlight) == .systemShortcut(id: 64, fallback: PocketRemoteKeyPress(.space, .command)),
                     "Spotlight as set on the Mac, else ⌘Space")
        suite.expect(plan(.showDesktop) == .systemShortcut(id: 36, fallback: PocketRemoteKeyPress(.function(11))),
                     "Show Desktop as set, else F11")
        suite.expect(plan(.spaceLeft) == .systemShortcut(id: 79, fallback: PocketRemoteKeyPress(.left, .control))
                        && plan(.spaceRight) == .systemShortcut(id: 81, fallback: PocketRemoteKeyPress(.right, .control))
                        && plan(.appExpose) == .systemShortcut(id: 33, fallback: PocketRemoteKeyPress(.down, .control)),
                     "desktops and app windows as set on the Mac, else ⌃← ⌃→ ⌃↓")
        suite.expect(plan(.missionControl) == .systemApp(paths: [PocketRemoteActions.missionControlApp], arguments: [])
                        && plan(.launchpad) == .systemApp(paths: PocketRemoteActions.launchpadApps, arguments: []),
                     "Mission Control and Apps open as apps")
        suite.expect(plan(.quitApp) == .quitFrontApp && plan(.lockScreen) == .lockScreen && plan(.sleepDisplay) == .sleepDisplay,
                     "quit, lock, display off")
        suite.expect(plan(.openApp(bundleID: "com.apple.Safari")) == .openApp(bundleID: "com.apple.Safari"), "an app by its id")
        for bad in ["", "Safari", "com..apple", ".com.apple", "com.apple.", "../../bin/sh", "com.apple.Safari;rm", "com apple"] {
            suite.expect(plan(.openApp(bundleID: bad)) == .refuse(PocketRemoteText.noApp), "\"\(bad)\" is no bundle id")
        }
        suite.expect(plan(.openApp(bundleID: "com." + String(repeating: "a", count: 300))) == .refuse(PocketRemoteText.noApp),
                     "nor is a very long one")
        suite.expect(plan(.shortcut(PocketRemoteKeyPress(.character("4"), [.command, .shift])))
                        == .keys(PocketRemoteKeyPress(.character("4"), [.command, .shift])), "⌘⇧4 as given")
        suite.expect(plan(.shortcut(PocketRemoteKeyPress(.function(25)))) == .refuse(PocketRemoteText.noKey)
                        && plan(.shortcut(PocketRemoteKeyPress(.character("ab"), .command))) == .refuse(PocketRemoteText.noKey),
                     "a key that doesn't exist is refused")
        suite.expect(!Plan.media(.playPause).needsAccessibility && !Plan.lockScreen.needsAccessibility
                        && !Plan.openApp(bundleID: "a.b").needsAccessibility
                        && !Plan.systemApp(paths: [], arguments: []).needsAccessibility,
                     "opening, locking and the island's player need no Accessibility")
        suite.expect(Plan.systemKey(.mute).needsAccessibility && Plan.quitFrontApp.needsAccessibility
                        && Plan.keys(PocketRemoteKeyPress(.space)).needsAccessibility, "posting a key does")

        let allowed: [PocketRemoteAction] = [.playPause, .next, .previous, .volumeUp, .volumeDown, .mute, .brightnessUp,
                                             .brightnessDown, .lockScreen, .sleepDisplay]
        let refused: [PocketRemoteAction] = [.missionControl, .appSwitcher, .showDesktop, .launchpad, .spotlight, .fullScreen,
                                             .spaceLeft, .spaceRight, .appExpose,
                                             .space, .closeWindow, .quitApp, .openApp(bundleID: "com.apple.Safari"),
                                             .shortcut(PocketRemoteKeyPress(.return))]
        suite.expect(allowed.allSatisfy(PocketRemoteRules.allowedWhileLocked), "media, levels, lock and display off while locked")
        suite.expect(!refused.contains(where: PocketRemoteRules.allowedWhileLocked), "nothing that types, opens or clicks")

        var asked: [String] = []
        let lookup: (String) -> URL? = { id in
            asked.append(id)
            switch id {
            case "com.apple.Safari": return URL(fileURLWithPath: "/Applications/Safari.app")
            case "com.example.tool": return URL(fileURLWithPath: "/usr/local/bin/tool")
            default: return nil
            }
        }
        suite.expect(PocketRemoteApps.resolve("com.apple.Safari", lookup: lookup)?.lastPathComponent == "Safari.app",
                     "an installed app resolves")
        suite.expect(PocketRemoteApps.resolve("com.example.tool", lookup: lookup) == nil, "something that isn't an app doesn't")
        suite.expect(PocketRemoteApps.resolve("com.example.missing", lookup: lookup) == nil, "nor an id nothing answers")
        _ = PocketRemoteApps.resolve("../x", lookup: lookup)
        suite.expect(!asked.contains("../x"), "a malformed id is never looked up")
    }

    // MARK: Keys

    private static func keys(_ suite: TestSuite) {
        let code = PocketRemoteKeys.keyCode
        suite.expect(code(.return) == 36 && code(.tab) == 48 && code(.space) == 49 && code(.delete) == 51
                        && code(.forwardDelete) == 117 && code(.escape) == 53, "the editing keys")
        suite.expect(code(.left) == 123 && code(.right) == 124 && code(.down) == 125 && code(.up) == 126, "the arrows")
        suite.expect(code(.home) == 115 && code(.end) == 119 && code(.pageUp) == 116 && code(.pageDown) == 121,
                     "the navigation block")
        suite.expect(code(.function(1)) == 122 && code(.function(11)) == 103 && code(.function(12)) == 111
                        && code(.function(20)) == 90, "F1, F11, F12, F20")
        suite.expect(code(.function(0)) == nil && code(.function(21)) == nil && code(.character("a")) == nil,
                     "no F0 or F21; characters go by the layout")

        let arrows = PocketRemoteKeys.flags([.command], key: .left)
        suite.expect(arrows.contains(.maskCommand) && arrows.contains(.maskSecondaryFn) && arrows.contains(.maskNumericPad),
                     "an arrow carries fn and the numeric pad, as a real press")
        let f11 = PocketRemoteKeys.flags([], key: .function(11))
        suite.expect(f11.contains(.maskSecondaryFn) && !f11.contains(.maskNumericPad), "an F key carries fn")
        let plain = PocketRemoteKeys.flags([.shift, .option, .control], key: .return)
        suite.expect(plain == [.maskShift, .maskAlternate, .maskControl], "Return carries only its modifiers")
        suite.expect(PocketRemoteKeys.modifierKeyCodes([.command, .shift, .control, .option]) == [59, 58, 56, 55],
                     "modifiers go down control, option, shift, command")
        suite.expect(PocketRemoteKeys.modifierKeyCodes([]).isEmpty, "none held")

        suite.expect(PocketRemoteKeys.character("a") == "a" && PocketRemoteKeys.character("é") == "é"
                        && PocketRemoteKeys.character("👍🏽") == "👍🏽", "one character, whatever its bytes")
        suite.expect(PocketRemoteKeys.character("ab") == nil && PocketRemoteKeys.character("") == nil
                        && PocketRemoteKeys.character("\n") == nil && PocketRemoteKeys.character(" ") == nil
                        && PocketRemoteKeys.character("\u{7}") == nil, "not two, none, a break, a space or a control")
    }

    // MARK: Pointer

    private static func pointer(_ suite: TestSuite) {
        let frame = CGRect(x: 100, y: 50, width: 1000, height: 500)
        let point = { (x: Double, y: Double) in PocketRemoteGeometry.point(x: x, y: y, in: frame) }
        suite.expect(point(0, 0) == CGPoint(x: 100, y: 50), "the top left")
        suite.expect(point(0.5, 0.5) == CGPoint(x: 600, y: 300), "the middle")
        suite.expect(point(1, 1) == CGPoint(x: 1099, y: 549), "the last pixel, not past it")
        suite.expect(point(-1, 2) == CGPoint(x: 100, y: 549), "outside 0…1 stays on the display")
        suite.expect(point(.nan, 0.5) == nil && point(0.5, .infinity) == nil, "a point that isn't a number")
        suite.expect(PocketRemoteGeometry.point(x: 0.5, y: 0.5, in: .zero) == nil, "a display with no size")

        // A laptop with a taller display to its right, top edges level.
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let studio = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let displays = [laptop, studio]
        let clamp = { (p: CGPoint) in PocketRemoteGeometry.clamp(p, to: displays) }
        suite.expect(clamp(CGPoint(x: 700, y: 400)) == CGPoint(x: 700, y: 400), "on a display, as it is")
        suite.expect(clamp(CGPoint(x: -50, y: 400)) == CGPoint(x: 0, y: 400), "past the left edge, back on it")
        suite.expect(clamp(CGPoint(x: 700, y: 1200)) == CGPoint(x: 700, y: 981), "below the laptop, its bottom edge")
        suite.expect(clamp(CGPoint(x: 1500, y: 1300)) == CGPoint(x: 1512, y: 1300), "in the corner below: the nearer display")
        suite.expect(clamp(CGPoint(x: 9000, y: -40)) == CGPoint(x: 4071, y: 0), "far away: the nearest corner")
        suite.expect(PocketRemoteGeometry.clamp(CGPoint(x: 5, y: 5), to: []) == CGPoint(x: 5, y: 5), "no displays, as it is")

        let moved = PocketRemoteGeometry.moved(from: CGPoint(x: 100, y: 100), dx: 12.5, dy: -20, displays: displays)
        suite.expect(moved == CGPoint(x: 112.5, y: 80), "a move by points")
        suite.expect(PocketRemoteGeometry.moved(from: CGPoint(x: 100, y: 100), dx: 1e9, dy: 0, displays: [])
                        == CGPoint(x: 100 + PocketRemoteGeometry.maximumStep, y: 100), "one move goes so far at most")
        suite.expect(PocketRemoteGeometry.moved(from: .zero, dx: .nan, dy: 0, displays: displays) == nil, "a move that isn't a number")
        suite.expect(PocketRemoteGeometry.clickCount(1) == 1 && PocketRemoteGeometry.clickCount(3) == 3
                        && PocketRemoteGeometry.clickCount(0) == nil && PocketRemoteGeometry.clickCount(9) == nil,
                     "one to three clicks")
    }

    // MARK: Scroll

    private static func scroll(_ suite: TestSuite) {
        typealias Event = PocketRemoteScroll.Event
        var scroll = PocketRemoteScroll()
        suite.expect(scroll.events(dx: 0, dy: 10, phase: .began) == [Event(dy: 10, dx: 0, phase: 1, momentum: 0)], "began")
        suite.expect(scroll.events(dx: -3, dy: 4, phase: .changed) == [Event(dy: 4, dx: -3, phase: 2, momentum: 0)], "changed")
        suite.expect(scroll.events(dx: 0, dy: 0, phase: .ended) == [Event(dy: 0, dx: 0, phase: 4, momentum: 0)], "ended")
        suite.expect(scroll.events(dx: 0, dy: 30, phase: .momentum) == [Event(dy: 30, dx: 0, phase: 0, momentum: 1)],
                     "the glide begins")
        suite.expect(scroll.events(dx: 0, dy: 20, phase: .momentum) == [Event(dy: 20, dx: 0, phase: 0, momentum: 2)],
                     "and continues")
        suite.expect(scroll.events(dx: 0, dy: 5, phase: .began)
                        == [Event(dy: 0, dx: 0, phase: 0, momentum: 3), Event(dy: 5, dx: 0, phase: 1, momentum: 0)],
                     "a finger landing ends the glide first")
        _ = scroll.events(dx: 0, dy: 0, phase: .ended)
        _ = scroll.events(dx: 0, dy: 3, phase: .momentum)
        suite.expect(scroll.events(dx: 0, dy: 0, phase: .momentumEnded) == [Event(dy: 0, dx: 0, phase: 0, momentum: 3)],
                     "the glide ends")

        var fine = PocketRemoteScroll()
        let ys = [0.4, 0.4, 0.4, -1.5].map { fine.events(dx: 0, dy: $0, phase: .changed).last?.dy ?? 99 }
        suite.expect(ys == [0, 0, 1, -1], "fractions add up instead of vanishing: \(ys)")
        var odd = PocketRemoteScroll()
        suite.expect(odd.events(dx: .nan, dy: 1, phase: .began).isEmpty, "a scroll that isn't a number")
        suite.expect(odd.events(dx: 0, dy: 1e12, phase: .began).first?.dy == Int32(PocketRemoteScroll.maximumStep),
                     "one scroll goes so far at most")
    }

    // MARK: Text, lines and words

    private static func extras(_ suite: TestSuite) {
        typealias Rules = PocketRemoteRules
        suite.expect(PocketRemoteActions.plan(.placeWindow(.leftHalf)) == .placeWindow(.leftHalf)
                        && PocketRemotePlan.placeWindow(.maximize).needsAccessibility
                        && !Rules.allowedWhileLocked(.placeWindow(.maximize)), "windows move only unlocked, with Accessibility")
        suite.expect(Rules.isPrivate("192.168.1.4") && Rules.isPrivate("10.0.0.2") && Rules.isPrivate("172.20.1.1")
                        && !Rules.isPrivate("8.8.8.8") && !Rules.isPrivate("172.40.0.1") && !Rules.isPrivate("fe80::1")
                        && !Rules.isPrivate("100.64.0.1"), "only home and office addresses")
        let wake = Rules.wakeTarget([(name: "en5", hardware: "aa:bb:cc:dd:ee:01", ipv4: ["192.168.1.9"]),
                                     (name: "en0", hardware: "aa:bb:cc:dd:ee:00", ipv4: ["192.168.1.8", "8.8.8.8"]),
                                     (name: "utun3", hardware: nil, ipv4: ["10.8.0.2"])])
        suite.expect(wake == PocketWakeTarget(hardware: "aa:bb:cc:dd:ee:00", addresses: ["192.168.1.8"]),
                     "Wi‑Fi first, private addresses only")
        suite.expect(Rules.wakeTarget([(name: "lo0", hardware: nil, ipv4: ["127.0.0.1"])]) == nil, "no card, no waking")
        let target = PocketWakeTarget(hardware: "aa:bb:cc:dd:ee:00", addresses: ["192.168.1.8"])
        suite.expect(Rules.offer(PocketRemoteSettings(), serviceName: "zp", wake: target)?.wake == target, "the offer says how to wake")
        var noButtons = PocketRemoteSettings(); noButtons.buttons = false
        suite.expect(Rules.offer(noButtons, serviceName: "zp", wake: target)?.wake == nil, "not without buttons")
        var unlocking = PocketRemoteSettings(); unlocking.unlock = true
        suite.expect(Rules.offer(unlocking, serviceName: "zp", canUnlock: true)?.unlock == true, "unlock offered when on with a password")
        suite.expect(Rules.offer(unlocking, serviceName: "zp", canUnlock: false)?.unlock == false, "no password, no unlock")
        suite.expect(Rules.offer(PocketRemoteSettings(), serviceName: "zp", canUnlock: true)?.unlock == false, "off by default")
        var buttonsOnly = unlocking; buttonsOnly.trackpad = false; buttonsOnly.screen = false
        suite.expect(Rules.offer(buttonsOnly, serviceName: "zp", canUnlock: true)?.unlock == true, "unlock goes through the relay too")
        var onlyUnlock = buttonsOnly; onlyUnlock.buttons = false
        suite.expect(Rules.offer(onlyUnlock, serviceName: "zp", canUnlock: true)?.unlock == true, "unlock alone still offers")
        suite.expect(Rules.isLight(.volumeUp) && Rules.isLight(.playPause) && Rules.isLight(.spaceLeft)
                        && Rules.isLight(.shortcut(PocketRemoteKeyPress(.right))), "volume, media, desktops and slides are light")
        suite.expect(!Rules.isLight(.lockScreen) && !Rules.isLight(.quitApp) && !Rules.isLight(.openApp(bundleID: "com.apple.Safari"))
                        && !Rules.isLight(.shortcut(PocketRemoteKeyPress(.right, .command)))
                        && !Rules.isLight(.shortcut(PocketRemoteKeyPress(.character("q")))),
                     "locking, quitting, opening and other shortcuts share the usual limit")
        suite.expect(Rules.clipboardText(nil) == nil && Rules.clipboardText("") == nil, "no text is nothing")
        suite.expect(Rules.clipboardText("halo") == "halo", "short text travels whole")
        let long = String(repeating: "é", count: pocketClipboardLimit)
        let cut = Rules.clipboardText(long)
        suite.expect(cut.map { $0.utf8.count <= pocketClipboardLimit && $0.allSatisfy { $0 == "é" } } == true,
                     "long text is cut on a character")
        suite.expect(Rules.pointerMoved(from: nil, to: (0.5, 0.5)) && !Rules.pointerMoved(from: (0.5, 0.5), to: (0.5005, 0.5))
                        && Rules.pointerMoved(from: (0.5, 0.5), to: (0.51, 0.5)), "the pointer is told when it moves")
        typealias Windows = PocketRemoteWindowRules
        suite.expect(Windows.keeps(layer: 0, width: 800, height: 600, isZenith: false), "a normal window")
        suite.expect(!Windows.keeps(layer: 25, width: 800, height: 600, isZenith: false)
                        && !Windows.keeps(layer: 0, width: 40, height: 40, isZenith: false)
                        && !Windows.keeps(layer: 0, width: 800, height: 600, isZenith: true),
                     "not a menu bar item, a tiny panel or Zenith's own")
        suite.expect(Windows.title("  Inbox \n") == "Inbox" && Windows.title(nil).isEmpty
                        && Windows.title(String(repeating: "a", count: 200)).count == Windows.titleLength, "titles are trimmed and cut")
        let pcm = PocketRemoteSound.pcm16(frames: 2, channels: 2) { frame, channel in
            [[1, -1], [0, 2]][frame][channel]
        }
        let values = pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }.map { Int16(littleEndian: $0) }
        suite.expect(values == [32767, -32767, 0, 32767], "sound is interleaved, clamped, 16-bit")
        suite.expect(PocketRemoteSound.pcm16(frames: 1, channels: 1) { _, _ in .nan }.count == 2, "a bad sample is silence")
    }

    private static func focus(_ suite: TestSuite) {
        typealias Rules = PocketRemoteFocusRules
        suite.expect(Rules.isText(role: "AXTextField", valueSettable: false, hasSelection: false, enabled: true)
                        && Rules.isText(role: "AXTextArea", valueSettable: false, hasSelection: true, enabled: true),
                     "a field and Terminal's text area take typing")
        suite.expect(!Rules.isText(role: "AXTextField", valueSettable: true, hasSelection: true, enabled: false),
                     "a disabled field doesn't")
        suite.expect(Rules.isText(role: "AXGroup", valueSettable: true, hasSelection: true, enabled: true),
                     "an editable page with an insertion point does")
        suite.expect(!Rules.isText(role: "AXButton", valueSettable: false, hasSelection: false, enabled: true)
                        && !Rules.isText(role: "AXWebArea", valueSettable: false, hasSelection: true, enabled: true)
                        && !Rules.isText(role: nil, valueSettable: true, hasSelection: false, enabled: true),
                     "a button, a page being read, a slider don't")
        suite.expect(Rules.isSecure(role: "AXTextField", subrole: "AXSecureTextField") && !Rules.isSecure(role: "AXTextField", subrole: nil),
                     "a password field is secure")
        suite.expect(Rules.isChromium(frameworks: ["Electron Framework.framework", "Squirrel.framework"])
                        && Rules.isChromium(frameworks: ["Google Chrome Framework.framework"])
                        && Rules.isChromium(frameworks: ["Microsoft Edge Framework.framework"])
                        && Rules.isChromium(frameworks: ["Chromium Embedded Framework.framework"]),
                     "Electron, Chrome, Edge and CEF apps are told apart")
        suite.expect(!Rules.isChromium(frameworks: ["Sparkle.framework", "Chrome.txt"]) && !Rules.isChromium(frameworks: []),
                     "other apps aren't")
        suite.expect(Rules.isCaret(width: 0, height: 18) && !Rules.isCaret(width: 0, height: 0) && !Rules.isCaret(width: 800, height: 18)
                        && !Rules.isCaret(width: .nan, height: 18), "a caret is thin and short")
        suite.expect(Rules.fieldStandsInForCaret(height: 28) && !Rules.fieldStandsInForCaret(height: 600),
                     "a one-line field's frame stands in, a whole editor's doesn't")
    }

    private static func text(_ suite: TestSuite) {
        typealias Piece = PocketRemoteTyping.Piece
        suite.expect(PocketRemoteTyping.pieces("hi\nthere") == [.text("hi"), .key(.return), .text("there")], "a line break is Return")
        suite.expect(PocketRemoteTyping.pieces("a\r\nb\tc") == [.text("a"), .key(.return), .text("b"), .key(.tab), .text("c")],
                     "Windows line breaks once; a tab is Tab")
        suite.expect(PocketRemoteTyping.pieces("a\u{7}b") == [.text("ab")], "control characters are left out")
        let long = PocketRemoteTyping.pieces(String(repeating: "a", count: 45))
        suite.expect(long == [.text(String(repeating: "a", count: 20)), .text(String(repeating: "a", count: 20)),
                              .text(String(repeating: "a", count: 5))], "twenty units an event")
        let emoji = PocketRemoteTyping.pieces(String(repeating: "a", count: 19) + "😀")
        suite.expect(emoji == [.text(String(repeating: "a", count: 19)), .text("😀")], "a character is never split")
        suite.expect(PocketRemoteTyping.pieces("").isEmpty, "nothing to type")

        suite.expect(PocketRemoteText.idle(minutes: 1) == "Stopped after 1 minute without input."
                        && PocketRemoteText.idle(minutes: 10) == "Stopped after 10 minutes without input.", "the idle line")
        let lines = [PocketRemoteText.buttonsOff, PocketRemoteText.trackpadOff, PocketRemoteText.screenOff, PocketRemoteText.locked,
                     PocketRemoteText.needsAccessibility, PocketRemoteText.needsScreenRecording, PocketRemoteText.declined,
                     PocketRemoteText.noApp, PocketRemoteText.noKey, PocketRemoteText.stoppedOnMac]
        suite.expect(lines.allSatisfy { !$0.isEmpty && $0.hasSuffix(".") && !$0.contains("—") }, "whole English lines")
        suite.expect(PocketRemoteText.declined == "Declined on the Mac.", "the phone's own words for a no")

        let words = ZenithStrings.pocketRemote(.enUS)
        suite.expect(words.all.allSatisfy { !$0.isEmpty && !$0.contains("—") }, "every row has text, no em dashes")
        suite.expect(AppLanguage.allCases.allSatisfy { ZenithStrings.pocketRemote($0).screen == words.screen },
                     "English in every language")
        suite.expect(SettingsSectionAnchor.zenithPocketRemote.page == .pocket, "the section lands on iPhone & Watch")
        suite.expect(NotchCompactActivity.pocketRemote.title(.enUS) == PocketRemoteIslandText.title
                        && NotchCompactActivity.pocketRemote.module == .controls, "the island's activity")
        suite.expect(!PocketRemoteIslandText.label.isEmpty && !PocketRemoteIslandText.isOn.isEmpty, "the island says so")
    }
}
