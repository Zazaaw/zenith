// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Pocket Deck on the Mac on fixed inputs: what each key does,
/// what a locked Mac still does, which links open, and editing the deck
/// (folders, order, copies, limits).
enum PocketDeckMacTests {
    static func run(_ suite: TestSuite) {
        suite.run("pocket-deck-plan") { plan(suite) }
        suite.run("pocket-deck-edit") { edit(suite) }
        suite.run("pocket-deck-words") { words(suite) }
        suite.run("pocket-deck-soundboard") { soundboard(suite) }
        suite.run("pocket-deck-pictures") { pictures(suite) }
        suite.run("pocket-deck-v2") { deckTwo(suite) }
    }

    /// Zenith fork: Key Logic, multi-actions, dials and profiles.
    private static func deckTwo(_ suite: TestSuite) {
        let song = PocketDeckKey(id: "s", title: "", icon: .symbol("star"), action: .remote(.playPause),
                                 hold: .remote(.next), doubleTap: .remote(.previous))
        func gesture(_ g: PocketDeckGesture, _ key: PocketDeckKey = song, locked: Bool = false) -> PocketDeckStep {
            PocketDeckRules.plan(key, gesture: g, enabled: true, locked: locked, now: now, fileExists: { _ in true })
        }
        suite.expect(gesture(.tap) == .remote(.playPause) && gesture(.hold) == .remote(.next),
                     "a tap and a hold do each their own")
        suite.expect(gesture(.hold, key(.keepAwake)) == .command(.keepAwake(minutes: 0)), "a key without a hold does its tap")

        let steps = plan(.multi([.muteMic, .pause(milliseconds: 300), .openURL("https://example.com")]))
        suite.expect(steps == .sequence([.command(.muteMic(true)), .wait(300), .open(URL(string: "https://example.com")!)]),
                     "a multi-action's steps in order, pauses kept")
        suite.expect(plan(.multi([.muteMic, .openURL("javascript:alert(1)")])) == .refuse(PocketDeckRules.badLink),
                     "one step that can't run stops all of them first")
        suite.expect(plan(.multi([])) == .refuse(PocketDeckRules.noSteps), "a multi-action without steps says so")
        suite.expect(plan(.multi([.folder([])])) == .refuse(PocketDeckRules.badSteps), "no folders inside")
        suite.expect(plan(.multi(Array(repeating: .muteMic, count: PocketDeckAction.maxSteps + 1))) == .refuse(PocketDeckRules.badSteps),
                     "twelve steps at most")
        suite.expect(plan(.pause(milliseconds: 99_999)) == .wait(PocketDeckDial.maxPause), "a pause five seconds at most")
        suite.expect(plan(.multi([.muteMic, .openURL("https://example.com")]), locked: true) == .refuse(PocketDeckRules.locked),
                     "a locked Mac runs a multi-action only when it would run every step")

        func dial(_ d: PocketDeckDial, _ steps: Int, locked: Bool = false) -> PocketDeckStep {
            PocketDeckRules.plan(dial: key(.dial(d)), steps: steps, enabled: true, locked: locked)
        }
        suite.expect(dial(.volume, 3) == .sequence(Array(repeating: .remote(.volumeUp), count: 3)), "volume turned up three")
        suite.expect(dial(.volume, -2) == .sequence(Array(repeating: .remote(.volumeDown), count: 2)), "and down two")
        suite.expect(dial(.zoom, 99) == .sequence(Array(repeating: .remote(.shortcut(PocketRemoteKeyPress(.character("="), [.command]))),
                                                         count: PocketDeckDial.maxSteps)), "a turn sends twelve steps at most")
        suite.expect(dial(.history, -1) == .sequence([.remote(.shortcut(PocketRemoteKeyPress(.character("z"), [.command])))]),
                     "left on the history dial undoes")
        suite.expect(dial(.arrows, 1, locked: true) == .refuse(PocketDeckRules.locked) && dial(.volume, 1, locked: true) != .refuse(PocketDeckRules.locked),
                     "a locked Mac turns volume, never keystrokes")
        suite.expect(PocketDeckRules.plan(dial: key(.keepAwake), steps: 1, enabled: true, locked: false) == .refuse(PocketDeckRules.notADial),
                     "only a dial turns")
        suite.expect(plan(.dial(.volume)) == .refuse(PocketDeckRules.turnIt), "a dial tapped says to turn it")

        var deck = PocketDeck(keys: [key(.keepAwake, "top")])
        let profile = deck.addProfile(bundleID: "com.figma.Desktop", name: "Figma")
        suite.expect(profile != nil && deck.addProfile(bundleID: "com.figma.Desktop", name: "Figma") == profile,
                     "one profile per app")
        suite.expect(deck.insert(key(.muteMic, "inside"), in: profile) && deck.keys(in: profile).map(\.id) == ["inside"],
                     "keys go into a profile as into a folder")
        suite.expect(!deck.insert(key(.folder([]), "f"), in: profile), "a folder never goes into a profile")
        suite.expect(deck.folder(holding: "inside") == profile && deck.key("inside") != nil, "a profile's key is found")
        deck.update("inside") { $0.title = "Mic" }
        suite.expect(deck.key("inside")?.title == "Mic", "and changed")
        suite.expect(deck.withoutIcons.profiles.count == 1, "the saved deck keeps its profiles")
        deck.removeProfile(profile ?? "")
        suite.expect(deck.profiles.isEmpty && deck.key("inside") == nil, "a profile goes with its keys")
    }

