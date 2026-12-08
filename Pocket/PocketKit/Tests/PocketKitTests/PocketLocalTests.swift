// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Network
import Testing
@testable import PocketKit

private let relay = PocketRelayConfig(url: URL(string: "https://example.supabase.co")!,
                                      anonKey: "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.c2lnbmF0dXJl")

@Suite struct LocalHandshakeTests {
    let pairing = PocketPairing.make(relay: relay, macName: "Mac")

    private func sessions() throws -> (phone: PocketLocalSession, mac: PocketLocalSession) {
        let p = PocketLocalHandshake.makeNonce(), m = PocketLocalHandshake.makeNonce()
        let helloP = try PocketLocalHandshake.hello(p, from: .phone, pairing: pairing)
        let helloM = try PocketLocalHandshake.hello(m, from: .mac, pairing: pairing)
        #expect(try PocketLocalHandshake.open(helloP, from: .phone, pairing: pairing) == p)
        #expect(try PocketLocalHandshake.open(helloM, from: .mac, pairing: pairing) == m)
        return (PocketLocalHandshake.session(pairing: pairing, phoneNonce: p, macNonce: m, me: .phone),
                PocketLocalHandshake.session(pairing: pairing, phoneNonce: p, macNonce: m, me: .mac))
    }

    @Test func aStrangerCannotSayHello() throws {
        let other = PocketPairing.make(relay: relay, macName: "Mac")
        let hello = try PocketLocalHandshake.hello(PocketLocalHandshake.makeNonce(), from: .phone, pairing: other)
        #expect(throws: PocketLocalError.badHello) { try PocketLocalHandshake.open(hello, from: .phone, pairing: pairing) }
    }

    @Test func aHelloCannotBeBouncedBackAsTheOtherSide() throws {
        let hello = try PocketLocalHandshake.hello(PocketLocalHandshake.makeNonce(), from: .phone, pairing: pairing)
        #expect(throws: PocketLocalError.badHello) { try PocketLocalHandshake.open(hello, from: .mac, pairing: pairing) }
    }

    @Test func framesTravelBothWaysInOrder() throws {
        var (phone, mac) = try sessions()
        var reader = PocketLocalFrameReader()
        for i in 0..<3 {
            let wire = try phone.seal(Data("hi \(i)".utf8), on: .control)
            let frames = try reader.push(wire)
            #expect(frames.count == 1)
            #expect(try mac.open(frames[0].body, on: .control) == Data("hi \(i)".utf8))
        }
        let back = try mac.seal(Data([1, 2, 3]), on: .video)
        let frame = try #require(try reader.push(back).first)
        #expect(frame.channel == .video)
        #expect(try phone.open(frame.body, on: .video) == Data([1, 2, 3]))
    }

    @Test func aRepeatedOrMovedFrameClosesTheLink() throws {
        var (phone, mac) = try sessions()
        var reader = PocketLocalFrameReader()
        let first = try #require(try reader.push(try phone.seal(Data("a".utf8), on: .control)).first)
        _ = try mac.open(first.body, on: .control)
        #expect(throws: PocketLocalError.cannotOpen) { try mac.open(first.body, on: .control) }

        var (phone2, mac2) = try sessions()
        let control = try #require(try reader.push(try phone2.seal(Data("b".utf8), on: .control)).first)
        #expect(throws: PocketLocalError.cannotOpen) { try mac2.open(control.body, on: .video) }
    }

    @Test func eachSessionHasItsOwnKeys() throws {
        var (phone, _) = try sessions()
        var (_, otherMac) = try sessions()
        var reader = PocketLocalFrameReader()
        let frame = try #require(try reader.push(try phone.seal(Data("x".utf8), on: .control)).first)
        #expect(throws: PocketLocalError.cannotOpen) { try otherMac.open(frame.body, on: .control) }
    }

    @Test func theServiceNameSaysNothingAboutTheMac() {
        let named = PocketPairing(relay: relay, pairID: pairing.pairID, key: pairing.key, macName: "Faiz's MacBook")
        #expect(named.localServiceName == pairing.localServiceName)
        #expect(pairing.localServiceName.hasPrefix("zp-"))
        #expect(!pairing.localServiceName.contains("Mac"))
        #expect(PocketPairing.make(relay: relay, macName: "Mac").localServiceName != pairing.localServiceName)
    }
}

