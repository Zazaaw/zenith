// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import UIKit

/// A made-up Mac for the site's pictures and clips. A debug build launched
/// with `-PocketDemo` (the iOS Simulator, say) fills every tab from here and
/// never touches the relay or the keychain; commands answer as if the Mac
/// had done them. Release builds can't turn it on.
///
/// Other arguments: `-PocketDemoAsk` (Claude Code waits on a question),
/// `-PocketDemoStandBy` (StandBy at once), `-PocketDemoLocked` (the Mac is
/// locked), `-PocketDemoTab <home|mac|remote|claude|devices>`, and
/// `-PocketDemoWallpaper <path>` (the Mac's wallpaper, a file on the host).
@MainActor
enum PocketDemo {
    #if DEBUG
    nonisolated static let isOn = arguments.contains("-PocketDemo")
    #else
    nonisolated static let isOn = false
    #endif

    private nonisolated static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static var asks: Bool { isOn && arguments.contains("-PocketDemoAsk") }
    static var standBy: Bool { isOn && arguments.contains("-PocketDemoStandBy") }
    static var locked: Bool { isOn && arguments.contains("-PocketDemoLocked") }

    /// The demo's clock: 9:41 at launch, as the Simulator's status bar is
    /// told to show, running on from there. Only what's drawn as a time of
    /// day moves; spans ("in 2h 11m") are the same either way.
    private nonisolated static let offset: TimeInterval = {
        // Whole minutes only, so a once-a-minute clock's start of the minute
        // still reads 9:41.
        let launch = Date()
        let calendar = Calendar.current
        guard isOn, let minute = calendar.dateInterval(of: .minute, for: launch)?.start,
              let morning = calendar.date(bySettingHour: 9, minute: 41, second: 0, of: launch) else { return 0 }
        return morning.timeIntervalSince(minute)
    }()

    /// A real instant as the demo's clock shows it.
    nonisolated static func shown(_ date: Date) -> Date { date.addingTimeInterval(offset) }

    private static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static var tab: PocketModel.Tab? {
        switch value(after: "-PocketDemoTab") {
        case "home": return .home
        case "mac": return .mac
        case "claude": return .claude
        case "shelf": return .shelf
        case let other?: return PocketModuleID(rawValue: other).map { .module($0) }
        default: return nil
        }
    }

    static let macName = "Faiz's MacBook Pro"
    static let phoneName = "Faiz's iPhone"
    static let watchName = "Faiz's Apple Watch"
    static let home = "/Users/faiz"

    static let pairing = PocketPairing(
        relay: PocketRelayConfig(url: URL(string: "https://demo.invalid")!, anonKey: "demo.demo.demo"),
        pairID: Data(repeating: 7, count: 16), key: Data(repeating: 9, count: 32), macName: macName)

    // MARK: The Mac

    static func renew(_ now: Date) -> PocketRenew {
        PocketRenew(apps: [
            .init(id: "id.satuvisual.celengan", name: "Celengan", expiresAt: now.addingTimeInterval(5.2 * 86_400), installedAt: now.addingTimeInterval(-1.8 * 86_400)),
            .init(id: PocketRenew.pocket, name: "Pocket", expiresAt: now.addingTimeInterval(6.5 * 86_400), installedAt: now.addingTimeInterval(-0.5 * 86_400)),
        ])
    }

    /// A made-up card.
    static var emoney: PocketEmoney {
        let now = Date()
        return PocketEmoney(number: "1234567890123456", balance: 42_000, checked: now.addingTimeInterval(-3 * 86_400), tops: [
            .init(from: "Mandiri", amount: 15_000, date: now.addingTimeInterval(-3 * 3600), cash: false),
            .init(from: "Tunai", amount: 50_000, date: now.addingTimeInterval(-8 * 86_400), cash: true),
        ], hidden: false)
    }

    static let held = PocketHeld(wallets: [.init(name: "Mandiri", balance: 1_250_000), .init(name: "BCA", balance: 2_400_000)], hidden: false)

    /// Made-up cards, all drawn: the demo never shows a real one.
    static let wallet: [PocketWalletCard] = [
        .init(kind: .money, name: "Mandiri", detail: "Debit card", label: .account, number: "1234567890123", holder: "Alex Santoso", expires: "2028-10", drawn: 1),
        .init(kind: .money, name: "BCA", detail: "Debit card", label: .account, number: "1234567890", holder: "Alex Santoso", drawn: 2),
        .init(kind: .money, name: "E-wallet", detail: "Dana, GoPay and ShopeePay", label: .phone, number: "081200001234", holder: "Alex Santoso", drawn: 0),
        .init(kind: .money, name: "E-money", label: .card, number: "1234567890123456", drawn: 3),
        .init(kind: .id, name: "KTP", detail: "Valid for life", label: .nik, number: "3201010101900001", holder: "Alex Santoso", drawn: 2),
        .init(kind: .other, name: "Gym", detail: "Member card", label: .other, number: "20260117", drawn: 0),
    ]

