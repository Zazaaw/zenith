// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if DEBUG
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
        ]
        for (tab, name) in tabs {
            model.tab = tab
            await wait(tab == .home ? 1.5 : 2.2)
            await snapPage(name)
        }
        model.tab = .home
        await wait(1)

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