@Suite struct LocalFramingTests {
    @Test func framesSplitAnywhereStillArriveWhole() throws {
        let a = PocketLocalFrames.frame(.control, Data("one".utf8))
        let b = PocketLocalFrames.frame(.video, Data(repeating: 7, count: 3000))
        let all = a + b
        var reader = PocketLocalFrameReader()
        var got: [(PocketLocalChannel, Data)] = []
        for byte in all { got += try reader.push(Data([byte])).map { ($0.channel, $0.body) } }
        #expect(got.count == 2)
        #expect(got[0].0 == .control && got[0].1 == Data("one".utf8))
        #expect(got[1].0 == .video && got[1].1.count == 3000)
    }

    @Test func refusesAHugeLength() {
        var reader = PocketLocalFrameReader()
        #expect(throws: PocketLocalError.tooLarge) { try reader.push(Data([0x7f, 0xff, 0xff, 0xff, 1])) }
        var empty = PocketLocalFrameReader()
        #expect(throws: PocketLocalError.tooLarge) { try empty.push(Data([0, 0, 0, 0])) }
    }

    @Test func refusesAnUnknownChannel() {
        var reader = PocketLocalFrameReader()
        #expect(throws: PocketLocalError.unexpectedChannel) { try reader.push(Data([0, 0, 0, 1, 9])) }
    }
}

@Suite struct VideoPacketTests {
    @Test func formatRoundTrips() throws {
        let packet = PocketVideoPacket.format(width: 1920, height: 1244, parameterSets: [Data([1, 2]), Data([3]), Data(repeating: 9, count: 300)])
        #expect(try PocketVideoPacket(decoding: packet.encoded()) == packet)
    }

    @Test func frameRoundTrips() throws {
        let packet = PocketVideoPacket.frame(keyFrame: true, time: 123_456_789_012, data: Data(repeating: 5, count: 5000))
        #expect(try PocketVideoPacket(decoding: packet.encoded()) == packet)
    }

    @Test func truncatedPacketsAreRefused() {
        let encoded = PocketVideoPacket.format(width: 2, height: 2, parameterSets: [Data([1, 2, 3])]).encoded()
        #expect(throws: PocketLocalError.cannotOpen) { try PocketVideoPacket(decoding: encoded.prefix(encoded.count - 1)) }
        #expect(throws: PocketLocalError.cannotOpen) { try PocketVideoPacket(decoding: Data([1, 0, 0])) }
        #expect(throws: PocketLocalError.cannotOpen) { try PocketVideoPacket(decoding: Data()) }
    }
}

@Suite struct RemoteModelTests {
    @Test func streamSizeFitsTheQualityAndStaysEven() {
        let s = pocketStreamSize(width: 1512, height: 982, scale: 2, quality: .balanced)
        #expect(s.width == 1920)
        #expect(s.height % 2 == 0 && s.height == 1246)
        let small = pocketStreamSize(width: 1280, height: 800, scale: 1, quality: .sharp)
        #expect(small.width == 1280 && small.height == 800, "never larger than the display")
        let odd = pocketStreamSize(width: 1001, height: 601, scale: 1, quality: .sharp)
        #expect(odd.width % 2 == 0 && odd.height % 2 == 0)
    }

    @Test func commandsAndRequestsRoundTrip() throws {
        let command = PocketCommand.remote(.shortcut(PocketRemoteKeyPress(.character("4"), [.command, .shift])))
        let data = try JSONEncoder().encode(command)
        #expect(try JSONDecoder().decode(PocketCommand.self, from: data) == command)
        let requests: [PocketLocalRequest] = [
            .input(.move(dx: 1.5, dy: -2)), .input(.scroll(dx: 0, dy: 12, phase: .momentum)),
            .input(.key(PocketRemoteKeyPress(.escape))), .input(.text("halo")), .action(.openApp(bundleID: "com.apple.Safari")),
            .startScreen(PocketScreenRequest(quality: .sharp, fps: 60)), .stopScreen, .keyFrame, .ping,
            .watchTyping(true), .listWindows, .setClipboard("halo"), .getClipboard,
            .input(.hold(.character("w"), down: true)), .input(.holdModifier(.shift, down: false)),
            .action(.placeWindow(.leftHalf)),
            .startScreen(PocketScreenRequest(quality: .saver, fps: 30, window: 42, audio: true)),
        ]
        for request in requests {
            #expect(try PocketLocalCoding.decode(PocketLocalRequest.self, PocketLocalCoding.encode(request)) == request)
        }
    }