    static let driveSpace = PocketDriveSpace(limit: 5 * 1_099_511_627_776, used: 423 * 1_073_741_824)
    static let driveFiles: [PocketDriveItem] = [
        .init(id: "demofolder1", name: "Logos", folder: true, kind: "FOLDER"), .init(id: "demofolder2", name: "Photos, December", folder: true, kind: "FOLDER"),
        .init(id: "demofile001", name: "Brand book.pdf", kind: "PDF", size: 8_400_000, at: "2026-12-29T09:12:00Z"),
        .init(id: "demofile002", name: "Teaser.mp4", kind: "MP4", size: 61_000_000, at: "2026-12-28T14:40:00Z"),
        .init(id: "demofile003", name: "Budget", kind: "SHEET", at: "2026-12-27T08:00:00Z"), .init(id: "demofile004", name: "Poster.jpg", kind: "JPG", size: 4_100_000, look: true, at: "2026-12-20T08:00:00Z"),
    ]
    /// Made-up cards, front and back, for the look inside a folder.
    static let driveCards: [PocketDriveItem] = ["Raka", "Sekar", "Bimo", "Laras", "Dimas", "Ayu", "Galih"].flatMap { name in
        ["belakang", "depan"].map { .init(id: "democard-\(name)-\($0)", name: "\(name) \($0).png", kind: "PNG", size: 400_000, look: true, at: "2026-12-28T08:00:00Z", ratio: 0.63) }
    }
    static func drivePicture(_ item: PocketDriveItem) -> UIImage? {
        let parts = item.id.split(separator: "-")
        guard parts.count == 3, let place = driveCards.firstIndex(where: { $0.id == item.id }) else { return nil }
        let front = parts[2] == "depan", ink = [UIColor.systemOrange, .systemIndigo, .systemGreen, .systemPurple][place / 2 % 4], size = CGSize(width: 284, height: 450)
        return UIGraphicsImageRenderer(size: size).image { context in
            (front ? UIColor(white: 0.97, alpha: 1) : ink).setFill(); context.fill(CGRect(origin: .zero, size: size))
            let words: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 44, weight: .heavy), .foregroundColor: front ? ink : UIColor.white]
            String(parts[1]).draw(at: CGPoint(x: 22, y: 24), withAttributes: words)
            if front { String(parts[1].prefix(1)).draw(at: CGPoint(x: 90, y: 170), withAttributes: [.font: UIFont.systemFont(ofSize: 290, weight: .heavy), .foregroundColor: ink]) }
        }
    }
    static var driveLinks: [PocketDriveLink] {
        let now = Date().timeIntervalSince1970
        func after(_ days: Double) -> Int64 { Int64((now + days * 86_400) * 1000) }
        return [.init(id: "demolink3", title: "Eight directions", root: "demofolder1", made: after(-1), until: after(6), review: 1, most: 3, answers: 1, fresh: 1),
                .init(id: "demolink1", title: "Logos for the printer", root: "demofolder1", made: after(-1), until: after(6)),
                .init(id: "demolink2", title: "Poster ideas", root: "demofolder2", view: .stack, made: after(-9), until: after(-2))]
    }

    /// A made-up answer on made-up cards.
    static var driveAnswers: [PocketDriveAnswer] {
        [.init(id: "demoanswer", by: "Dita", at: Int64((Date().timeIntervalSince1970 - 3000) * 1000), picks: [.init(f: "democard-Sekar-depan", n: "Sekar depan.png"), .init(f: "democard-Laras-depan", n: "Laras depan.png")],
               notes: [.init(f: "democard-Raka-depan", n: "Raka depan.png", x: 34, y: 12, t: "Can the name be a bit bigger?"), .init(f: "democard-Raka-depan", n: "Raka depan.png", x: 62, y: 66, t: "This orange is too loud")])]
    }

    /// Made-up readings: last night and this morning.
    static func power(now: Date) -> PocketPower {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now), morning = min(now, today + 7.5 * 3600)
        var power = PocketPower(readings: [.init(at: morning - 33 * 3600, kwh: 61.2), .init(at: morning - 13 * 3600, kwh: 51.9), .init(at: morning, kwh: 42.3)])
        power.note(.watts, 0.702, at: morning); power.note(.volts, 218.6, at: morning); power.note(.amps, 3.27, at: morning)
        return power
    }

    /// A made-up bike: oil on its way, half a tank.
    static func motor(now: Date) -> PocketMotor {
        var motor = PocketMotor()
        motor.usual = 4.5
        motor.read(21_400, at: now - 40 * 86_400); motor.changedOil(at: now - 40 * 86_400); motor.read(22_186, at: now - 2 * 86_400)
        motor.filled(4.5, at: now - 11 * 86_400); motor.filled(4.5, at: now - 4 * 86_400)
        motor.air = now - 24 * 86_400; motor.plate = Calendar.current.date(from: DateComponents(year: 2028, month: 5, day: 1))
        return motor
    }
    static var motorPicture: UIImage? { nil }

    /// Made-up places in the middle of Bandung.
    static var places: PocketPlaces {
        var places = PocketPlaces()
        places.pin(.init(id: "home", name: "Kos", kind: .home, latitude: -6.9106, longitude: 107.6098)); places.pin(.init(id: "office", name: "Office", kind: .office, latitude: -6.9022, longitude: 107.6187))
        places.pin(.init(id: "laundry", name: "Laundry", kind: .laundry, latitude: -6.9128, longitude: 107.6170))
        for index in places.rules.indices { places.rules[index].on = true }
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        for back in 1...4 {
            let day = today - Double(back) * 86_400
            for (place, leaving, hour) in [("home", true, 8.08), ("office", false, 8.5), ("office", true, 17.7), ("laundry", false, 18.1), ("home", false, 18.5)] { _ = places.crossed(place, leaving: leaving, at: day + hour * 3600) }
        }
        return places
    }

    /// Invented meetings. Nobody in them is real.
    static func meetings(now: Date) -> [PocketMeeting] {
        let said: [(Double, String)] = [(4, "Oke, kita mulai dari halaman depan website dulu ya."), (11, "Menurutku fotonya kebesaran, tombol daftarnya jadi nggak kelihatan."),
                                        (19, "Setuju. Fotonya dikecilin, tombolnya naik ke atas."), (27, "Formulirnya gimana? Banyak yang berhenti di tengah."), (34, "Kita potong jadi tiga pertanyaan aja."),
                                        (41, "Bisa selesai kapan?"), (45, "Halaman depan Rabu, formulirnya Jumat."), (52, "Sip, Senin kita lihat bareng.")]
        func day(_ away: Int) -> String { (Calendar.current.date(byAdding: .day, value: away, to: now) ?? now).formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
        var last = PocketMeeting(id: "demo-1", began: now.addingTimeInterval(-3600), seconds: 58, name: "Website revision",
                                 levels: (0..<58).map { Float(0.1 + abs(sin(Double($0) * 0.29) * cos(Double($0) * 0.11)) * 0.9) }, lines: said.map { .init(at: $0.0, text: $0.1) })
        last.notes = PocketMeetingNotes(title: "Website revision", bold: "Smaller photo, shorter form.", rest: "Ready to look at on Monday.",
                                        points: [.init(text: "The photo hides the sign up button", at: 11), .init(text: "People stop halfway through the form", at: 27)],
                                        decisions: [.init(text: "A smaller photo, and the button moves up", at: 19), .init(text: "The form gets three questions", at: 34)],
                                        tasks: [.init(id: "t1", text: "Fix the home page", at: 45, day: day(2), who: "Faiz", mine: true), .init(id: "t2", text: "Shorten the form", at: 45, day: day(4), who: "Faiz", mine: true),
                                                .init(id: "t3", text: "Look at it together", at: 52, day: day(5), who: "everyone")])
        var weekly = PocketMeeting(id: "demo-2", began: now.addingTimeInterval(-2 * 86_400), seconds: 32 * 60, name: "Weekly catch up")
        weekly.notes = PocketMeetingNotes(bold: "The launch moves a week.", tasks: [.init(id: "t4", text: "Tell the printer", at: 40, who: "Rina")])
        var photos = PocketMeeting(id: "demo-3", began: now.addingTimeInterval(-8 * 86_400), seconds: 18 * 60, name: "Photos for the profile page")
        photos.notes = PocketMeetingNotes(bold: "Everyone picks one.", tasks: [.init(id: "t5", text: "Send the photos", at: 12, mine: true, done: true)])
        return [last, weekly, photos]
    }

    static func alarm(now: Date) -> PocketAlarm {
        var alarm = PocketAlarm()
        alarm.on = true
        return alarm
    }

    /// Invented numbers, measured on no real network.
    static func wifi(now: Date) -> PocketWifi {
        let speeds: [Double] = [44, 45, 46, 45, 43, 42, 40, 38, 36, 34, 33, 31, 27, 19, 12, 11, 14, 24]
        let hours = speeds.enumerated().map { PocketWifi.Hour(hour: $0.offset + 6, mbps: $0.element, provider: $0.element < 20 ? 168 : 10) }
        let day = now.addingTimeInterval(-9 * 86_400)
        func thing(_ id: String, _ name: String, _ kind: PocketWifi.Device.Kind, mine: Bool = false, ago: Double = 0, fresh: Bool = false) -> PocketWifi.Device {
            .init(id: id, name: name, kind: kind, named: !fresh, mine: mine, first: fresh ? now.addingTimeInterval(-8880) : day, seen: now.addingTimeInterval(-ago), fresh: fresh)
        }
        let kos = PocketWifi.Network(id: "kos", name: "The kos", mine: true, look: .init(at: now, router: 4, provider: 172, internet: 184), mbps: 11, testedAt: now, hours: hours, days: 7, devices: [
            thing("1", "This Mac", .laptop, mine: true), thing("2", "iPhone", .phone, mine: true), thing("3", "Living room TV", .tv),
            thing("4", "Room 2 phone", .phone), thing("5", "Printer", .printer, ago: 7200), thing("6", "Something new", .unknown, fresh: true)])
        let office = PocketWifi.Network(id: "office", name: "The office", look: .init(at: now.addingTimeInterval(-18_000), router: 6, provider: 9, internet: 14))
        return PocketWifi(networks: [kos, office], here: "kos")
    }

    static func projects(now: Date, down: Bool = false) -> PocketProjects {
        let names = ["Portfolio", "Onward", "Zenith", "Absenin", "Studio", "Style Kit", "Lantai 11", "Kopi Senja", "Karya", "Laundry", "Rumah Buku", "Panggung", "Taman", "Pasar Malam", "Arsip", "Bengkel"]
        let speeds = [960, 2300, 640, 1500, 1200, 1900, 930, 3200, 2400, 770, 3500, 1400, 460, 500, 140, 1300]
        var sites: [PocketProjects.Site] = []
        for (index, name) in names.enumerated() {
            let ms = speeds[index], dead = down && index == 7
            let host = name.lowercased().replacingOccurrences(of: " ", with: "-") + ".example"
            var site = PocketProjects.Site(id: "demo\(index)", name: name, url: "https://" + (index == 2 ? "zenith-files.vercel.app" : host), status: dead ? .down : .up)
            site.latencyMs = dead ? nil : ms
            site.deployedAt = now.addingTimeInterval(-Double(index * index + 1) * 86_400)
            site.deployState = "ready"
            site.pulse = (0..<48).map { (slot: Int) -> Int in
                if dead { return slot > 40 ? -1 : ms }
                if slot > 8, slot < 15 { return 0 }
                let sway = Int(abs(sin(Double(slot) * 1.7)) * 500)
                return ms + sway + (slot % 11 == 4 ? 600 : 0)
            }
            site.repo = index % 5 == 4 ? nil : "someone/site\(index)"
            site.isPublic = index == 1
            site.folderID = index < 4 ? "demo\(index)" : nil
            if index == 0 {
                site.ideas = [.init(number: 4, title: "A page for the game mockups")]
                site.changedCount = 5
                site.changed = ["app/page.tsx", "app/work/page.tsx", "components/phone.tsx", "public/og.png", "package.json"]
            }
            if index == 3 { site.ideas = [.init(number: 9, title: "A reminder on the phone too")] }
            if index == 2 { site.path = "zenith"; site.unpushed = 3 }
            sites.append(site)
        }
        let days: [Int] = (0..<368).map { (day: Int) -> Int in (day * 37 + day * day) % 7 == 0 ? 0 : (day * 53 + day / 3 * 11) % 71 }
        return PocketProjects(sites: sites, locals: [.init(path: "celengan", name: "Celengan", commits: 56, hasRemote: false), .init(path: "bubob", name: "Bubob", commits: 12, hasRemote: true),
                                                    .init(path: "layangan", name: "Adu Layangan", commits: 10, hasRemote: false)],
                              year: .init(total: days.reduce(0, +), from: "2025-12-28", days: days), checkedAt: now)
    }
    /// A made-up first screen: its name in big letters on its own colour.
    static func sitePicture(_ site: PocketProjects.Site) -> UIImage {
        let index = Int(site.id.dropFirst(4)) ?? 0, size = CGSize(width: 1280, height: 800), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let back = [UIColor(white: 0.07, alpha: 1), .systemGreen, .systemIndigo, UIColor(white: 0.95, alpha: 1), .systemOrange][index % 5], ink: UIColor = index % 5 == 3 ? .black : .white
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            back.setFill(); context.fill(CGRect(origin: .zero, size: size))
            site.name.draw(at: CGPoint(x: 80, y: 90), withAttributes: [.font: UIFont.systemFont(ofSize: 150, weight: .heavy), .foregroundColor: ink])
            "Made in Medan, open to the world.".draw(at: CGPoint(x: 88, y: 280), withAttributes: [.font: UIFont.systemFont(ofSize: 44, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.7)])
            for card in 0..<3 { ink.withAlphaComponent(0.12).setFill(); UIBezierPath(roundedRect: CGRect(x: 88 + card * 376, y: 420, width: 352, height: 300), cornerRadius: 28).fill() }
        }
    }

    static func state(now: Date = Date()) -> PocketMacState {
        var state = PocketMacState(
            macName: macName,
            battery: .init(percent: 82, charging: false, minutesRemaining: 412, pluggedIn: false),
            locked: locked,
            coding: .init(seconds: 4 * 3600 + 12 * 60, goalSeconds: 6 * 3600, topLanguage: "Swift", topLanguagePercent: 64),
            nextPrayer: .init(name: "Asr", at: now.addingTimeInterval(80 * 60)),
            questions: asks ? [question(now)] : [],
            sessions: [
                .init(id: "s1", project: "zenith-site", status: .running, since: now.addingTimeInterval(-6 * 60)),
                .init(id: "s2", project: "zenith", status: asks ? .waiting : .done, since: now.addingTimeInterval(-25 * 60)),
            ],
            nowPlaying: .init(title: "Lose You Now", artist: "Nadia Rae", playing: true, elapsed: 74, duration: 213),
            accessories: [
                .init(id: "airpods", name: "Faiz's AirPods Pro", kind: "airpods", percent: 72, charging: false, seenAt: now),
                .init(id: "mouse", name: "Magic Mouse", kind: "mouse", percent: 45, charging: false, seenAt: now),
            ])
        state.nowPlaying?.app = "Spotify"
        state.renew = renew(now)
        state.claude = claude(now)
        state.health = health(now)
        state.sound = PocketSound(volume: 45, muted: false, micMuted: false, outputs: [
            .init(id: "speakers", name: "MacBook Pro Speakers", kind: "builtin", current: true),
            .init(id: "airpods", name: "Faiz's AirPods Pro", kind: "airpods", current: false),
        ])
        state.tools = PocketTools(
            workspaces: [
                .init(id: "code", name: "Coding", symbol: "chevron.left.forwardslash.chevron.right"),
                .init(id: "design", name: "Design", symbol: "paintbrush.pointed"),
                .init(id: "focus", name: "Deep Focus", symbol: "moon"),
            ],
            timer: .init(label: "Focus", endsAt: now.addingTimeInterval(18 * 60 + 24)),
            devServers: [
                .init(port: 3217, process: "node", project: "zenith-site"),
                .init(port: 5173, process: "node", project: "p441z-portfoliov2"),
            ],
            nextEvent: .init(title: "Design review", start: now.addingTimeInterval(50 * 60), end: now.addingTimeInterval(80 * 60)),
            downloads: [.init(name: "Blender-5.3.1-arm64.dmg", progress: 0.64)],
            clips: ["npx next dev -p 3217", "zenith.p441z.my.id", "#0A84FF"])
        state.sites = PocketSites(sites: [
            .init(url: "https://zenith.p441z.my.id", name: "zenith.p441z.my.id", status: .up, httpStatus: 200, latencyMs: 84,
                  checkedAt: now.addingTimeInterval(-40), host: "vercel", deployState: "ready", deployedAt: now.addingTimeInterval(-3 * 3600)),
            .init(url: "https://p441z.my.id", name: "p441z.my.id", status: .up, httpStatus: 200, latencyMs: 112,
                  checkedAt: now.addingTimeInterval(-40), host: "vercel", deployState: "ready", deployedAt: now.addingTimeInterval(-26 * 3600)),
        ])
        state.safety = PocketSafety(
            repos: [
                .init(name: "zenith", path: home + "/Developer/personal/Swift", branch: "feat/pocket-files", unpushed: 4, uncommitted: 0, hasRemote: true),
                .init(name: "zenith-site", path: home + "/Developer/personal/zenith-site", branch: "main", unpushed: 0, uncommitted: 2, hasRemote: true),
            ],
            scannedAt: now.addingTimeInterval(-5 * 60), timeMachineConfigured: true, lastBackup: now.addingTimeInterval(-3 * 3600),
            diskFreePercent: 31, reposAtRisk: 1)
        state.remote = PocketRemoteOffer(buttons: true, trackpad: true, screen: true, unlock: true)
        state.deckHash = deck.hash
        state.projectsHash = ProjectsStore.shared.hash
        state.wifiHash = WifiStore.shared.hash
        // Jakarta's times on the demo's clock, kept as real instants.
        let day = Calendar.current.startOfDay(for: shown(now)).addingTimeInterval(-offset)
        let times: [(String, Int)] = [("Fajr", 252), ("Dhuhr", 704), ("Asr", 907), ("Maghrib", 1079), ("Isha", 1152)]
        state.prayers = times.map { name, minutes in
            PocketMacState.Prayer(name: name, at: day.addingTimeInterval(TimeInterval(minutes * 60)))
        }
        if let asr = state.prayers?.first(where: { $0.at > now }) { state.nextPrayer = asr }
        state.recap = recap(now, coding: state.coding)
        state.settings = PocketMacSettings(toggles: [
            .init(id: "privacyBlur", title: "Privacy Blur", detail: "chats shown as they are", symbol: "eye.slash", tint: "purple", on: false),
            .init(id: "mechakey", title: "Mechakey", detail: "keyboard sounds on", symbol: "keyboard", tint: "amber", on: true),
            .init(id: "desktopWidgets", title: "Desktop Widgets", detail: "on the wallpaper", symbol: "rectangle.3.group", tint: "blue", on: true),
            .init(id: "meetings", title: "Meetings", detail: "a heads-up before each call", symbol: "video", tint: "emerald", on: true),
        ])
        return state
    }

    /// A week that adds up, ending on the demo's day.
    private static func recap(_ now: Date, coding: PocketMacState.Coding?) -> PocketRecap {
        let calendar = PocketRecapPresentation.calendar(), today = shown(now)
        let hours = [3.6, 5.1, 2.4, 6.1, 4.7, 1.6, 4.2, 3.1]
        var days = hours.enumerated().compactMap { index, hours in
            calendar.date(byAdding: .day, value: index - 7, to: today).map {
                PocketRecap.Day(key: PocketRecapPresentation.key($0), seconds: Int(hours * 3600), tasks: index % 4 + 1)
            }
        }
        if let coding { days[7].seconds = coding.seconds }
        days[7].tasks = 3
        let language = PocketRecap.Language(name: "Swift", percent: 64)
        let mondays = (0..<8).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.filter { calendar.component(.weekday, from: $0) == 2 }
        return PocketRecap(goalSeconds: coding?.goalSeconds ?? 6 * 3600, days: days,
                           projects: [.init(name: "zenith", tasks: 1, files: 4), .init(name: "zenith-site", tasks: 2, files: 2)],
                           languages: Dictionary(mondays.map { (PocketRecapPresentation.key($0), language) }, uniquingKeysWith: { $1 }))
    }

    private static func question(_ now: Date) -> PocketMacState.AgentQuestion {
        .init(id: "c2@ask1", project: "zenith", tool: "Bash", detail: "./build.sh --install", askedAt: now.addingTimeInterval(-20),
              answerable: true, answerDeadline: now.addingTimeInterval(28 * 60))
    }

    private static func claude(_ now: Date) -> PocketClaude {
        var claude = PocketClaude(sessions: [
            .init(id: "c1", project: "zenith-site", state: .working, turnStartedAt: now.addingTimeInterval(-4 * 60 - 12),
                  lastMessage: "Moving the Pocket scenes into the page.",
                  steps: [
                    .init(id: "1", tool: "Read", target: "src/components/sections.tsx", phase: .done, startedAt: now.addingTimeInterval(-230)),
                    .init(id: "2", tool: "Edit", target: "src/components/sections.tsx", phase: .done, added: 42, removed: 8, startedAt: now.addingTimeInterval(-180)),
                    .init(id: "3", tool: "Edit", target: "src/content/captures.ts", phase: .done, added: 12, removed: 5, startedAt: now.addingTimeInterval(-110)),
                    .init(id: "4", tool: "Bash", target: "npx next build", phase: .running, startedAt: now.addingTimeInterval(-25)),
                  ],
                  filesChanged: 2, added: 54, removed: 13),
            // Its turn ended long enough ago that the island leaves it be,
            // unless the scene wants Claude asking.
            .init(id: "c2", project: "zenith", state: asks ? .asking : .waiting, waitingSince: now.addingTimeInterval(asks ? -3 * 60 : -14 * 60),
                  lastMessage: "Pocket Files is in: the build is clean and all 135 tests pass.",
                  steps: [.init(id: "1", tool: "Bash", target: "swift test", phase: .done, startedAt: now.addingTimeInterval(-5 * 60))],
                  filesChanged: 7, added: 896, removed: 4, acceptsReply: asks),
            .init(id: "c3", project: "p441z-portfoliov2", state: .done, lastMessage: "Changelog updated for 13 December.",
                  filesChanged: 1, added: 9, removed: 0),
        ], usage: .init(windowPercent: 38, windowResetsAt: now.addingTimeInterval(2 * 3600 + 10 * 60), weekPercent: 22,
                        costToday: 4.8, costWeek: 21.3, tokensToday: 1_240_000))
        claude.canStop = true
        claude.projects = [.init(id: "-zenith", name: "zenith", lastUsed: now.addingTimeInterval(-600)),
                           .init(id: "-zenith-site", name: "zenith-site", lastUsed: now.addingTimeInterval(-3600)),
                           .init(id: "-p441z", name: "p441z-portfoliov2", lastUsed: now.addingTimeInterval(-86_400))]
        claude.kickoffs = [
            .init(id: "k1", projectID: "-zenith-site", project: "zenith-site", text: "Add the Kickoff scene to the Pocket page",
                  state: .running, createdAt: now.addingTimeInterval(-6 * 60), startedAt: now.addingTimeInterval(-5 * 60)),
            .init(id: "k2", projectID: "-zenith", project: "zenith", text: "Run the full test suite and fix what fails",
                  state: .queued, createdAt: now.addingTimeInterval(-2 * 60)),
            .init(id: "k3", projectID: "-p441z", project: "p441z-portfoliov2", text: "Update the changelog for December",
                  state: .done, createdAt: now.addingTimeInterval(-50 * 60), startedAt: now.addingTimeInterval(-49 * 60),
                  endedAt: now.addingTimeInterval(-41 * 60)),
        ]
        claude.overnight = false
        return claude
    }

    static func health(_ now: Date, wobble: Double = 0) -> PocketHealth {
        PocketHealth(cpuPercent: 23 + Int((wobble * 9).rounded()), temperature: 41.5 + wobble * 2, memoryPercent: 58,
                     diskFree: 312_000_000_000, diskTotal: 994_000_000_000,
                     networkDown: 2_400_000, networkUp: 310_000,
                     top: [.init(pid: 811, name: "Xcode", cpu: 18.2), .init(pid: 902, name: "Google Chrome", cpu: 9.1),
                           .init(pid: 640, name: "Figma", cpu: 6.4), .init(pid: 412, name: "Zenith", cpu: 1.2)])
    }

    /// Ten minutes of readings, so the sparklines have a past.
    static func history(now: Date) -> [(Date, PocketHealth)] {
        (0..<60).map { step in
            let at = now.addingTimeInterval(TimeInterval(step - 60) * 10)
            return (at, health(at, wobble: sin(Double(step) / 4.0) * 0.8 + cos(Double(step) / 9.0) * 0.4))
        }
    }

    static func devices(now: Date = Date()) -> (PocketDeviceReport.Device, PocketDeviceReport.Device) {
        (.init(kind: .iphone, name: phoneName, percent: 76, charging: false, readAt: now),
         .init(kind: .watch, name: watchName, percent: 64, charging: false, readAt: now))
    }

    /// What a command does to the made-up Mac.
    static func apply(_ command: PocketCommand, to state: inout PocketMacState, now: Date = Date()) {
        switch command {
        case .lock:
            state.locked = true
        case .keepAwake(let minutes):
            state.awakeUntil = minutes.map { now.addingTimeInterval(TimeInterval($0 * 60)) }
        case .media(let action):
            if action == .playPause { state.nowPlaying?.playing.toggle() }
        case .unlockMac:
            state.locked = false
        case .renew(let apps):
            for index in (state.renew?.apps ?? []).indices where apps.contains(state.renew!.apps[index].id) {
                state.renew?.apps[index].expiresAt = now.addingTimeInterval(7 * 86_400 - 60)
                state.renew?.apps[index].installedAt = now
            }
        case .setSetting(let id, let on):
            if let index = state.settings?.toggles.firstIndex(where: { $0.id == id }) { state.settings?.toggles[index].on = on }
        case .answer(let id, _):
            state.questions.removeAll { $0.id == id }
            if let index = state.claude?.sessions.firstIndex(where: { $0.state == .asking }) {
                state.claude?.sessions[index].state = .working
            }
        case .setOvernight(let on):
            state.claude?.overnight = on
        case .claudeStart(let projectID, let text, let queue, _):
            let name = state.claude?.projects?.first { $0.id == projectID }?.name ?? "zenith"
            state.claude?.kickoffs?.insert(.init(id: UUID().uuidString, projectID: projectID, project: name, text: text,
                                                 state: queue ? .queued : .running, createdAt: now,
                                                 startedAt: queue ? nil : now), at: 0)
        case .claudeCancelTask(let id):
            if let index = state.claude?.kickoffs?.firstIndex(where: { $0.id == id }) {
                state.claude?.kickoffs?[index].state = .cancelled
                state.claude?.kickoffs?[index].endedAt = now
            }
        case .deck(let id):
            switch deck.key(id)?.action {
            case .muteMic?: state.sound?.micMuted?.toggle()
            case .keepAwake?: state.awakeUntil = state.awakeUntil == nil ? .distantFuture : nil
            case .remote(.playPause)?: state.nowPlaying?.playing.toggle()
            case .setting(let setting)?:
                if let index = state.settings?.toggles.firstIndex(where: { $0.id == setting }) { state.settings?.toggles[index].on.toggle() }
            case .timer(let minutes)?:
                let running = state.tools?.timer != nil
                state.tools?.timer = running ? nil : .init(label: "Focus", endsAt: now.addingTimeInterval(TimeInterval(minutes * 60)))
            default: break
            }
        default:
            break
        }
    }

    // MARK: Deck

    private static func key(_ id: String, _ title: String, _ symbol: String, _ tint: String, _ action: PocketDeckAction) -> PocketDeckKey {
        PocketDeckKey(id: id, title: title, icon: .symbol(symbol), tint: tint, action: action)
    }

    private static func press(_ character: String, _ modifiers: PocketModifiers) -> PocketDeckAction {
        .remote(.shortcut(PocketRemoteKeyPress(.character(character), modifiers)))
    }

    /// A designer's and developer's deck, as the mockup has it.
    static let deck = PocketDeck(keys: [
        key("figma", "Figma", "paintbrush.pointed.fill", "purple", .remote(.openApp(bundleID: "com.figma.Desktop"))),
        PocketDeckKey(id: "song", title: "", icon: .symbol("playpause.fill"), tint: "emerald", action: .remote(.playPause),
                      hold: .remote(.next), doubleTap: .remote(.previous)),
        key("mic", "", "mic.fill", "red", .muteMic),
        key("frame", "Frame", "square.dashed", "slate", press("g", [.command, .option])),
        key("export", "Export", "square.and.arrow.up.fill", "blue", press("e", [.command, .shift])),
        key("hex", "Hex", "eyedropper.halffull", "cyan", .copyText("#0A84FF")),
        key("dev", "Dev", "hammer.fill", "slate", .folder([
            key("code", "VS Code", "chevron.left.forwardslash.chevron.right", "blue", .remote(.openApp(bundleID: "com.microsoft.VSCode"))),
            key("terminal", "Terminal", "terminal.fill", "slate", .remote(.openApp(bundleID: "com.apple.Terminal"))),
            key("build", "Build", "hammer.fill", "amber", press("b", [.command])),
            key("site", "", "globe", "emerald", .openURL("http://localhost:3217")),
            key("vite", "", "bolt.fill", "purple", .openURL("http://localhost:5173")),
            key("ask", "", "sparkle", "pink", .claude),
            key("workspace", "", "rectangle.3.group.fill", "cyan", .workspace(id: "code")),
        ])),
        key("focus", "Focus", "timer", "purple", .timer(minutes: 25)),
        key("claude", "", "sparkle", "pink", .claude),
        key("keys", "", "keyboard", "amber", .setting(id: "mechakey")),
        key("server", "", "server.rack", "emerald", .openURL("http://localhost:3217")),
        key("shot", "Shot", "camera.viewfinder", "slate", press("4", [.command, .shift])),
        key("prev", "Previous", "backward.fill", "emerald", .remote(.previous)),
        key("next", "Next", "forward.fill", "emerald", .remote(.next)),
        key("volume", "", "dial.medium.fill", "blue", .dial(.volume)),
        key("standup", "Standup", "list.number", "purple", .multi([.muteMic, .pause(milliseconds: 300),
                                                                     .remote(.openApp(bundleID: "us.zoom.xos"))])),
        key("awake", "Awake", "cup.and.saucer.fill", "amber", .keepAwake),
        key("lock", "Lock", "lock.fill", "slate", .remote(.lockScreen)),
        key("spaces", "Spaces", "rectangle.3.group.fill", "cyan", .remote(.missionControl)),
        key("left", "Left", "rectangle.lefthalf.filled", "purple", .remote(.placeWindow(.leftHalf))),
        key("right", "Right", "rectangle.righthalf.filled", "purple", .remote(.placeWindow(.rightHalf))),
    ], profiles: [
        PocketDeckProfile(id: "figma-profile", bundleID: "com.figma.Desktop", name: "Figma", keys: [
            key("f-frame", "Frame", "square.dashed", "purple", press("g", [.command, .option])),
            key("f-comp", "Component", "diamond.fill", "purple", press("k", [.command, .option])),
            key("f-zoom", "", "plus.magnifyingglass", "blue", .dial(.zoom)),
            key("f-undo", "", "arrow.uturn.backward", "slate", .dial(.history)),
            key("f-export", "Export", "square.and.arrow.up.fill", "blue", press("e", [.command, .shift])),
            key("f-hex", "Hex", "eyedropper.halffull", "cyan", .copyText("#0A84FF")),
        ]),
    ])

    /// The Mac's wallpaper: a file on the host when given, else a soft gradient.
    static func wallpaper() -> UIImage {
        if let path = value(after: "-PocketDemoWallpaper"), let image = UIImage(contentsOfFile: path) { return image }
        return picture(size: CGSize(width: 1512, height: 982), colors: [
            UIColor(red: 0.16, green: 0.10, blue: 0.36, alpha: 1), UIColor(red: 0.42, green: 0.25, blue: 0.70, alpha: 1),
            UIColor(red: 0.93, green: 0.55, blue: 0.62, alpha: 1),
        ])
    }

    // MARK: Files

    private static func folder(_ path: String, modified: TimeInterval = 0) -> PocketFileEntry {
        PocketFileEntry(path: path, name: (path as NSString).lastPathComponent, folder: true,
                        modified: Date().addingTimeInterval(-modified))
    }

    private static func file(_ path: String, _ size: Int64, ago: TimeInterval, type: String, previewable: Bool = false) -> PocketFileEntry {
        PocketFileEntry(path: path, name: (path as NSString).lastPathComponent, folder: false, size: size,
                        modified: Date().addingTimeInterval(-ago), type: type, previewable: previewable)
    }

    private static let hour: TimeInterval = 3600
    private static let day: TimeInterval = 86400

    static let listings: [String: [PocketFileEntry]] = [
        home: [
            folder(home + "/Desktop", modified: 600), folder(home + "/Developer", modified: 1200),
            folder(home + "/Documents", modified: 2 * hour), folder(home + "/Downloads", modified: 300),
            folder(home + "/Movies", modified: 9 * day), folder(home + "/Music", modified: 20 * day),
            folder(home + "/Pictures", modified: 2 * day),
        ],
        home + "/Desktop": [
            folder(home + "/Desktop/Moodboard", modified: 3 * hour),
            file(home + "/Desktop/hero-macbook.png", 4_812_000, ago: 40 * 60, type: "public.png", previewable: true),
            file(home + "/Desktop/pocket-files.png", 2_204_000, ago: 2 * hour, type: "public.png", previewable: true),
            file(home + "/Desktop/island-notice.png", 1_630_000, ago: 5 * hour, type: "public.png", previewable: true),
            file(home + "/Desktop/Zenith Pitch.key", 38_400_000, ago: day, type: "com.apple.iwork.keynote.key"),
            file(home + "/Desktop/notes.md", 6_200, ago: 3 * day, type: "net.daringfireball.markdown"),
        ],
        home + "/Documents": [
            folder(home + "/Documents/Satu Visual", modified: 4 * hour),
            folder(home + "/Documents/Invoices", modified: 2 * day),
            folder(home + "/Documents/Brand", modified: 6 * day),
            file(home + "/Documents/Brief — Landing Page.pdf", 1_240_000, ago: 3 * hour, type: "com.adobe.pdf", previewable: true),
            file(home + "/Documents/Proposal Satu Visual 2027.pdf", 3_480_000, ago: day, type: "com.adobe.pdf", previewable: true),
            file(home + "/Documents/Budget 2027.numbers", 412_000, ago: 2 * day, type: "com.apple.iwork.numbers.numbers"),
            file(home + "/Documents/Logo Zenith.svg", 18_400, ago: 5 * day, type: "public.svg-image", previewable: true),
            file(home + "/Documents/Moodboard Pocket.jpg", 3_920_000, ago: 6 * day, type: "public.jpeg", previewable: true),
        ],
        home + "/Downloads": [
            folder(home + "/Downloads/Pocket", modified: 120),
            file(home + "/Downloads/Blender-5.3.1-arm64.dmg", 412_000_000, ago: 300, type: "com.apple.disk-image-udif"),
            file(home + "/Downloads/SF-Pro.dmg", 172_000_000, ago: 4 * day, type: "com.apple.disk-image-udif"),
            file(home + "/Downloads/reference-iphone.jpg", 2_640_000, ago: 6 * hour, type: "public.jpeg", previewable: true),
            file(home + "/Downloads/fonts.zip", 8_300_000, ago: 2 * day, type: "public.zip-archive"),
        ],
        home + "/Developer": [
            folder(home + "/Developer/personal", modified: 1200), folder(home + "/Developer/ptpn", modified: 3 * day),
        ],
    ]

    static func filesHome() -> PocketFilesHome {
        let recents = [
            listings[home + "/Desktop"]?[1], listings[home + "/Documents"]?[3], listings[home + "/Desktop"]?[4],
            listings[home + "/Downloads"]?[3], listings[home + "/Documents"]?[6],
        ].compactMap { $0 }
        return PocketFilesHome(favorites: favorites.sorted().map(entry), recents: recents,
                               inbox: home + "/Downloads/Pocket", home: home)
    }

    /// A folder as its parent lists it, so its age agrees everywhere.
    private static func entry(_ path: String) -> PocketFileEntry {
        listings.values.lazy.flatMap { $0 }.first { $0.path == path } ?? folder(path)
    }

    static var favorites: Set<String> = [home + "/Desktop", home + "/Documents", home + "/Downloads", home + "/Developer"]

    static func answer(_ request: PocketFilesRequest) async -> PocketFilesReply.Body {
        try? await Task.sleep(for: .milliseconds(320))
        switch request {
        case .home:
            return .home(filesHome())
        case .list(let path, _):
            let entries = listings[path] ?? []
            return .listing(PocketFolderListing(path: path, name: path == home ? "faiz" : (path as NSString).lastPathComponent,
                                               parent: (path as NSString).deletingLastPathComponent, entries: entries,
                                               page: 0, total: entries.count, favorite: favorites.contains(path)))
        case .search(let query):
            let all = listings.values.flatMap { $0 }
            return .results(query: query, all.filter { $0.name.localizedCaseInsensitiveContains(query) })
        case .thumbnails(let paths):
            return .thumbnails(paths.compactMap { path in
                thumbnail(for: path).flatMap { $0.jpegData(compressionQuality: 0.8) }.map { PocketFileThumbnail(path: path, jpeg: $0) }
            })
        case .favorite(let path, let on):
            if on { favorites.insert(path) } else { favorites.remove(path) }
            return .favorited(path: path, on: on)
        case .looks:
            return .looks(PocketLookShelf(presets: [], shots: home + "/Pictures/Pocket Camera"))
        case .ask(let ask):
            switch ask.kind {
            case .shot:
                return .answer(PocketAnswer(subject: "window light", line: "Let the window light fall across the face.",
                                            crop: PocketBox(CGRect(x: 0.45, y: 0.15, width: 0.45, height: 0.45)),
                                            look: ask.looks.dropFirst().first, exposure: -1.0 / 3))
            case .caption:
                return .answer(PocketAnswer(title: "Morning light by the window", caption: "Soft light through the glass and a quiet start to the day."))
            case .meeting:
                return .answer(PocketAnswer(meeting: meetings(now: Date())[0].notes))
            }
        case .download, .deliver, .cancel:
            return .failed("Not in the demo.")
        }
    }

    // MARK: Pictures

    private static let palettes: [[UIColor]] = [
        [UIColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1), UIColor(red: 0.23, green: 0.51, blue: 0.97, alpha: 1)],
        [UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1), UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1)],
        [UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1), UIColor(red: 0.03, green: 0.20, blue: 0.25, alpha: 1)],
        [UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1), UIColor(red: 0.98, green: 0.80, blue: 0.85, alpha: 1)],
    ]

    static func thumbnail(for path: String) -> UIImage? {
        let name = (path as NSString).lastPathComponent
        let colors = palettes[abs(name.hashValue) % palettes.count]
        if name.hasSuffix(".pdf") { return page(title: (name as NSString).deletingPathExtension, size: CGSize(width: 240, height: 320)) }
        return picture(size: CGSize(width: 320, height: 240), colors: colors)
    }

    /// The file a download brings, so Quick Look has something real to open.
    static func contents(of entry: PocketFileEntry) -> Data {
        let name = entry.name.lowercased()
        if name.hasSuffix(".pdf") {
            let size = CGSize(width: 595, height: 842)
            return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
                context.beginPage()
                brief(title: (entry.name as NSString).deletingPathExtension, size: size)
            }
        }
        if name.hasSuffix(".png") || name.hasSuffix(".jpg") || name.hasSuffix(".jpeg") {
            let image = thumbnail(for: entry.path).map { _ in picture(size: CGSize(width: 1600, height: 1200), colors: palettes[abs(entry.name.hashValue) % palettes.count]) }
            return image?.jpegData(compressionQuality: 0.9) ?? Data()
        }
        return Data("\(entry.name)\n\nFrom \(macName), through Zenith Pocket.\n".utf8)
    }

    static func picture(size: CGSize, colors: [UIColor]) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil)!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.18).setFill()
            UIBezierPath(ovalIn: CGRect(x: size.width * 0.52, y: size.height * 0.18, width: size.width * 0.5, height: size.width * 0.5)).fill()
            UIColor.white.withAlphaComponent(0.10).setFill()
            UIBezierPath(roundedRect: CGRect(x: size.width * 0.08, y: size.height * 0.58, width: size.width * 0.46, height: size.height * 0.26),
                         cornerRadius: size.height * 0.05).fill()
        }
    }

    private static func page(title: String, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in brief(title: title, size: size) }
    }

    /// A brief worth opening: the page Quick Look shows in the Files scene.
    private static func brief(title: String, size: CGSize) {
        UIColor.white.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        let scale = size.width / 595
        let margin = 56 * scale
        let width = size.width - 2 * margin
        var y = margin
        let ink = UIColor(white: 0.08, alpha: 1), grey = UIColor(white: 0.42, alpha: 1)
        let accent = UIColor(red: 1, green: 0.62, blue: 0.04, alpha: 1)

        func text(_ string: String, _ font: UIFont, _ color: UIColor, after gap: CGFloat, kern: CGFloat = 0) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = font.pointSize * 0.28
            let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color,
                                                                             .paragraphStyle: paragraph, .kern: kern])
            let height = ceil(attributed.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            attributed.draw(with: CGRect(x: margin, y: y, width: width, height: height),
                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            y += height + gap * scale
        }
        func font(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont { .systemFont(ofSize: size * scale, weight: weight) }

        text("SATU VISUAL  ·  BRIEF  ·  13 DECEMBER 2026", font(8.5, .semibold), grey, after: 14, kern: 1.2 * scale)
        text(title, font(30, .bold), ink, after: 6, kern: -0.6 * scale)
        text("zenith.p441z.my.id", font(11, .medium), grey, after: 18)
        accent.setFill()
        UIRectFill(CGRect(x: margin, y: y, width: 64 * scale, height: 4 * scale))
        y += 26 * scale
        let sections: [(String, String)] = [
            ("Goal", "One page that shows Zenith as it is: the island, the lock screen and Pocket, rendered from the app itself rather than drawn."),
            ("Audience", "People who live in the menu bar, and developers who leave Claude Code running while they step away."),
            ("Sections", "1.  Hero: the MacBook in 3D, its lid opening onto the desktop.\n2.  The island, and every notice it can show.\n3.  Pocket: Remote, Files and Away Lock, on a real iPhone.\n4.  Download, changelog and the source."),
            ("Deliverables", "The site in Next.js, scenes rendered at 1080p with WebP posters, and an Open Graph card. Live before 20 December."),
        ]
        for (heading, body) in sections {
            text(heading.uppercased(), font(9, .bold), accent, after: 6, kern: 1 * scale)
            text(body, font(12, .regular), ink, after: 20)
        }
        y = size.height - margin
        text("Faiz's MacBook Pro  ·  ~/Documents", font(8.5, .medium), grey, after: 0)
    }
}
