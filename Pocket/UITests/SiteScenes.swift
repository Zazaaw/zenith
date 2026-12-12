// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import XCTest

/// The site's Pocket scenes, played on the made-up Mac (`-PocketDemo`) at a
/// person's pace while the Simulator records:
///
///     xcrun simctl io booted recordVideo files.mov &
///     xcodebuild test -project Pocket.xcodeproj -scheme Pocket \
///         -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
///         -only-testing:PocketUITests/SiteScenes/testFiles
///
/// Each test prints when its scene starts ("SCENE <name> <time>") so the
/// recording can be cut there.
@MainActor
final class SiteScenes: XCTestCase {
    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PocketDemo"] + arguments
        app.launch()
        return app
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func mark(_ scene: String) {
        print("SCENE \(scene) \(Date().timeIntervalSince1970)")
    }

    private func element(_ app: XCUIApplication, startingWith label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    /// Files on Mac: Documents, a PDF down to the phone, then open in Quick Look.
    func testFiles() {
        let app = launch(["-PocketDemoTab", "mac"])
        pause(4)
        let card = element(app, startingWith: "Files on Mac")
        for _ in 0..<6 where !card.isHittable { app.swipeUp(velocity: .slow) }
        pause(0.8)
        mark("files")
        card.tap()
        pause(1.8)
        element(app, startingWith: "Documents").tap()
        pause(1.6)
        let brief = element(app, startingWith: "Brief")
        XCTAssertTrue(brief.waitForExistence(timeout: 3))
        brief.tap()
        pause(3.2)
        brief.tap()
        // Quick Look takes a moment over its first PDF; the cut skips it.
        pause(7)
    }

    /// Remote, the Mac locked: Unlock, and it's open.
    func testUnlock() {
        let app = launch(["-PocketDemoTab", "remote", "-PocketDemoLocked", "-pocket.remote.lastMode", "trackpad"])
        pause(4)
        mark("unlock")
        pause(1.2)
        let unlock = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Unlock'")).firstMatch
        XCTAssertTrue(unlock.waitForExistence(timeout: 3))
        unlock.tap()
        pause(3.5)
    }
}