    private static func pictures(_ suite: TestSuite) {
        suite.expect(PocketDeckPictureRules.isName("p-0123abcd"), "a picture's name")
        suite.expect(!PocketDeckPictureRules.isName("../x") && !PocketDeckPictureRules.isName("a/b")
                     && !PocketDeckPictureRules.isName("") && !PocketDeckPictureRules.isName("P-1"), "never a path")
        let one = PocketDeckPictureRules.name(for: Data([1, 2, 3]))
        suite.expect(one == PocketDeckPictureRules.name(for: Data([1, 2, 3])) && one.count == 18 && PocketDeckPictureRules.isName(one),
                     "the same picture, the same name")
        suite.expect(one != PocketDeckPictureRules.name(for: Data([3, 2, 1])), "another picture, another name")
    }

    private static func soundboard(_ suite: TestSuite) {
        let sound = PocketDeckSound(file: "HiHuu.mp3", duration: 0.8)
        suite.expect(plan(.soundboard(sound)) == .sound(sound), "a sound plays")
        suite.expect(plan(.soundboard(sound), locked: true) == .sound(sound), "even on a locked Mac")
        suite.expect(plan(.stopSounds) == .stopSounds, "and all stop")
        suite.expect(plan(.soundboard(PocketDeckSound(file: "../etc/passwd"))) == .refuse(PocketSoundboardText.missing),
                     "nothing outside Zenith's sound folder")
        suite.expect(!PocketSoundboardRules.isFileName(".hidden") && !PocketSoundboardRules.isFileName("a/b.mp3")
                     && !PocketSoundboardRules.isFileName(""), "plain names only")
        suite.expect(PocketSoundboardRules.isFileName("Prikitiw.mp3"), "a plain name")
        let taken: Set<String> = ["FAHHH.mp3", "FAHHH 2.mp3"]
        suite.expect(PocketSoundboardRules.fileName(for: "FAHHH.MP3", exists: { taken.contains($0) }) == "FAHHH 3.mp3",
                     "numbered when taken")
        suite.expect(PocketSoundboardRules.fileName(for: "a/b:c.wav", exists: { _ in false }) == "a-b-c.wav", "made plain")
        let keys = PocketSoundboardRules.folderKeys([(title: "HiHuu", sound: sound), (title: "Bruh", sound: sound)])
        suite.expect(keys.count == 3 && keys[0].action == .stopSounds && keys[1].title == "HiHuu", "Stop all first")
        let deck = PocketDeck(keys: [PocketDeckKey(id: "board", title: "Soundboard", icon: .symbol("waveform"), action: .folder(keys))])
        suite.expect(deck.isSoundboard("board"), "an imported folder is a soundboard")
        suite.expect(PocketDeckText.action(.soundboard(sound)) == "Soundboard, HiHuu", "its name in the editor")
    }

    private static let now = PocketDeckNow(micMuted: false, awake: false, timerRunning: false, settings: ["mechakey": true])

    private static func key(_ action: PocketDeckAction, _ id: String = "k", title: String = "") -> PocketDeckKey {
        PocketDeckKey(id: id, title: title, icon: .symbol("star"), action: action)
    }

