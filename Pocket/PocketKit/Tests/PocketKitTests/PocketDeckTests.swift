// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketDeckTests {
    private func key(_ id: String, _ action: PocketDeckAction, title: String = "") -> PocketDeckKey {
        PocketDeckKey(id: id, title: title, icon: .symbol("star"), action: action)
    }

    private var sample: PocketDeck {
        PocketDeck(keys: [
            key("figma", .remote(.openApp(bundleID: "com.figma.Desktop")), title: "Figma"),
            key("export", .remote(.shortcut(PocketRemoteKeyPress(.character("e"), [.command, .shift]))), title: "Export"),
            key("dev", .folder([
                key("code", .remote(.openApp(bundleID: "com.microsoft.VSCode")), title: "Code"),
                key("local", .openURL("http://localhost:3000")),
            ]), title: "Dev"),
        ], icons: ["com.figma.Desktop": Data([1, 2, 3])])
    }

    @Test func roundTrips() throws {
        let deck = sample
        let data = try JSONEncoder().encode(PocketDeckBox(deck: deck))
        let back = try JSONDecoder().decode(PocketDeckBox.self, from: data)
        #expect(back.deck == deck)
        #expect(back.hash == deck.hash)
    }

    @Test func hashFollowsTheKeys() {
        var deck = sample
        let before = deck.hash
        #expect(before == sample.hash)
        deck.keys[0].title = "Figma!"
        #expect(deck.hash != before)
    }

    @Test func findsKeysInFolders() {
        let deck = sample
        #expect(deck.key("local")?.action == .openURL("http://localhost:3000"))
        #expect(deck.folder("dev")?.count == 2)
        #expect(deck.folder("figma") == nil)
        #expect(deck.allKeys.map(\.id) == ["figma", "export", "dev", "code", "local"])
        #expect(deck.appIcons.isEmpty)
        var withApp = deck
        withApp.keys[0].icon = .app("com.figma.Desktop")
        #expect(withApp.appIcons == ["com.figma.Desktop"])
    }

    @Test func aKeyFromANewerMacStillReads() throws {
        let json = #"{"keys":[{"id":"a","title":"New","icon":{"symbol":{"_0":"star"}},"tint":"blue","action":{"teleport":{}}},"#
            + #"{"id":"b","title":"Old","icon":{"hologram":{}},"action":{"keepAwake":{}}}]}"#
        let deck = try JSONDecoder().decode(PocketDeck.self, from: Data(json.utf8))
        #expect(deck.keys.count == 2)
        #expect(deck.keys[0].action == .unsupported)
        #expect(deck.keys[0].action.isOnPhone)
        #expect(deck.keys[1].icon == .symbol("questionmark"))
        #expect(deck.keys[1].tint == "slate")
        #expect(deck.keys[1].action == .keepAwake)
    }

    @Test func pages() {
        let keys = (0..<14).map { key("k\($0)", .keepAwake) }
        let upright = PocketDeckPaging.pages(keys, layout: .upright)
        #expect(upright.map(\.count) == [12, 2])
        let side = PocketDeckPaging.pages(keys, layout: .side)
        #expect(side.map(\.count) == [14])
        let folder = PocketDeckPaging.pages(keys, layout: .upright, inFolder: true)
        #expect(folder.map(\.count) == [12, 4])
        #expect(folder.allSatisfy { $0.first == .back })
        #expect(PocketDeckPaging.pages([], layout: .upright) == [[]])
        #expect(PocketDeckPaging.pages([], layout: .side, inFolder: true) == [[.back]])
        #expect(PocketDeckPaging.page(of: "k12", in: keys, layout: .upright) == 1)
        #expect(PocketDeckPaging.page(of: "k12", in: keys, layout: .side) == 0)
        #expect(PocketDeckPaging.page(of: "k11", in: keys, layout: .upright, inFolder: true) == 1)
    }

    @Test func liveFaces() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var state = PocketMacState(macName: "Mac")
        var song = PocketMacState.NowPlaying(title: "To the Bone", artist: "Pamungkas", playing: true, elapsed: 60, duration: 240)
        song.album = nil
        state.nowPlaying = song
        state.sound = PocketSound(volume: 40, muted: false, micMuted: true)
        state.awakeUntil = now.addingTimeInterval(90 * 60)
        state.tools = PocketTools(workspaces: [.init(id: "w1", name: "Code")],
                                  timer: .init(label: "Focus", endsAt: now.addingTimeInterval(760)),
                                  devServers: [.init(port: 3000, process: "node")])
        state.settings = PocketMacSettings(toggles: [.init(id: "mechakey", title: "Mechakey", detail: "", symbol: "keyboard", tint: "amber", on: true)])
        state.questions = [.init(id: "q", project: "zenith", tool: "Bash", detail: "ls", askedAt: now)]

        func face(_ action: PocketDeckAction, _ title: String = "") -> PocketDeckFace {
            PocketDeckPresentation.face(key("x", action, title: title), state: state, now: now)
        }
        let play = face(.remote(.playPause))
        #expect(play.title == "To the Bone")
        #expect(play.detail == "Pamungkas")
        #expect(play.symbol == "pause.fill")
        #expect(play.progress == 0.25)
        #expect(face(.remote(.volumeUp)).detail == "40%")
        let mic = face(.muteMic)
        #expect(mic.title == "Mic off")
        #expect(mic.alert)
        #expect(face(.keepAwake).detail == "1h 30m left")
        let timer = face(.timer(minutes: 25))
        #expect(timer.title == "12:40")
        #expect(timer.detail == "Focus")
        #expect(face(.setting(id: "mechakey")).on == true)
        #expect(face(.setting(id: "mechakey")).title == "Mechakey")
        #expect(face(.workspace(id: "w1")).title == "Code")
        #expect(face(.workspace(id: "gone")).detail == "not on the Mac")
        #expect(face(.openURL("http://localhost:3000")).detail == "up")
        #expect(face(.openURL("http://127.0.0.1:5173")).detail == "down")
        #expect(face(.openURL("https://figma.com"), "Figma").detail == nil)
        let claude = face(.claude)
        #expect(claude.detail == "1 question")
        #expect(claude.alert)
        #expect(face(.folder([key("a", .keepAwake)]), "Dev").detail == "1 key")

        state.nowPlaying = nil
        state.tools?.timer = nil
        state.awakeUntil = .distantFuture
        #expect(face(.remote(.playPause)).detail == "nothing playing")
        #expect(face(.timer(minutes: 25)).detail == "25 min")
        #expect(face(.keepAwake).detail == "until off")
        // A title of its own wins over the live one where there is one.
        #expect(face(.keepAwake, "Coffee").title == "Coffee")
    }

    @Test func clock() {
        #expect(PocketDeckPresentation.clock(59.2) == "1:00")
        #expect(PocketDeckPresentation.clock(3_900) == "1:05:00")
        #expect(PocketDeckPresentation.localPort("http://localhost") == nil)
        #expect(PocketDeckPresentation.localPort("http://localhost:8080/x") == 8080)
    }

    @Test func commandRoundTrips() throws {
        let data = try JSONEncoder().encode(PocketCommand.deck(key: "abc"))
        #expect(try JSONDecoder().decode(PocketCommand.self, from: data) == .deck(key: "abc"))
    }
}

