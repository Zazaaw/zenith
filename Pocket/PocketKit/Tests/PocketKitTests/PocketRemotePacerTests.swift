// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct RemotePacerTests {
    @Test func staysUnderTheMacsLimit() {
        var pacer = PocketRemotePacer()
        let fits = (0..<PocketRemotePacer.limit).map { pacer.allow(at: now.addingTimeInterval(Double($0))) }
        #expect(fits.allSatisfy { $0 })
        #expect(PocketRemotePacer.limit < 10, "room left for a refresh and the iPhone")
        let over = pacer.allow(at: now.addingTimeInterval(10))
        #expect(!over)
        #expect(pacer.sent.count == PocketRemotePacer.limit, "a refused press isn't counted")
    }

    @Test func freesAPressAMinuteLater() {
        var pacer = PocketRemotePacer()
        for _ in 0..<PocketRemotePacer.limit { _ = pacer.allow(at: now) }
        #expect(pacer.wait(at: now.addingTimeInterval(20)) == 40)
        let early = pacer.allow(at: now.addingTimeInterval(59))
        #expect(!early)
        #expect(pacer.wait(at: now.addingTimeInterval(60)) == 0)
        let later = pacer.allow(at: now.addingTimeInterval(60))
        #expect(later)
    }

    @Test func waitsNothingWhileThereIsRoom() {
        var pacer = PocketRemotePacer()
        #expect(pacer.wait(at: now) == 0)
        _ = pacer.allow(at: now)
        #expect(pacer.wait(at: now) == 0)
    }

    @Test func lightPressesHaveMoreRoom() {
        var light = PocketRemotePacer(limit: PocketRemotePacer.lightLimit)
        let fits = (0..<60).map { light.allow(at: now.addingTimeInterval(Double($0) * 0.2)) }
        #expect(fits.allSatisfy { $0 }, "a crown turned for the volume isn't cut off")
        #expect(PocketRemotePacer.lightLimit < pocketLightPressesPerMinute)
        #expect(PocketRemoteAction.volumeUp.isLight && !PocketRemoteAction.lockScreen.isLight)
    }

    @Test func forgetsAClockThatWentBack() {
        var pacer = PocketRemotePacer()
        for _ in 0..<PocketRemotePacer.limit { _ = pacer.allow(at: now) }
        let back = pacer.allow(at: now.addingTimeInterval(-3600))
        #expect(back, "presses from the future don't count")
    }
}