    private static func plan(_ action: PocketDeckAction, title: String = "", locked: Bool = false,
                             now: PocketDeckNow = now, exists: Bool = true) -> PocketDeckStep {
        PocketDeckRules.plan(key(action, title: title), enabled: true, locked: locked, now: now, fileExists: { _ in exists })
    }

    private static func plan(_ suite: TestSuite) {
        suite.expect(PocketDeckRules.plan(key(.keepAwake), enabled: false, locked: false, now: now, fileExists: { _ in true })
                     == .refuse(PocketDeckRules.off), "nothing while Deck is off")
        suite.expect(PocketDeckRules.plan(nil, enabled: true, locked: false, now: now, fileExists: { _ in true })
                     == .refuse(PocketDeckRules.unknownKey), "a key the Mac doesn't have does nothing")
        suite.expect(plan(.remote(.volumeUp)) == .remote(.volumeUp), "Remote's buttons as they are")
        suite.expect(plan(.keepAwake) == .command(.keepAwake(minutes: 0)), "keep-awake on until off")
        var awake = now; awake.awake = true
        suite.expect(plan(.keepAwake, now: awake) == .command(.keepAwake(minutes: nil)), "and off when on")
        suite.expect(plan(.muteMic) == .command(.muteMic(true)), "the mic muted")
        var muted = now; muted.micMuted = true
        suite.expect(plan(.muteMic, now: muted) == .command(.muteMic(false)), "and back on")
        var noMic = now; noMic.micMuted = nil
        suite.expect(plan(.muteMic, now: noMic) == .refuse(PocketDeckRules.micOff), "not without Mic Mute")
        suite.expect(plan(.timer(minutes: 25), title: "Focus") == .command(.timer(minutes: 25, label: "Focus")), "the timer starts")
        var timing = now; timing.timerRunning = true
        suite.expect(plan(.timer(minutes: 25), now: timing) == .command(.timer(minutes: nil, label: nil)), "and stops")
        suite.expect(plan(.setting(id: "mechakey")) == .command(.setSetting(id: "mechakey", on: false)), "a setting flips")
        suite.expect(plan(.setting(id: "zenithPocketRemoteUnlock")) == .refuse(PocketDeckRules.unknownSetting),
                     "only the settings the phone may switch")
        suite.expect(plan(.copyText("hi")) == .command(.sendText("hi")), "copying goes through the clipboard's own path")
        suite.expect(plan(.typeText("hi")) == .type("hi"), "typing")
        suite.expect(plan(.typeText("")) == .refuse(PocketDeckRules.emptyText), "no empty text")
        suite.expect(plan(.typeText(String(repeating: "a", count: 4_001))) == .refuse(PocketDeckRules.longText), "nor a book")
        suite.expect(plan(.runShortcut(name: " Morning ")) == .shortcut("Morning"), "a Shortcut by its name")
        suite.expect(plan(.runShortcut(name: "  ")) == .refuse(PocketDeckRules.noShortcut), "not without one")
        suite.expect(plan(.openFile(path: "/tmp/x")) == .openFile("/tmp/x"), "a file that's there")
        suite.expect(plan(.openFile(path: "/tmp/x"), exists: false) == .refuse(PocketDeckRules.missingFile), "not one that's gone")
        suite.expect(plan(.workspace(id: "w")) == .command(.openWorkspace(id: "w")), "a workspace")
        suite.expect(plan(.claude) == .refuse(PocketDeckRules.onPhone), "Claude opens on the phone")
        suite.expect(plan(.folder([])) == .refuse(PocketDeckRules.onPhone), "and folders too")
        suite.expect(plan(.unsupported) == .refuse(PocketDeckRules.newer), "a newer key says so")

        // Locked.
        suite.expect(plan(.remote(.playPause), locked: true) == .remote(.playPause), "the music while locked")
        suite.expect(plan(.muteMic, locked: true) == .command(.muteMic(true)), "the mic while locked")
        suite.expect(plan(.typeText("pw"), locked: true) == .refuse(PocketDeckRules.locked), "no typing into a locked Mac")
        suite.expect(plan(.openURL("https://a.b"), locked: true) == .refuse(PocketDeckRules.locked), "nor links")

        // Links.
        suite.expect(PocketDeckRules.url("https://figma.com") != nil, "the web")
        suite.expect(PocketDeckRules.url("figma://file/abc") != nil, "an app's scheme")
        suite.expect(PocketDeckRules.url("http://localhost:3000") != nil, "a dev server")
        suite.expect(PocketDeckRules.url("https://") == nil, "not a bare scheme")
        suite.expect(PocketDeckRules.url("file:///etc/passwd") == nil, "never a file link")
        suite.expect(PocketDeckRules.url("javascript:alert(1)") == nil, "nor a script")
        suite.expect(PocketDeckRules.url("") == nil && PocketDeckRules.url("nothing") == nil, "nor words")
    }

