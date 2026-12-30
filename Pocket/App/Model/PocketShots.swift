// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if DEBUG
import PocketKit
import SwiftUI
import UIKit

/// A design-review walk: a debug build launched with `-PocketShots` opens
/// every tab, sheet and cover in turn and saves each screen (scrolled a page
/// at a time) as a PNG under Library/Caches/PocketShots, then writes `DONE`.
/// Copy them off with
/// `xcrun devicectl device copy from --domain-type appDataContainer
///  --domain-identifier id.satuvisual.zenith.pocket --source Library/Caches/PocketShots`.
/// Works with or without `-PocketDemo`. Release builds don't have it.
@MainActor
enum PocketShots {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-PocketShots")
    /// `-PocketShotsOnly deck`: just that tab (and Deck's side view), for a quick look.
    static let only: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-PocketShotsOnly"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }()
    /// Asks Deck's page to show (true) or close (false) its side view.
    static let deckSide = Notification.Name("PocketShotsDeckSide")
    /// Asks Deck's page to open the folder with this id (nil: back to the top).
    static let deckFolder = Notification.Name("PocketShotsDeckFolder")

    /// Asks Drive's page to open one of its sheets by name (nil: close it).
    static let drive = Notification.Name("PocketShotsDrive")

    /// Asks Projects' page to open a site or a sheet by name (nil: close the sheet).
    static let projects = Notification.Name("PocketShotsProjects")

    /// Asks Power's page to open a sheet, pick a code or drag its chart, by name (nil: close the sheet).
    static let power = Notification.Name("PocketShotsPower")

    /// Asks Motor's page to pick a part or open a sheet, by name (nil: the whole bike).
    static let motor = Notification.Name("PocketShotsMotor")

    /// Asks Places' page to open a sheet or show a reminder, by name (nil: close the sheet).
    static let places = Notification.Name("PocketShotsPlaces")

    /// Asks Alarm's page to ring, or its ring page for a step, by name (nil: close).
    static let alarm = Notification.Name("PocketShotsAlarm")
    /// Asks Wi-Fi for a test, the walk or a sheet, by name (nil: back to the page).
    static let wifi = Notification.Name("PocketShotsWifi")
    /// Asks Screens for a pile, a screenshot, the deck or Later, by name (nil: back to the page).
    static let screens = Notification.Name("PocketShotsScreens")
    /// Asks Meetings for a step, by name (nil: back to the page).
    static let meetings = Notification.Name("PocketShotsMeetings")

    private static var started = false

    static func run(_ model: PocketModel) async {
        guard isOn, !started else { return }
        started = true
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("PocketShots")
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var count = 0

        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

        func window() -> UIWindow? {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)
        }

        func snap(_ name: String) {
            guard let window = window() else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            count += 1
            try? image.pngData()?.write(to: dir.appendingPathComponent(String(format: "%02d-%@.png", count, name)))
        }

        func visible(_ view: UIView) -> Bool {
            var current: UIView? = view
            while let each = current {
                if each.isHidden || each.alpha < 0.5 { return false }
                current = each.superview
            }
            return true
        }

        /// The tallest visible scroll view that scrolls up and down in the
        /// topmost sheet, or the page when none is up.
        func page() -> UIScrollView? {
            guard let window = window() else { return nil }
            var top = window.rootViewController
            while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
            var best: UIScrollView?
            var stack: [UIView] = [top?.view ?? window]
            while let view = stack.popLast() {
                if let scroll = view as? UIScrollView, scroll.window != nil,
                   scroll.contentSize.height > scroll.bounds.height + 20, scroll.bounds.height > 300,
                   scroll.convert(scroll.bounds, to: window).intersects(window.bounds), visible(scroll),
                   scroll.bounds.height >= (best?.bounds.height ?? 0) {
                    best = scroll
                }
                stack.append(contentsOf: view.subviews)
            }
            return best
        }

        func snapPage(_ name: String, pages: Int = 6) async {
            snap(name)
            guard let scroll = page() else { return }
            for index in 2...pages {
                let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                let next = min(end, scroll.contentOffset.y + scroll.bounds.height * 0.8)
                if next <= scroll.contentOffset.y + 4 { break }
                scroll.setContentOffset(CGPoint(x: 0, y: next), animated: false)
                await wait(0.8)
                snap("\(name)-\(index)")
            }
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        }

