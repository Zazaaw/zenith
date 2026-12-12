// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation
import Testing
@testable import PocketKit

private let relay = PocketRelayConfig(url: URL(string: "https://abc.supabase.co")!, anonKey: "a.b.c")
private let pairing = PocketPairing(relay: relay, pairID: Data(repeating: 1, count: 32), key: Data(repeating: 2, count: 32),
                                    macName: "Mac")

@Suite struct PocketFilesTests {
    @Test func pieces() {
        #expect(PocketFiles.pieceCount(size: 0, pieceSize: 8) == 1)
        #expect(PocketFiles.pieceCount(size: 8, pieceSize: 8) == 1)
        #expect(PocketFiles.pieceCount(size: 9, pieceSize: 8) == 2)
        let transfer = PocketFileTransfer(name: "a.mov", size: 20, pieceSize: 8)
        #expect(transfer.pieces == 3)
        #expect(transfer.range(of: 0) == 0..<8 && transfer.range(of: 2) == 16..<20)
        #expect(transfer.isValid)
        var bad = transfer
        bad.pieces = 2
        #expect(!bad.isValid)
        #expect(!PocketFileTransfer(name: "", size: 1).isValid)
        #expect(!PocketFileTransfer(name: "big", size: PocketFiles.maxBytes + 1).isValid)
    }

    @Test func sealing() throws {
        let sealer = PocketPieceSealer(pairing: pairing)
        let transfer = PocketFileTransfer(name: "a.txt", size: 12, pieceSize: 8)
        let first = Data("12345678".utf8), second = Data("abcd".utf8)
        let sealed0 = try sealer.seal(first, of: transfer, index: 0)
        let sealed1 = try sealer.seal(second, of: transfer, index: 1)
        #expect(try sealer.open(sealed0, of: transfer, index: 0) == first)
        #expect(try sealer.open(sealed1, of: transfer, index: 1) == second)
        // Swapped pieces, another transfer, another key: refused.
        #expect(throws: PocketSealError.self) { try sealer.open(sealed0, of: transfer, index: 1) }
        let other = PocketFileTransfer(name: "a.txt", size: 12, pieceSize: 8)
        #expect(throws: PocketSealError.self) { try sealer.open(sealed0, of: other, index: 0) }
        let stranger = PocketPieceSealer(key: SymmetricKey(size: .bits256))
        #expect(throws: PocketSealError.self) { try stranger.open(sealed0, of: transfer, index: 0) }
        // A piece of the wrong length for its place is refused even when sealed right.
        let short = try sealer.seal(Data("123".utf8), of: transfer, index: 0)
        #expect(throws: PocketSealError.self) { try sealer.open(short, of: transfer, index: 0) }
    }

    @Test func objects() {
        let id = UUID(uuidString: "6BA7B810-9DAD-11D1-80B4-00C04FD430C8")!
        #expect(pairing.filesFolder.count == 64 && pairing.filesFolder.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(pairing.fileObject(id, piece: 3) == "\(pairing.filesFolder)/6ba7b810-9dad-11d1-80b4-00c04fd430c8-3")
        #expect(pairing.filesFolder != pairing.macBoxID)
    }

    @Test func names() {
        #expect(PocketFiles.safeName("../../etc/passwd") == "passwd")
        #expect(PocketFiles.safeName(".hidden") == "hidden")
        #expect(PocketFiles.safeName("a\u{0}b.txt") == "ab.txt")
        #expect(PocketFiles.safeName("   ") == "File")
        #expect(PocketFiles.safeName("Report: final.pdf") == "final.pdf")
        let taken: Set = ["a.pdf", "a 2.pdf"]
        #expect(PocketFiles.available("a.pdf", exists: taken.contains) == "a 3.pdf")
        #expect(PocketFiles.available("b.pdf", exists: taken.contains) == "b.pdf")
        #expect(PocketFiles.available("notes", exists: { $0 == "notes" }) == "notes 2")
    }

    @Test func listing() throws {
        let json = """
        [{"name":"x-0","id":"1","created_at":"2026-12-01T10:00:00.000+00:00"},
         {"name":"sub","id":null}]
        """
        let objects = try PocketFileStore.parseList(Data(json.utf8), folder: "f")
        #expect(objects.count == 1 && objects[0].name == "f/x-0" && objects[0].createdAt != nil)
        #expect(throws: PocketRelayError.self) { try PocketFileStore.parseList(Data("{}".utf8), folder: "f") }
        let page = PocketFolderListing(path: "/", name: "Mac", parent: nil, entries: [], page: 0,
                                       total: PocketFiles.pageSize + 1, favorite: false)
        #expect(page.hasMore)
    }

    @Test func messages() throws {
        let sealer = PocketSealer(pairing: pairing)
        let transfer = PocketFileTransfer(name: "clip.mov", size: 30 << 20, type: "com.apple.quicktime-movie")
        let command = PocketEnvelope(from: .phone, body: PocketLive.command(.files(.deliver(transfer, folder: "/Users/f/Desktop"))))
        let opened = try sealer.open(try sealer.seal(command, purpose: PocketPurpose.live), as: PocketLive.self,
                                     purpose: PocketPurpose.live)
        #expect(opened.body == command.body)
        let reply = PocketLive.files(PocketFilesReply(request: command.id, body: .sending(transfer)))
        let back = try sealer.open(try sealer.seal(PocketEnvelope(from: .mac, body: reply), purpose: PocketPurpose.live),
                                   as: PocketLive.self, purpose: PocketPurpose.live)
        #expect(back.body == reply)
        #expect(transfer.pieces == 4)
    }
}