@Suite struct PocketDeckSentenceTests {
    @Test func sentences() {
        #expect(PocketDeckPresentation.sentence(keys: nil, deckOn: false, heard: false, locked: false).value == "your Mac")
        #expect(PocketDeckPresentation.sentence(keys: 3, deckOn: false, heard: true, locked: false).value == "off")
        #expect(PocketDeckPresentation.sentence(keys: nil, deckOn: true, heard: true, locked: false).tone == .info)
        #expect(PocketDeckPresentation.sentence(keys: 0, deckOn: true, heard: true, locked: false).value == "empty")
        #expect(PocketDeckPresentation.sentence(keys: 12, deckOn: true, heard: true, locked: false).value == "12 keys")
        #expect(PocketDeckPresentation.sentence(keys: 1, deckOn: true, heard: true, locked: true).tone == .attention)
        let deck = PocketDeck(keys: [
            PocketDeckKey(title: "a", icon: .symbol("a"), action: .keepAwake),
            PocketDeckKey(title: "f", icon: .symbol("f"), action: .folder([PocketDeckKey(title: "b", icon: .symbol("b"), action: .muteMic)])),
        ])
        #expect(PocketDeckPresentation.keyCount(deck) == 2)
    }
}

@Suite struct PocketSoundboardTests {
    private func key(_ id: String, _ action: PocketDeckAction) -> PocketDeckKey {
        PocketDeckKey(id: id, title: id, icon: .symbol("waveform"), action: action)
    }