    @Test func typingEventsRoundTrip() throws {
        let events: [PocketLocalEvent] = [
            .typing(nil), .typing(PocketTypingFocus(secure: true)),
            .typing(PocketTypingFocus(secure: false, caret: PocketRect(x: 0.25, y: 0.5, width: 0.001, height: 0.02))),
        ]
        for event in events {
            #expect(try PocketLocalCoding.decode(PocketLocalEvent.self, PocketLocalCoding.encode(event)) == event)
        }
    }

    @Test func newerEventsRoundTrip() throws {
        let window = PocketWindow(id: 7, app: "Safari", title: "Apple", width: 1200, height: 800)
        let events: [PocketLocalEvent] = [
            .windowScreen(window: window, width: 1920, height: 1280), .windows([window]),
            .clipboard("x"), .clipboard(nil), .pointer(x: 0.5, y: 0.25),
        ]
        for event in events {
            #expect(try PocketLocalCoding.decode(PocketLocalEvent.self, PocketLocalCoding.encode(event)) == event)
        }
        #expect(window.name == "Safari — Apple")
        #expect(PocketWindow(id: 1, app: "Finder", title: "", width: 1, height: 1).name == "Finder")
    }

    @Test func aMagicPacketWakesTheCard() throws {
        let target = PocketWakeTarget(hardware: "a4:83:e7:01:02:ff", addresses: ["192.168.1.20"])
        let packet = try #require(target.magicPacket)
        #expect(packet.count == 102)
        #expect(packet.prefix(6).allSatisfy { $0 == 0xFF })
        #expect(Array(packet[6..<12]) == [0xA4, 0x83, 0xE7, 0x01, 0x02, 0xFF])
        #expect(Array(packet[96..<102]) == [0xA4, 0x83, 0xE7, 0x01, 0x02, 0xFF])
        #expect(PocketWakeTarget(hardware: "a4-83-e7-01-02-ff", addresses: []).magicPacket == packet)
        #expect(PocketWakeTarget(hardware: "nope", addresses: []).magicPacket == nil)
        #expect(PocketWakeTarget(hardware: "00:00:00:00:00:00", addresses: []).magicPacket == nil)
        var offer = PocketRemoteOffer(buttons: true, trackpad: true, screen: true, wake: target)
        #expect(try JSONDecoder().decode(PocketRemoteOffer.self, from: JSONEncoder().encode(offer)) == offer)
        offer.wake = nil
        let old = Data(#"{"buttons":true,"trackpad":false,"screen":false}"#.utf8)
        #expect(try JSONDecoder().decode(PocketRemoteOffer.self, from: old) == PocketRemoteOffer(buttons: true, trackpad: false, screen: false))
    }

    @Test func unlockAndTheLockTravel() throws {
        for request in [PocketLocalRequest.unlock] {
            #expect(try PocketLocalCoding.decode(PocketLocalRequest.self, PocketLocalCoding.encode(request)) == request)
        }
        for event in [PocketLocalEvent.lock(true), .lock(false)] {
            #expect(try PocketLocalCoding.decode(PocketLocalEvent.self, PocketLocalCoding.encode(event)) == event)
        }
        let offer = PocketRemoteOffer(buttons: true, trackpad: true, screen: false, unlock: true)
        #expect(try JSONDecoder().decode(PocketRemoteOffer.self, from: JSONEncoder().encode(offer)).unlock == true)
        let old = Data(#"{"buttons":true,"trackpad":true,"screen":true}"#.utf8)
        #expect(try JSONDecoder().decode(PocketRemoteOffer.self, from: old).unlock == nil)
    }

    @Test func anUnlockIsTakenFreshAndOnce() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var seen: [UUID: Date] = [:]
        let id = UUID()
        #expect(pocketUnlockIsFresh(id: id, sentAt: now.addingTimeInterval(-5), now: now, seen: &seen))
        #expect(!pocketUnlockIsFresh(id: id, sentAt: now.addingTimeInterval(-5), now: now.addingTimeInterval(1), seen: &seen),
                "the same unlock played back")
        #expect(!pocketUnlockIsFresh(id: UUID(), sentAt: now.addingTimeInterval(-120), now: now, seen: &seen), "too old")
        #expect(!pocketUnlockIsFresh(id: UUID(), sentAt: now.addingTimeInterval(120), now: now, seen: &seen), "from the future")
        #expect(pocketUnlockIsFresh(id: UUID(), sentAt: now.addingTimeInterval(30), now: now, seen: &seen), "a phone clock a bit ahead")
        _ = pocketUnlockIsFresh(id: UUID(), sentAt: now.addingTimeInterval(600), now: now.addingTimeInterval(600), seen: &seen)
        #expect(seen[id] == nil, "old ids are forgotten")
        let command = PocketCommand.unlockMac
        #expect(try JSONDecoder().decode(PocketCommand.self, from: JSONEncoder().encode(command)) == command)
    }

