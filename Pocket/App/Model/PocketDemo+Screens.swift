// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import UIKit

/// Made-up screenshots for the demo. Each is drawn from its own words, so what
/// is read, what is found and what is seen are the same thing.
extension PocketDemo {
    fileprivate struct Word {
        var text: String, x: CGFloat, y: CGFloat, size: CGFloat, bold = false, mono = false, tint: UIColor?
        init(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false, mono: Bool = false, tint: UIColor? = nil) {
            self.text = text; self.x = x; self.y = y; self.size = size; self.bold = bold; self.mono = mono; self.tint = tint
        }
        var font: UIFont { mono ? .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular) : .systemFont(ofSize: size, weight: bold ? .bold : .regular) }
        var line: PocketScreenLine {
            let box = (text as NSString).size(withAttributes: [.font: font])
            return PocketScreenLine(text, x: Int(x / 390 * 1000), y: Int(y / 844 * 1000), w: Int(box.width / 390 * 1000), h: Int(box.height / 844 * 1000))
        }
    }
    private enum Look { case shop(UIColor, String), paid, map, wifi, code, chat, page(UIColor, dark: Bool) }
    private struct Screen { var id: String, days: Int, look: Look, words: [Word] }

    private static func shop(_ id: String, _ days: Int, _ name: String, _ price: String, _ symbol: String, _ tint: UIColor) -> Screen {
        Screen(id: id, days: days, look: .shop(tint, symbol), words: [Word(price, 20, 452, 28, bold: true), Word(name, 20, 494, 19), Word("120 terjual", 20, 526, 14, tint: .gray), Word("+ Keranjang", 48, 777, 15, bold: true), Word("Beli sekarang", 238, 777, 15, bold: true, tint: .white)])
    }
    private static func paid(_ id: String, _ days: Int, _ amount: String, _ whom: String, _ date: String) -> Screen {
        Screen(id: id, days: days, look: .paid, words: [Word("Transfer berhasil", 122, 262, 18, bold: true), Word(amount, 104, 300, 40, bold: true), Word("Ke", 36, 420, 15, tint: .gray), Word(whom, 190, 420, 15, bold: true), Word("Tanggal", 36, 462, 15, tint: .gray), Word(date, 190, 462, 15), Word("Biaya", 36, 504, 15, tint: .gray), Word("Gratis", 190, 504, 15)])
    }
    private static func place(_ id: String, _ days: Int, _ name: String, _ street: String, _ open: String) -> Screen {
        Screen(id: id, days: days, look: .map, words: [Word(name, 24, 604, 24, bold: true), Word(street, 24, 642, 16, tint: .gray), Word(open, 24, 670, 15, tint: .systemGreen), Word("Directions", 58, 731, 16, bold: true, tint: .white)])
    }
    private static func chat(_ id: String, _ days: Int, _ who: String, _ said: [(String, Bool)]) -> Screen {
        var words = [Word(who, 74, 62, 18, bold: true), Word("Type a message", 34, 783, 15, tint: .gray)]
        for (index, line) in said.enumerated() {
            let wide = (line.0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 16)]).width
            words.append(Word(line.0, line.1 ? 358 - wide : 32, CGFloat(170 + index * 62), 16))
        }
        return Screen(id: id, days: days, look: .chat, words: words)
    }
    private static func code(_ id: String, _ days: Int, _ lines: [String]) -> Screen {
        Screen(id: id, days: days, look: .code, words: lines.enumerated().map { Word($0.element, 20, CGFloat(110 + $0.offset * 34), 14.5, bold: $0.element.contains("rror"), mono: true, tint: $0.element.contains("rror") || $0.element.contains("rejected") ? .systemRed : UIColor(white: 0.85, alpha: 1)) })
    }
    private static func page(_ id: String, _ days: Int, _ title: [String], _ host: String, _ tint: UIColor, dark: Bool) -> Screen {
        Screen(id: id, days: days, look: .page(tint, dark: dark), words: title.enumerated().map { Word($0.element, 24, CGFloat(120 + $0.offset * 50), 44 - CGFloat($0.offset), bold: true) } + [Word(host, 128, 770, 15)])
    }

    private static let drawn: [Screen] = [
        shop("buy1", 1, "White keyboard, 75 percent", "Rp649.000", "keyboard", .systemGray5), shop("buy2", 4, "Tumbler that keeps ice a day", "Rp179.000", "mug.fill", .systemTeal), shop("buy3", 15, "Desk lamp with a long arm", "Rp265.000", "lamp.desk.fill", .systemOrange),
        paid("pay1", 48, "Rp38.000", "Warung Bu Tini", "12 November"), paid("pay2", 57, "Rp92.500", "Toko Kabel Jaya", "3 November"), paid("pay3", 63, "Rp65.000", "Bengkel Pak Roni", "28 October"), paid("pay4", 70, "Rp120.000", "Dina Lestari", "21 October"),
        place("map1", 3, "Kopi Teras Kota", "Jalan Melati 14, Medan", "Open until 22.00"), place("map2", 8, "Pantai Pasir Putih, Parapat", "178 km from here", "Open 24 hours"), place("map3", 22, "Rumah Foto Senja", "Jalan Kenanga 7, Medan", "Open until 17.00"),
        Screen(id: "wifi", days: 3, look: .wifi, words: [Word("Wi-Fi", 140, 236, 44, bold: true), Word("Network", 60, 360, 16, tint: .gray), Word("Teras Kota", 190, 360, 18, bold: true), Word("Password", 60, 414, 16, tint: .gray), Word("kopi-susu-14", 190, 414, 18, bold: true)]),
        code("code1", 42, ["$ npm run build", "", "Error: no module './wallet'", "  at app/page.tsx:14", "  at next/build.js:203", "", "npm ERR! code 1"]), code("code2", 51, ["$ git push origin main", "", "! [rejected] main -> main", "error: failed to push refs", "hint: git pull first"]),
        chat("chat1", 5, "Rafi", [("Sent it yesterday, thanks", true), ("Jalan Anggrek 21, Medan", false), ("The green gate", false)]), chat("chat2", 29, "Studio", [("The meeting moves to Tuesday at 10", false), ("Fine by me", true)]), chat("chat3", 16, "Dina", [("Any film for the weekend?", false), ("Something short", false), ("Let me think", true)]),
        page("web1", 2, ["Dark pages", "with big type"], "bigtype.page", .systemIndigo, dark: true), page("web2", 9, ["Built around", "a laptop"], "onelaptop.page", .systemBlue, dark: false), page("web3", 23, ["One bright", "word"], "brightword.page", .systemPink, dark: false),
    ]

    static func screens(now: Date) -> [PocketScreen] {
        drawn.map { PocketScreen(id: $0.id, taken: now.addingTimeInterval(-Double($0.days) * 86_400), lines: $0.words.filter { !$0.text.isEmpty }.map(\.line)) }.sorted { $0.taken > $1.taken }
    }

    static func screenPicture(_ id: String) -> UIImage? {
        guard let screen = drawn.first(where: { $0.id == id }) else { return nil }
        let size = CGSize(width: 390, height: 844), format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ round: CGFloat, _ tint: UIColor) { tint.setFill(); UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: round).fill() }
            func symbol(_ name: String, _ middle: CGPoint, _ points: CGFloat, _ tint: UIColor) {
                guard let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: points, weight: .medium))?.withTintColor(tint, renderingMode: .alwaysOriginal) else { return }
                image.draw(at: CGPoint(x: middle.x - image.size.width / 2, y: middle.y - image.size.height / 2))
            }
            var back = UIColor.white, ink = UIColor(white: 0.1, alpha: 1)
            switch screen.look {
            case .code: back = UIColor(white: 0.09, alpha: 1); ink = .white
            case .page(_, dark: true): back = UIColor(white: 0.07, alpha: 1); ink = .white
            case .chat: back = UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1)
            case .map: back = UIColor(red: 0.92, green: 0.93, blue: 0.9, alpha: 1)
            case .wifi: back = UIColor(red: 0.86, green: 0.9, blue: 0.84, alpha: 1)
            default: break
            }
            box(0, 0, 390, 844, 0, back)
            switch screen.look {
            case .shop(let tint, let name): box(0, 0, 390, 428, 0, tint.withAlphaComponent(0.35)); symbol(name, CGPoint(x: 195, y: 236), 130, ink); box(20, 762, 166, 50, 14, UIColor(white: 0.93, alpha: 1)); box(200, 762, 170, 50, 14, .systemGreen)
            case .paid: symbol("checkmark.circle.fill", CGPoint(x: 195, y: 194), 74, .systemGreen); box(36, 388, 318, 1, 0, UIColor(white: 0.88, alpha: 1))
            case .map:
                for street in 0..<9 { box(CGFloat(street) * 58 - 20, 0, street % 3 == 0 ? 16 : 7, 600, 0, .white); box(0, CGFloat(street) * 72 + 14, 390, street % 4 == 1 ? 16 : 7, 0, .white) }
                box(168, 180, 104, 124, 0, UIColor(red: 0.74, green: 0.87, blue: 0.72, alpha: 1)); symbol("mappin.circle.fill", CGPoint(x: 195, y: 330), 54, .systemRed); box(0, 578, 390, 300, 26, .white); box(24, 716, 140, 48, 24, .systemBlue)
            case .wifi: box(36, 190, 318, 300, 26, .white)
            case .chat:
                box(0, 0, 390, 106, 0, .white); box(22, 54, 40, 40, 20, .systemGray3); box(16, 768, 358, 50, 25, .white)
                for word in screen.words.dropFirst(2) { let mine = word.x > 60, wide = (word.text as NSString).size(withAttributes: [.font: word.font]).width; box(word.x - 14, word.y - 12, wide + 28, 44, 18, mine ? UIColor(red: 0.84, green: 0.96, blue: 0.8, alpha: 1) : .white) }
            case .page(let tint, let dark): box(24, 300, 342, 400, 24, tint.withAlphaComponent(0.85)); box(54, 336, 180, 18, 9, UIColor.white.withAlphaComponent(0.8)); box(54, 370, 250, 12, 6, UIColor.white.withAlphaComponent(0.4)); box(20, 756, 350, 48, 24, UIColor(white: dark ? 0.2 : 0.93, alpha: 1))
            case .code: break
            }
            Word("9.41", 34, 16, 16, bold: true).draw(ink)
            symbol("battery.75percent", CGPoint(x: 346, y: 26), 15, ink)
            for word in screen.words { word.draw(ink) }
        }
    }

    static func later(now: Date) -> [PocketLater] {
        let pages: [(String, String, String, Int)] = [("zenith", "How Zenith fits a whole app in the notch", "Zenith", 4), ("porto", "A portfolio that opens like a desktop", "Portfolio", 6), ("satu", "One team, from film to website", "Satu Visual", 3), ("tide", "What a harbour sounds like at night", "Slow Radio", 5)]
        return pages.enumerated().map { index, page in
            var item = PocketLater(id: page.0, url: "https://example.com/\(page.0)", title: page.1, saved: now.addingTimeInterval(-Double(index) * 86_400))
            item.site = page.2; item.minutes = page.3; item.image = page.0; item.looked = true
            return item
        }
    }

    static func laterPicture(_ item: PocketLater) -> UIImage {
        let looks: [String: (UIColor, String)] = ["zenith": (UIColor(white: 0.09, alpha: 1), "sparkle"), "porto": (.systemTeal, "macwindow"), "satu": (.systemOrange, "film"), "tide": (.systemIndigo, "water.waves")]
        let look = looks[item.id] ?? (.systemGray, "doc.text"), size = CGSize(width: 716, height: 416), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            look.0.setFill(); context.fill(CGRect(origin: .zero, size: size))
            guard let image = UIImage(systemName: look.1, withConfiguration: UIImage.SymbolConfiguration(pointSize: 170, weight: .regular))?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
            image.draw(at: CGPoint(x: (size.width - image.size.width) / 2, y: (size.height - image.size.height) / 2))
        }
    }
}

private extension PocketDemo.Word {
    func draw(_ ink: UIColor) { (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: tint ?? ink]) }
}
