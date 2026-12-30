// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

@Suite("Screens")
struct PocketScreensTests {
    typealias Words = PocketScreensPresentation
    let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }()
    func on(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
    var now: Date { on(12, 30, 21) }
    /// One line under another; "a | b" stand side by side.
    func screen(_ text: String, taken: Date? = nil) -> PocketScreen {
        var y = 60
        let lines = text.split(separator: "\n").flatMap { row -> [PocketScreenLine] in
            defer { y += 40 }
            let big = row.hasPrefix("#"), parts = row.drop { $0 == "#" }.components(separatedBy: " | ")
            return parts.enumerated().map { PocketScreenLine($0.element, x: 40 + $0.offset * 500, y: y, w: 400, h: big ? 34 : 14) }
        }
        return PocketScreen(id: "a", taken: taken ?? now, lines: lines, calendar: calendar)
    }

    @Test("A transfer: how much, to whom")
    func transfer() {
        let paid = screen("Transfer berhasil\n12 November 2026\n#Rp38.000\nKe | Warung Bu Tini\nCatatan | Makan siang\nBiaya | Rp2.500\nSelesai")
        #expect(paid.kind == .pay)
        #expect(paid.title == "Rp38.000 to Warung Bu Tini")
        #expect(paid.act == .celengan("Warung Bu Tini 38.000"))
        #expect(Words.link(paid.act)?.absoluteString == "celengan://catat?teks=Warung%20Bu%20Tini%2038.000")
        #expect(screen("Payment successful\nIDR 1,250,000").title == "Rp1.250.000 paid")
    }

    @Test("Something to buy")
    func buy() {
        let thing = screen("#Rp649.000\nKeyboard mechanical 65 persen, hot swap\n4.9 | Terjual 2rb+\nBeli sekarang")
        #expect(thing.kind == .buy)
        #expect(thing.title == "Keyboard mechanical 65 persen, hot swap for Rp649.000")
        #expect(thing.act == .find("Keyboard mechanical 65 persen, hot swap"))
    }

    @Test("A place, a password, an error, a page")
    func others() {
        let place = screen("#Kopi Teras Kota\nJalan Melati 14, Medan\nOpen until 23.00\nDirections")
        #expect(place.kind == .map)
        #expect(place.title == "Kopi Teras Kota, Jalan Melati 14")
        #expect(place.act == .map("Kopi Teras Kota, Jalan Melati 14, Medan"))
        let wifi = screen("#Wi-Fi kafe\nNama | Teras Kota 5G\nPassword | kopiteras2026")
        #expect(wifi.kind == .code && !wifi.failed)
        #expect(wifi.act == .password("kopiteras2026"))
        #expect(wifi.title == "The Wi-Fi at Teras Kota 5G")
        let push = screen("$ git push\nTo github.com:someone/thing.git\n! [rejected] main -> main (fetch first)\nerror: failed to push some refs")
        #expect(push.kind == .code && push.failed)
        #expect(push.title == "! [rejected] main -> main (fetch first)")
        let page = PocketScreen(id: "p", taken: now, lines: [.init("9.41", y: 10, h: 12), .init("Your notch, finally playing.", y: 300, h: 50), .init("Download", y: 500, h: 14), .init("zenith.p441z.my.id", y: 930, h: 12)], calendar: calendar)
        #expect(page.kind == .web)
        #expect(page.title == "Your notch, finally playing.")
        #expect(page.act == .open("https://zenith.p441z.my.id"))
        #expect(screen("#Selamat pagi\nsemuanya").kind == .other)
        #expect(PocketScreen(id: "e", taken: now, lines: []).title == "A picture without words")
    }

    @Test("A chat: an address, a day, or just who")
    func chat() {
        let home = screen("#Rafi\nBro, alamat rumah kau apa\nJalan Anggrek 21, pagar hijau\nOke\nKetik pesan")
        #expect(home.kind == .chat && home.act == .map("Jalan Anggrek 21, pagar hijau"))
        // 1 December 2026 is a Tuesday: that day's "Selasa" means the next one.
        let plan = screen("#Tim Proyek\nRapat pindah ke Selasa jam 10\nSiap\nKetik pesan", taken: on(12, 1))
        #expect(plan.act == .remind("Rapat pindah ke Selasa jam 10", on(12, 8, 10)))
        #expect(Words.old(plan, now: now) == "That day has passed")
        #expect(Words.old(plan, now: on(12, 7)) == nil)
        #expect(screen("#Dina\nada film bagus?\nKetik pesan").title == "A chat with Dina")
    }

    @Test("Which day a sentence means")
    func days() {
        func day(_ text: String) -> Date? { PocketScreensReader.day(in: text, from: on(12, 30), calendar: calendar) }
        #expect(day("besok jam 9.30 ya") == calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 9, minute: 30)))
        #expect(day("ketemu jumat jam 7 malam") == calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 19)))
        #expect(day("minggu depan aja") == nil)
        #expect(day("2 minggu lagi") == nil)
        #expect(day("nanti kukabari") == nil)
    }

    @Test("What is done with, and why")
    func old() {
        let receipt = "Transfer berhasil\nRp38.000\nKe | Warung Bu Tini"
        #expect(Words.old(screen(receipt, taken: on(11, 12)), now: now) == "Paid 6 weeks ago")
        #expect(Words.old(screen(receipt, taken: on(12, 12)), now: now) == nil)
        var kept = screen(receipt, taken: on(10, 1)); kept.kept = true
        #expect(Words.old(kept, now: now) == nil)
        // A password stays useful.
        #expect(Words.old(screen("Wi-Fi\nPassword | kopi", taken: on(1, 1)), now: now) == nil)
        let two = [screen(receipt, taken: on(10, 1)), screen("$ git push\nerror: rejected {", taken: on(10, 1))]
        #expect(Words.pile(two) == "2 old receipts and errors")
        #expect(Words.pile([two[0]]) == "1 old receipt")
        #expect(Words.hero(two, total: 2, now: now) == ("2 screenshots.", "2 are done with."))
        #expect(Words.hero([], total: 40, now: now) == ("40 screenshots.", "Reading what they say."))
        #expect(Words.caption(two, later: [], now: now) == "2 can go")
    }

    @Test("Says when, and marks a word where it stands")
    func marks() {
        #expect(Words.when(on(12, 29), now: now, calendar: calendar) == "Yesterday")
        #expect(Words.when(on(12, 27), now: now, calendar: calendar) == "3 days ago")
        #expect(Words.when(on(11, 12), now: now, calendar: calendar) == "12 November")
        let place = PocketScreen(id: "m", taken: now, lines: [.init("Jalan Melati 14, Medan", x: 100, y: 500, w: 220, h: 20)])
        let mark = Words.marks("medan", in: place)
        #expect(mark == [.init("Medan", x: 270, y: 500, w: 50, h: 20)])
        #expect(Words.marks(" ", in: place).isEmpty)
    }
}