    @Test func aFolderWithSoundsIsASoundboard() {
        let deck = PocketDeck(keys: [
            key("board", .folder([key("stop", .stopSounds), key("hihuu", .soundboard(.init(file: "hihuu.mp3", duration: 0.8)))])),
            key("dev", .folder([key("code", .keepAwake)])),
        ])
        #expect(deck.isSoundboard("board"))
        #expect(!deck.isSoundboard("dev"))
        #expect(!deck.isSoundboard("nothing"))
    }

    @Test func pads() {
        let keys = (0..<45).map { key("s\($0)", .soundboard(.init(file: "\($0).mp3"))) }
        let pages = PocketDeckPaging.pages(keys, layout: .pads, inFolder: true)
        #expect(pages.map(\.count) == [20, 20, 8])
    }

    @Test func soundFaces() {
        let now = Date(timeIntervalSince1970: 100)
        var state = PocketMacState(macName: "Mac")
        let sound = key("fah", .soundboard(.init(file: "fah.mp3", duration: 2)))
        #expect(PocketDeckPresentation.face(sound, state: state, now: now).detail == "2.0s")
        state.soundboard = PocketSoundboardState(onMic: true, playing: [.init(key: "fah", startedAt: now.addingTimeInterval(-1), duration: 2)])
        let playing = PocketDeckPresentation.face(sound, state: state, now: now)
        #expect(playing.progress == 0.5)
        #expect(playing.symbol == "stop.fill")
        let stop = PocketDeckPresentation.face(key("", .stopSounds), state: state, now: now)
        #expect(stop.detail == "1 playing")
        #expect(stop.alert)
        let data = try? JSONEncoder().encode(PocketCommand.soundboard(open: true))
        #expect(data.flatMap { try? JSONDecoder().decode(PocketCommand.self, from: $0) } == .soundboard(open: true))
    }
}

@Suite struct PocketDeckPictureTests {
    private func picture(_ size: Int, _ byte: UInt8 = 1) -> Data { Data(repeating: byte, count: size) }

    @Test func boxesStayUnderTheLimitInNameOrder() {
        var pictures: [String: Data] = [:]
        for index in 0..<120 { pictures[String(format: "p-%03d", index)] = picture(4_000, UInt8(index % 250)) }
        let boxes = PocketDeckPictures.split(pictures)
        #expect(boxes.count == 4)
        #expect(boxes.allSatisfy { $0.pictures.values.reduce(0) { $0 + $1.count } <= PocketDeckPictures.maxBytes })
        #expect(boxes.reduce(0) { $0 + $1.pictures.count } == 120)
        // The same pictures, the same boxes.
        #expect(PocketDeckPictures.split(pictures).map(\.hash) == boxes.map(\.hash))
        #expect(boxes[0].pictures.keys.sorted().first == "p-000")
    }

    @Test func tooBigOrTooManyAreLeftOut() {
        #expect(PocketDeckPictures.split(["huge": picture(PocketDeckPictures.maxPictureBytes + 1)]).isEmpty)
        var many: [String: Data] = [:]
        for index in 0..<400 { many[String(format: "p-%03d", index)] = picture(20_000) }
        #expect(PocketDeckPictures.split(many).count == PocketDeckPictures.maxBoxes)
    }

    @Test func picturesAreNamedAndRead() throws {
        let deck = PocketDeck(keys: [
            PocketDeckKey(id: "a", title: "HiHuu", icon: .picture("p-1"), action: .soundboard(.init(file: "HiHuu.mp3"))),
            PocketDeckKey(id: "b", title: "Mute", icon: .symbol("mic"), action: .muteMic),
        ], pictureSets: ["abc"])
        #expect(deck.pictureNames == ["p-1"])
        let back = try JSONDecoder().decode(PocketDeck.self, from: JSONEncoder().encode(deck))
        #expect(back == deck)
        // A deck from before pictures reads with none.
        let old = try JSONDecoder().decode(PocketDeck.self, from: Data(#"{"keys":[],"icons":{}}"#.utf8))
        #expect(old.pictureSets.isEmpty)
    }
}