    @Test func anOlderScreenRequestStillReads() throws {
        let old = Data(#"{"quality":"balanced","fps":30}"#.utf8)
        let request = try JSONDecoder().decode(PocketScreenRequest.self, from: old)
        #expect(request.window == nil && !request.wantsAudio)
    }

    @Test func audioRoundTripsAndRefusesNonsense() throws {
        let packet = PocketAudioPacket(sampleRate: 48_000, channels: 2, time: 123_456, samples: Data(repeating: 7, count: 400))
        #expect(try PocketAudioPacket(decoding: packet.encoded()) == packet)
        #expect(packet.frames == 100)
        #expect(throws: PocketLocalError.cannotOpen) { try PocketAudioPacket(decoding: Data([1, 2, 0])) }
        var odd = packet; odd.samples = Data(repeating: 0, count: 3)
        #expect(throws: PocketLocalError.cannotOpen) { try PocketAudioPacket(decoding: odd.encoded()) }
        var slow = packet; slow.sampleRate = 10
        #expect(throws: PocketLocalError.cannotOpen) { try PocketAudioPacket(decoding: slow.encoded()) }
    }

    @Test func aCaretIsPlacedOnTheSharedDisplay() throws {
        // A second display to the right of a 1512-point main one.
        let caret = try #require(PocketRect.normalized(x: 1512 + 960, y: 540, width: 2, height: 20,
                                                       inDisplayX: 1512, y: 0, width: 1920, height: 1080))
        #expect(abs(caret.x - 0.5) < 0.0001 && abs(caret.y - 0.5) < 0.0001)
        #expect(abs(caret.height - 20.0 / 1080) < 0.0001)
        #expect(PocketRect.normalized(x: 100, y: 100, width: 2, height: 20, inDisplayX: 1512, y: 0, width: 1920, height: 1080) == nil,
                "a caret on another display isn't on this one")
        #expect(PocketRect.normalized(x: 0, y: 0, width: 1, height: 1, inDisplayX: 0, y: 0, width: 0, height: 0) == nil)
    }

    @Test func anOlderStateWithoutRemoteStillReads() throws {
        var state = PocketMacState(macName: "Mac")
        state.remote = PocketRemoteOffer(buttons: true, trackpad: false, screen: true, service: "zp-1")
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(PocketMacState.self, from: data).remote == state.remote)
        let old = try JSONEncoder().encode(PocketMacState(macName: "Mac"))
        #expect(try JSONDecoder().decode(PocketMacState.self, from: old).remote == nil)
    }
}

/// The two ends over loopback, as the apps use them (without Bonjour).
@Suite struct LocalConnectionTests {
    final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