    private static func edit(_ suite: TestSuite) {
        var deck = PocketDeck(keys: [key(.keepAwake, "a"), key(.folder([key(.muteMic, "f1")]), "f"), key(.claude, "c")])
        suite.expect(deck.keys(in: "f").map(\.id) == ["f1"], "a folder's keys")
        suite.expect(deck.folder(holding: "f1") == "f" && deck.folder(holding: "a") == nil, "where a key is")
        suite.expect(deck.insert(key(.keepAwake, "f2"), in: "f"), "a key into a folder")
        suite.expect(!deck.insert(key(.folder([]), "ff"), in: "f"), "but no folder in a folder")
        suite.expect(deck.keys(in: "f").map(\.id) == ["f1", "f2"], "added at the end")
        deck.move("c", before: "a")
        suite.expect(deck.keys.map(\.id) == ["c", "a", "f"], "moved before")
        deck.move("c", before: "f")
        suite.expect(deck.keys.map(\.id) == ["a", "f", "c"], "moved after, where it was dropped")
        deck.move("a", before: nil)
        suite.expect(deck.keys.map(\.id) == ["f", "c", "a"], "moved to the end")
        deck.move("f2", before: "f1")
        suite.expect(deck.keys(in: "f").map(\.id) == ["f2", "f1"], "inside a folder too")
        deck.update("f1") { $0.title = "Mic"; $0.id = "changed" }
        suite.expect(deck.key("f1")?.title == "Mic", "changed in place, its id kept")
        let copy = deck.duplicate("f")
        suite.expect(copy != nil && copy != "f" && deck.keys.count == 4, "a copy")
        if let copy {
            suite.expect(deck.keys.firstIndex { $0.id == copy } == 1, "right after the key")
            let inside = deck.keys(in: copy).map(\.id)
            suite.expect(inside.count == 2 && !inside.contains("f1") && !inside.contains("f2"), "with fresh ids inside")
        }
        deck.remove("f2")
        suite.expect(deck.keys(in: "f").map(\.id) == ["f1"], "removed from its folder")
        var full = PocketDeck(keys: (0..<PocketDeck.maxKeys).map { key(.keepAwake, "k\($0)") })
        suite.expect(!full.insert(key(.keepAwake, "one more"), in: nil), "no more than the limit")
        var withIcons = PocketDeck(keys: [key(.keepAwake)], icons: ["x": Data([1])])
        withIcons = withIcons.withoutIcons
        suite.expect(withIcons.icons.isEmpty, "the file keeps no icons")
        let seed = PocketDeckSeed.deck
        suite.expect(seed.keys.count == PocketDeckLayout.upright.perPage, "the first deck fills one page")
        suite.expect(Set(seed.keys.map(\.id)).count == seed.keys.count, "with ids of their own")
    }

    private static func words(_ suite: TestSuite) {
        suite.expect(PocketDeckText.shortcut(PocketRemoteKeyPress(.character("e"), [.command, .shift])) == "⇧⌘E", "menu order")
        suite.expect(PocketDeckText.shortcut(PocketRemoteKeyPress(.left, [.control, .option])) == "⌃⌥←", "arrows")
        suite.expect(PocketDeckText.shortcut(PocketRemoteKeyPress(.function(5))) == "F5", "function keys")
        suite.expect(PocketDeckText.action(.timer(minutes: 25)) == "Timer for 25 min", "what a key does")
        suite.expect(PocketDeckText.remoteName(.lockScreen) == "Lock screen", "Remote's names")
        suite.expect(SettingsSectionAnchor.zenithPocketDeck.page == .pocket, "the section lands on iPhone & Watch")
    }
}