        await wait(2.5)
        let tabs: [(PocketModel.Tab, String)] = [
            (.home, "home"), (.claude, "claude"), (.mac, "mac"), (.shelf, "shelf"),
            (.module(.remote), "remote"), (.module(.devices), "devices"), (.module(.throwing), "throw"),
            (.module(.deck), "deck"), (.module(.wallet), "wallet"), (.module(.renew), "renew"), (.module(.drive), "drive"),
            (.module(.projects), "projects"), (.module(.power), "power"), (.module(.motor), "motor"), (.module(.places), "places"), (.module(.alarm), "alarm"), (.module(.meetings), "meetings"), (.module(.wifi), "wifi"), (.module(.screens), "screens"),
        ]
        for (tab, name) in tabs where only == nil || only == name {
            model.tab = tab
            await wait(tab == .home ? 1.5 : 2.2)
            await snapPage(name)
        }
        for page in [PocketPage.today, .week, .prayers] where only == nil || only == "pages" {
            model.showingPage = page
            await wait(2.2)
            await snapPage("page-\(page.rawValue)")
            model.showingPage = nil
            await wait(1)
        }
        if only == nil || only == "drive" {
            model.tab = .module(.drive)
            await wait(1.5)
            for name in ["browse", "file", "share", "link", "answers"] {
                NotificationCenter.default.post(name: drive, object: name)
                await wait(1.8)
                snap("drive-" + name)
                if name == "share" {
                    for look in ["stack", "list"] {
                        NotificationCenter.default.post(name: drive, object: "look-" + look)
                        await wait(1.2)
                        snap("drive-share-" + look)
                    }
                    NotificationCenter.default.post(name: drive, object: "ask")
                    await wait(1)
                    snap("drive-share-ask")
                }
                NotificationCenter.default.post(name: drive, object: nil)
                await wait(1.2)
            }
        }
        if only == nil || only == "projects" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: projects, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                ProjectsStore.shared.take(PocketProjectsBox(PocketDemo.projects(now: Date(), down: theme == "dark")))
                model.tab = .module(.projects)
                await wait(1.8)
                snap("projects-\(theme)")
                ask("mac"); await wait(1); snap("projects-\(theme)-mac"); ask("closed"); await wait(1)
                ask("site"); await wait(0.12); snap("projects-\(theme)-growing"); await wait(2)
                await snapPage("projects-\(theme)-site")
                ask("idea"); await wait(1.8); snap("projects-\(theme)-idea"); ask(nil); await wait(1)
                ask("closed"); await wait(1)
                if let sites = ProjectsStore.shared.projects?.sites { for index in [3, 0] { ProjectsStore.shared.toggleTonight(sites[index].ideas[0], of: sites[index]) } }
                await wait(1); snap("projects-\(theme)-pill")
                ask("tonight"); await wait(1.8); snap("projects-\(theme)-tonight"); ask(nil); await wait(1)
                for idea in ProjectsStore.shared.tonight { ProjectsStore.shared.remove(idea) }
            }
            // One site is real, so the phone's own photographer is seen working.
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
            await wait(6)
            ask("real"); await wait(2); snap("projects-photographed"); ask("closed"); await wait(1)
        }
        if only == nil || only == "power" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: power, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.power)
                await wait(1.8)
                await snapPage("power-\(theme)")
                ask("47"); await wait(0.15); snap("power-\(theme)-flicker"); await wait(0.8); snap("power-\(theme)-47"); ask("left")
                ask("split"); await wait(1.6); snap("power-\(theme)-split"); ask(nil); await wait(1)
                ask("read"); await wait(1.2); snap("power-\(theme)-reading"); await wait(2.6); snap("power-\(theme)-read"); ask(nil); await wait(1)
                page()?.setContentOffset(CGPoint(x: 0, y: 500), animated: false)
                ask("scrub"); await wait(0.6); snap("power-\(theme)-scrub"); ask("end"); await wait(0.6); snap("power-\(theme)-end"); ask("now")
                ask("empty"); await wait(0.6); page()?.setContentOffset(CGPoint(x: 0, y: -60), animated: false); await wait(0.6); snap("power-\(theme)-none"); ask("full"); await wait(0.5)
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "motor" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: motor, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.motor)
                await wait(2.4)
                await snapPage("motor-\(theme)")
                ask("oil"); await wait(1.4); snap("motor-\(theme)-oil"); ask(nil)
                ask("odometer"); await wait(1.6); snap("motor-\(theme)-odometer"); ask("close"); await wait(1)
                ask("none"); page()?.setContentOffset(CGPoint(x: 0, y: -60), animated: false); await wait(1); snap("motor-\(theme)-none"); ask("full")
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "places" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: places, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.places)
                await wait(4)
                await snapPage("places-\(theme)")
                for name in ["note", "add", "pin"] { ask(name); await wait(2); snap("places-\(theme)-" + name); ask(nil); await wait(1) }
                ask("none"); await wait(2); snap("places-\(theme)-none"); ask("full")
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "wifi" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: wifi, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.wifi)
                await wait(2.4)
                await snapPage("wifi-\(theme)")
                ask("office"); await wait(1); snap("wifi-\(theme)-office"); ask(nil); await wait(0.8)
                ask("tell"); await wait(1.2); snap("wifi-\(theme)-tell"); ask(nil); await wait(1)
                ask("walk"); await wait(1.6); snap("wifi-\(theme)-walk"); ask(nil); await wait(1)
                ask("test"); await wait(1.4); snap("wifi-\(theme)-testing"); await wait(3); snap("wifi-\(theme)-tested"); ask(nil); await wait(1)
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "screens" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: screens, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.screens)
                await wait(1.6)
                await snapPage("screens-\(theme)")
                for step in ["pile", "one", "find", "clean", "end", "later"] { ask(step); await wait(1.2); snap("screens-\(theme)-\(step)"); if step != "clean" { ask(nil); await wait(0.6) } }
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "meetings" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: meetings, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.meetings)
                await wait(2.4)
                await snapPage("meetings-\(theme)")
                ask("ask"); await wait(1.2); snap("meetings-\(theme)-ask"); ask("record"); await wait(1.4); ask("said"); await wait(0.8); snap("meetings-\(theme)-said")
                ask("result"); await wait(1.4); await snapPage("meetings-\(theme)-result"); ask("play"); await wait(1.2); snap("meetings-\(theme)-play")
                ask(nil); await wait(1)
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "alarm" {
            func ask(_ name: String?) { NotificationCenter.default.post(name: alarm, object: name) }
            for theme in ["light", "dark"] {
                UserDefaults.standard.set(theme, forKey: ThemeChoice.key)
                model.tab = .module(.alarm)
                await wait(2.4)
                await snapPage("alarm-\(theme)")
                ask("night"); await wait(1); snap("alarm-\(theme)-night"); ask("off"); await wait(1); snap("alarm-\(theme)-off"); ask("full")
                for name in ["ring", "quiet", "meter", "morning"] { ask(name); await wait(1.4); snap("alarm-\(theme)-" + name) }
                ask(nil); await wait(1)
            }
            UserDefaults.standard.removeObject(forKey: ThemeChoice.key)
        }
        if only == nil || only == "deck" {
            model.tab = .module(.deck)
            await wait(1.5)
            // A harmless key, pressed and pressed back: keep-awake on, then off.
            if only == "deck", let awake = model.deck?.keys.first(where: { $0.action == .keepAwake }) {
                model.press(awake)
                await wait(1.2)
                snap("deck-pressed")
                await wait(2)
                snap("deck-awake-on")
                model.press(awake)
                await wait(3)
                snap("deck-awake-off")
            }
            if only == "deck", let board = model.deck?.keys.first(where: { model.deck?.isSoundboard($0.id) == true }) {
                NotificationCenter.default.post(name: deckFolder, object: board.id)
                await wait(4)
                snap("deck-soundboard")
                if let hihuu = model.deck?.folder(board.id)?.first(where: { $0.title == "HiHuu" }) {
                    model.press(hihuu)
                    await wait(0.6)
                    snap("deck-soundboard-playing")
                }
                await wait(3)
                NotificationCenter.default.post(name: deckFolder, object: nil)
                await wait(3)
            }
            NotificationCenter.default.post(name: deckSide, object: true)
            await wait(3)
            snap("deck-side")
            NotificationCenter.default.post(name: deckSide, object: false)
            await wait(2)
        }
        model.tab = .home
        await wait(1)
        guard only == nil else {
            try? "done".write(to: dir.appendingPathComponent("DONE"), atomically: true, encoding: .utf8)
            return
        }

        model.showingSettings = true
        await wait(1.6)
        await snapPage("settings")
        model.showingSettings = false
        await wait(1.2)

        model.showingFiles = true
        await wait(2.5)
        await snapPage("files")
        model.showingFiles = false
        await wait(1.2)

        model.showingCamera = true
        await wait(3)
        snap("camera")
        model.showingCamera = false
        await wait(1.2)

        StandByWatch.shared.open()
        await wait(2.5)
        snap("standby")
        StandByWatch.shared.close()
        await wait(1.2)

        try? "done".write(to: dir.appendingPathComponent("DONE"), atomically: true, encoding: .utf8)
    }
}
#endif