    @Test func handshakeThenControlAndVideo() async throws {
        let pairing = PocketPairing.make(relay: relay, macName: "Mac")
        let queue = DispatchQueue(label: "test.local")
        let listener = try NWListener(using: PocketLocalConnection.parameters(), on: .any)
        let macSide = Box<PocketLocalConnection?>(nil)
        let received = Box<[String]>([])
        let video = Box<Data?>(nil)

        let ready: Void = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let finished = Box(false)
            @Sendable func finish(_ error: Error? = nil) {
                guard !finished.value else { return }
                finished.value = true
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
            listener.newConnectionHandler = { raw in
                let mac = PocketLocalConnection(connection: raw, pairing: pairing, me: .mac, queue: queue)
                macSide.value = mac
                mac.onControl = { data in
                    let text = String(decoding: data, as: UTF8.self)
                    received.value.append(text)
                    mac.send(PocketVideoPacket.frame(keyFrame: true, time: 1, data: Data([9])).encoded(), on: .video)
                }
                mac.start()
            }
            listener.stateUpdateHandler = { state in
                guard case .ready = state, let port = listener.port else { return }
                let raw = NWConnection(host: "127.0.0.1", port: port, using: PocketLocalConnection.parameters())
                let phone = PocketLocalConnection(connection: raw, pairing: pairing, me: .phone, queue: queue)
                phone.onState = { state in
                    if state == .ready { phone.send(Data("ping".utf8), on: .control) }
                    if case .closed(let why) = state { finish(PocketLocalError.cannotOpen); _ = why }
                }
                phone.onVideo = { data in
                    video.value = data
                    finish()
                }
                phone.start()
                queue.asyncAfter(deadline: .now() + 5) { finish(PocketLocalError.cannotOpen) }
            }
            listener.start(queue: queue)
        }
        _ = ready
        listener.cancel()
        #expect(received.value == ["ping"])
        #expect(try PocketVideoPacket(decoding: #require(video.value)) == .frame(keyFrame: true, time: 1, data: Data([9])))
    }

    @Test func aStrangerGetsNoAnswer() async throws {
        let pairing = PocketPairing.make(relay: relay, macName: "Mac")
        let stranger = PocketPairing.make(relay: relay, macName: "Mac")
        let queue = DispatchQueue(label: "test.local.stranger")
        let listener = try NWListener(using: PocketLocalConnection.parameters(), on: .any)
        let macs = Box<[PocketLocalConnection]>([])
        let outcome: PocketLocalConnection.State = await withCheckedContinuation { done in
            let finished = Box(false)
            @Sendable func finish(_ s: PocketLocalConnection.State) {
                guard !finished.value else { return }
                finished.value = true
                done.resume(returning: s)
            }
            listener.newConnectionHandler = { raw in
                let mac = PocketLocalConnection(connection: raw, pairing: pairing, me: .mac, queue: queue)
                macs.value.append(mac)
                mac.start()
            }
            listener.stateUpdateHandler = { state in
                guard case .ready = state, let port = listener.port else { return }
                let raw = NWConnection(host: "127.0.0.1", port: port, using: PocketLocalConnection.parameters())
                let phone = PocketLocalConnection(connection: raw, pairing: stranger, me: .phone, queue: queue)
                phone.onState = { state in if state == .ready || state != .handshaking { finish(state) } }
                phone.start()
                queue.asyncAfter(deadline: .now() + 1.5) { finish(.handshaking) }
            }
            listener.start(queue: queue)
        }
        listener.cancel()
        #expect(outcome != .ready)
    }

    /// The server as Zenith runs it, holding its own connections: nothing
    /// else keeps one alive between its first byte and the handshake.
    @Test func theServerAnswersAPhoneOnItsOwn() async throws {
        let pairing = PocketPairing.make(relay: relay, macName: "Mac")
        let queue = DispatchQueue(label: "test.local.server")
        let server = PocketLocalServer(pairing: pairing, queue: queue)
        let welcomed = Box(false)
        server.onConnection = { mac in mac.send(Data("welcome".utf8), on: .control) }
        server.start()
        defer { server.stop() }
        var port: UInt16?
        for _ in 0..<50 where port == nil {
            try await Task.sleep(for: .milliseconds(100))
            port = queue.sync { server.port }
        }
        let listening = try #require(port)
        let phoneSide = Box<PocketLocalConnection?>(nil)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let finished = Box(false)
            @Sendable func finish() {
                guard !finished.value else { return }
                finished.value = true
                done.resume()
            }
            queue.async {
                let raw = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: listening)!,
                                       using: PocketLocalConnection.parameters())
                let phone = PocketLocalConnection(connection: raw, pairing: pairing, me: .phone, queue: queue)
                phoneSide.value = phone
                phone.onControl = { data in
                    welcomed.value = String(decoding: data, as: UTF8.self) == "welcome"
                    finish()
                }
                phone.onState = { state in if case .closed = state { finish() } }
                phone.start()
                queue.asyncAfter(deadline: .now() + 5) { finish() }
            }
        }
        #expect(welcomed.value, "the Mac answered the hello and spoke first after it")
    }
}
