// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// Zenith fork: Pocket's expiry in the catalog: the island's two notices
/// (`ONLY=capsule-pocket-expiry`) and the Expiry section of Settings →
/// iPhone & Watch on a paired phone, a few days out, on the last day and
/// expired (`ONLY=kit-pocket-expiry`), in Dark and Light Mode.
@MainActor
extension CatalogShots {
    static let pocketExpiryPhone = "Faiz’s iPhone"

    static var pocketExpiryCapsules: [CatalogShot] {
        let text = ZenithStrings.pocketExpiry(.enUS)
        func capsule(_ id: String, _ notice: PocketExpiryNotice, phone: String,
                     expiresIn: TimeInterval) -> CatalogShot {
            capsuleNotice(id) {
                let record = PocketExpiryRecord(expiresAt: CatalogSamples.now.addingTimeInterval(expiresIn), phone: phone)
                let words = PocketExpiryText.notice(notice, record: record, now: CatalogSamples.now, text: text)
                return ZenithNotice(kind: .pocketExpiry, key: ZenithNoticeKey.pocketExpiry, title: words.title,
                                    subtitle: words.subtitle,
                                    glyph: .symbol(PocketExpiryText.symbol, notice == .expired ? .red : .amber))
            }
        }
        // A day ahead lands on tomorrow's date whatever the hour the catalog runs.
        return [
            capsule("capsule-pocket-expiry-tomorrow", .tomorrow, phone: pocketExpiryPhone, expiresIn: 24 * 3600),
            capsule("capsule-pocket-expiry-expired", .expired, phone: pocketExpiryPhone, expiresIn: -60),
            capsule("capsule-pocket-expiry-long", .tomorrow, phone: longDevice, expiresIn: 24 * 3600),
        ]
    }

    static var kitPocketExpiry: [CatalogShot] {
        let states: [(String, TimeInterval?)] = [
            ("days", 3 * 86_400 + 3600),
            ("last-day", 5 * 3600),
            ("expired", -2 * 86_400),
            ("unknown", nil),
        ]
        var shots: [CatalogShot] = []
        for (name, expiresIn) in states {
            for (suffix, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                var shot = settings("kit-pocket-expiry-\(name)-\(suffix)", page: .pocket,
                                    preferences: [PocketDefaults.enabled: true], settle: 1.5, height: 1500) {
                    PocketStore.shared.catalogPose(pairing: false)
                    PocketExpiryReminder.shared.catalogPose(expiresIn.map {
                        PocketExpiryRecord(expiresAt: Date().addingTimeInterval($0), phone: pocketExpiryPhone)
                    })
                }
                shot.appearance = appearance
                shots.append(shot)
            }
        }
        return shots
    }
}
#endif
