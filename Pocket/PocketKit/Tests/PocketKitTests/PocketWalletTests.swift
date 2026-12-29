// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation
import Testing
@testable import PocketKit

@Suite struct PocketWalletTests {
    private let jakarta: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }()
    private func at(_ y: Int, _ m: Int, _ d: Int) -> Date { jakarta.date(from: DateComponents(year: y, month: m, day: d, hour: 9))! }
    private typealias Line = PocketWalletReader.Line

    @Test func masksAndExpiry() {
        #expect(["", "123", "1234", "1234567"].map(PocketWalletPresentation.masked) == ["", "••••", "••••", "•••• 4567"])
        let bank = PocketWalletCard(kind: .money, name: "Mandiri", detail: "Debit card", label: .account, expires: "2028-10")
        func under(_ now: Date) -> String { PocketWalletPresentation.under(bank, now: now, calendar: jakarta) }
        #expect(under(at(2026, 12, 29)) == "Debit card, expires October 2028")
        // Good to the end of the month it says.
        #expect(under(at(2028, 10, 31)) == "Debit card, expires today")
        #expect(under(at(2028, 10, 1)) == "Debit card, expires in 30 days" && under(at(2028, 11, 1)) == "Debit card, expired")
        #expect(PocketWalletPresentation.day("2028-12", jakarta).map { jakarta.component(.day, from: $0) } == 31)
        #expect(PocketWalletPresentation.day("soon", jakarta) == nil && PocketWalletPresentation.day("2028-13", jakarta) == nil)
    }

    @Test func sentences() {
        let cards = [PocketWalletCard(kind: .money, name: "BCA", label: .account), PocketWalletCard(kind: .id, name: "SIM A", label: .license, expires: "2031-06-12"),
                     PocketWalletCard(kind: .money, name: "Mandiri", label: .account, expires: "2028-10")]
        func say(_ f: PocketWalletCard.Kind?, _ now: Date) -> PocketSentence { PocketWalletPresentation.sentence(cards, filter: f, now: now, calendar: jakarta) }
        #expect(say(nil, at(2026, 12, 29)).text == "3 cards. The next one expires in October 2028.")
        #expect(say(nil, at(2028, 10, 11)).text == "3 cards. Mandiri expires in 20 days." && say(nil, at(2028, 10, 11)).tone == .attention)
        #expect(say(nil, at(2028, 12, 1)).text == "3 cards. Mandiri has expired.")
        #expect(say(.money, at(2026, 1, 1)).text == "2 ways to pay. Tap one to copy its number.")
        #expect(PocketWalletPresentation.sentence([cards[0]], filter: nil, now: at(2026, 1, 1)).text == "1 card. Kept on this iPhone only.")
    }

    @Test func celenganBalances() {
        let bca = PocketWalletCard(kind: .money, name: "BCA Xpresi", label: .account), btn = PocketWalletCard(kind: .money, name: "BTN", label: .account)
        var held = PocketHeld(wallets: [.init(name: "BCA", balance: 1_250_000)], hidden: false)
        #expect(PocketWalletPresentation.held(bca, in: held) == "Rp1.250.000")
        #expect(PocketWalletPresentation.held(btn, in: held) == nil && PocketWalletPresentation.held(bca, in: nil) == nil)
        held.hidden = true
        #expect(PocketWalletPresentation.held(bca, in: held) == "Rp••••")

        let one = PocketWalletCard(kind: .money, name: "Indomaret e-money", label: .card, number: "1234 5678 9012 3456")
        let two = PocketWalletCard(kind: .id, name: "Employee card", detail: "Also e-money", label: .card, number: "1111222233334444")
        var note = PocketEmoney(number: "1111222233334444", balance: 1, checked: nil, tops: [], hidden: false)
        #expect([one, two].map { PocketWalletPresentation.isEmoney($0, among: [one, two], note: note) } == [false, true])
        note.number = ""
        let all = [bca, one, two]
        #expect(all.map { PocketWalletPresentation.isEmoney($0, among: all, note: note) } == [false, false, false])
        #expect(all.map { PocketWalletPresentation.couldBeEmoney($0, among: all, note: note) } == [false, true, true])
        #expect(all.map { PocketWalletPresentation.isEmoney($0, among: all, note: note, chosen: two.id) } == [false, false, true])
        #expect(all.map { PocketWalletPresentation.couldBeEmoney($0, among: all, note: note, chosen: two.id) } == [false, true, false])
        #expect(PocketWalletPresentation.isEmoney(one, among: [bca, one], note: note, chosen: two.id))
    }

    @Test func readsCards() {
        let ktp = PocketWalletReader.guess([Line("PROVINSI JAWA BARAT"), Line("NIK"), Line(": 32O1 0l0101900001"), Line("Kewarganegaraan : WNI")], tall: false)
        #expect(ktp.name == "KTP" && ktp.label == .nik && ktp.number == "3201010101900001" && ktp.isDocument)
        let sim = PocketWalletReader.guess([Line("INDONESIA"), Line("SURAT IZIN MENGEMUDI"), Line("1234567890123456"), Line("C"), Line("01-02-1990"), Line("12-06-2031")], tall: false)
        #expect(sim.name == "SIM C" && sim.expires == "2031-06-12" && sim.number == "1234567890123456")
        // A debit card's own number never becomes the account number.
        let bank = PocketWalletReader.guess([Line("bank BTN debit"), Line("1234 5678 9012 3456"), Line("08/30")], tall: false)
        #expect(bank.name == "BTN" && bank.number.isEmpty && bank.expires == "2030-08" && bank.label == .account)
        let toll = PocketWalletReader.guess([Line("mandiri"), Line("e-money"), Line("1234 5678 9012 3456")], tall: false)
        #expect(toll.name == "E-money" && toll.number == "1234567890123456" && toll.label == .card)
        #expect(PocketWalletReader.guess([Line("hello")], tall: false).name.isEmpty)
    }

    @Test func findsTheNumberToCover() {
        let lines = [Line("PROVINSI 12"), Line(": 320101010190000l", x: 0.2, y: 0.1, width: 0.5, height: 0.08), Line("01-01-1990")]
        #expect(PocketWalletReader.place(of: "3201010101900001", in: lines)?.x == 0.2)
        #expect(PocketWalletReader.place(of: "3201010101900001", in: [lines[0], lines[2]]) == nil)
        #expect(PocketWalletReader.place(of: "12", in: lines) == nil)
    }

    @Test func sealsEachFileToItsName() throws {
        let key = SymmetricKey(size: .bits256), data = Data("card".utf8), box = try PocketWalletSeal.seal(data, as: "a", with: key)
        #expect(try PocketWalletSeal.open(box, as: "a", with: key) == data)
        #expect(throws: (any Error).self) { try PocketWalletSeal.open(box, as: "b", with: key) }
        #expect(throws: (any Error).self) { try PocketWalletSeal.open(box, as: "a", with: SymmetricKey(size: .bits256)) }
    }

    @Test func marksAndServices() {
        #expect(PocketWalletPresentation.mark(" Kos rental ", on: at(2026, 12, 29), calendar: jakarta) == "Only for: Kos rental, 29 Dec 2026")
        #expect(PocketWalletPresentation.services("Dana, GoPay and ShopeePay") == ["Dana", "GoPay", "ShopeePay"] && PocketWalletPresentation.services("").isEmpty)
    }

    @Test func emoneyBecameTheWallet() throws {
        let json = Data(#"{"order":["emoney","files"],"off":[],"pinned":["emoney"]}"#.utf8)
        let prefs = try JSONDecoder().decode(PocketModulePrefs.self, from: json)
        #expect(prefs.order.prefix(2) == [.wallet, .files] && prefs.pinned == [.wallet])
        #expect(PocketModuleID(saved: "emoney") == .wallet && PocketModuleID(saved: "nope") == nil)
    }
}