@Suite("Later")
struct PocketLaterTests {
    @Test("Reads a page")
    func page() {
        let words = Array(repeating: "kata", count: 660).joined(separator: " ")
        let html = """
        <html><head><title>Plain &amp; simple</title><meta property="og:title" content="One team,&#39;s story"><meta content='/cover.jpg' property='og:image'>
        <meta property="og:site_name" content="Satu Visual"></head><body><nav><p>\(words)</p></nav><p class="a">\(words)</p><script>var p = "<p>x</p>"</script></body></html>
        """
        let page = PocketLaterReader.read(html, at: URL(string: "https://satu.example/a/b")!)
        #expect(page == .init(title: "One team,'s story", site: "Satu Visual", image: "https://satu.example/cover.jpg", minutes: 3))
        #expect(PocketLaterReader.read("<title>App</title>", at: URL(string: "https://x.example")!) == .init(title: "App", site: nil, image: nil, minutes: nil))
        #expect(PocketLaterReader.isPage(URL(string: "https://a.example/x")!))
        #expect(!PocketLaterReader.isPage(URL(string: "file:///etc/hosts")!))
    }

    @Test("Starts with the shortest")
    func order() {
        let now = Date(timeIntervalSince1970: 1_798_600_000)
        var long = PocketLater(id: "1", url: "https://www.a.example/x", title: "Long", saved: now), short = PocketLater(id: "2", url: "https://b.example", saved: now.addingTimeInterval(-60))
        #expect(long.site == "a.example" && short.title == "b.example")
        #expect(PocketLaterPresentation.first([short, long])?.id == "1")
        long.minutes = 6; short.minutes = 1
        #expect(PocketLaterPresentation.first([long, short])?.id == "2")
        #expect(PocketLaterPresentation.hero([long, short]) == ("2 things saved for later.", "Start with the shortest?"))
        #expect(PocketLaterPresentation.detail(short) == "b.example, 1 minute")
        short.done = now; long.done = now
        #expect(PocketLaterPresentation.hero([long, short]).0 == "All read.")
    }
}
