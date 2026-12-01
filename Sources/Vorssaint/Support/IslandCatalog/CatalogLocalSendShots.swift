// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// Zenith fork: LocalSend in the catalog. Its Settings page with devices
/// nearby (`ONLY=kit-localsend`, Dark and Light); the island asking about
/// files coming in, hanging, floating and at its longest, and the endings
/// (`ONLY=capsule-localsend`); the drop zone and the send panel in its
/// states (`ONLY=drop-zones-localsend`, `ONLY=localsend-panel`). Sample
/// devices only: the catalog runs quiet, so LocalSend never starts.
@MainActor
extension CatalogShots {
    static let localSendFingerprint = "3F2A91C0D47B8E15A6C2F0938B7D4E61C5A8F2B09D3E7146A2B8C9D0E1F27384"

    static var kitLocalSend: [CatalogShot] {
        let states: [(String, [String: Any], CGFloat)] = [
            ("localsend", [LocalSendDefaults.enabled: true], 1500),
            ("localsend-open", [LocalSendDefaults.enabled: true, LocalSendDefaults.pin: "4821",
                                LocalSendDefaults.alias: "Studio MacBook",
                                ZenithMoreOptionsRule.key("localSend"): true], 1600),
            ("localsend-off", [LocalSendDefaults.enabled: false], 1500),
        ]
        var shots: [CatalogShot] = []
        for (name, preferences, height) in states {
            let on = preferences[LocalSendDefaults.enabled] as? Bool == true
            for (suffix, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                var shot = settings("kit-\(name)-\(suffix)", page: .localSend, preferences: preferences, settle: 1.5,
                                    height: height) {
                    LocalSendService.shared.catalogPose(status: on ? .ready : .off, encrypted: true,
                                                        fingerprint: localSendFingerprint,
                                                        devices: on ? LocalSendSamples.devices : [])
                }
                shot.appearance = appearance
                shots.append(shot)
            }
        }
        return shots
    }

    // MARK: The island's notices

    static var localSendCapsules: [CatalogShot] {
        let text = ZenithStrings.localSend(.enUS)
        func request(_ sender: String, symbol: String, files: [LocalSendFileInfo]) -> ZenithNotice {
            let words = LocalSendFormat.request(sender: sender, files: files, text: text)
            return ZenithNotice(kind: .localSendRequest, key: ZenithNoticeKey.localSendRequest("catalog"),
                                title: words.title, subtitle: words.subtitle,
                                glyph: .symbol(symbol, .hex(ZenithNoticeCenter.localSendTint)),
                                accessory: .choice(primary: text.accept, secondary: text.decline),
                                action: .localSendRequest("catalog"))
        }
        func ending(_ key: String, _ words: (title: String, subtitle: String), symbol: String,
                    tone: ZenithNotice.Tone) -> ZenithNotice {
            ZenithNotice(kind: .localSend, key: ZenithNoticeKey.localSend(key), title: words.title,
                         subtitle: words.subtitle, glyph: .symbol(symbol, tone))
        }
        let files = LocalSendSamples.files
        let floating = [DefaultsKey.notchSilhouette: NotchSilhouette.capsule.rawValue]
        return [
            capsuleNotice("capsule-localsend-request") { request("Pixel 8", symbol: "iphone", files: files) },
            capsuleNotice("capsule-localsend-request-one") {
                request("Studio PC", symbol: "pc", files: [files[2]])
            },
            capsuleNotice("capsule-localsend-request-floating", preferences: floating, geometry: capsule) {
                request("Pixel 8", symbol: "iphone", files: files)
            },
            capsuleNotice("capsule-localsend-request-long") {
                request("Samsung Galaxy Tab S9 Ultra of the Design Team", symbol: "ipad",
                        files: [LocalSendFileInfo(id: "1", fileName: "Quarterly review, final final (really final).key",
                                                  size: 1_240_000_000, fileType: "application/octet-stream")] + files)
            },
            capsuleNotice("capsule-localsend-received") {
                ending("received", LocalSendFormat.received(sender: "Pixel 8", saved: ["a", "b", "c"], expected: 3,
                                                            folder: "Downloads", text: text),
                       symbol: "tray.and.arrow.down.fill", tone: .green)
            },
            capsuleNotice("capsule-localsend-stopped") {
                ending("stopped", LocalSendFormat.received(sender: "Pixel 8", saved: ["a"], expected: 3,
                                                           folder: "Downloads", text: text),
                       symbol: "exclamationmark.triangle.fill", tone: .amber)
            },
            capsuleNotice("capsule-localsend-sent") {
                ending("sent", LocalSendFormat.sent(device: "Studio PC", files: 3, firstName: "IMG_2041.jpg",
                                                    bytes: 12_400_000, text: text),
                       symbol: "paperplane.fill", tone: .green)
            },
            capsuleNotice("capsule-localsend-declined") {
                ending("declined", (LocalSendFormat.fill(text.declined, ["device": "Studio PC"]), text.declinedDetail),
                       symbol: "hand.raised.fill", tone: .amber)
            },
        ]
    }

    // MARK: The drop zone and the send panel

    static var localSendInteractions: [CatalogShot] {
        let text = ZenithStrings.localSend(.enUS)
        let device = LocalSendSamples.devices[0]
        let files = LocalSendSamples.files.map {
            LocalSendOutgoingFile(url: URL(fileURLWithPath: "/tmp/" + $0.fileName), info: $0)
        }
        let total = files.reduce(Int64(0)) { $0 + $1.info.size }
        func panel(_ id: String, devices: [LocalSendDevice] = LocalSendSamples.devices,
                   _ configure: @escaping @MainActor (LocalSendPanelModel) -> Void) -> CatalogShot {
            CatalogShot(id: id, kind: .screen, settle: 0.5) {
                let model = LocalSendPanelModel()
                model.files = files
                configure(model)
                let view = ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.2, green: 0.24, blue: 0.36), Color(red: 0.07, green: 0.08, blue: 0.12)],
                                   startPoint: .top, endPoint: .bottom)
                    LocalSendPanelView(model: model, service: LocalSendService.shared, actions: .none, devices: devices)
                        .padding(.top, 24)
                }
                .environment(\.colorScheme, .dark)
                return (AnyView(view), CGSize(width: 420, height: 360))
            }
        }
        return [
            CatalogShot(id: "drop-zones-localsend", settle: 0.4) {
                island(pose {
                    $0.expanded = true
                    $0.selected = .files
                    $0.choosingFileDropDestination = true
                    $0.offersFilesDrop = true
                    $0.offersAirDrop = true
                    $0.airDropAvailable = true
                    $0.offersLocalSend = true
                    $0.targetsLocalSend = true
                })
            },
            panel("localsend-panel-choosing") { _ in },
            panel("localsend-panel-searching", devices: []) { _ in },
            panel("localsend-panel-waiting") { model in
                model.phase = .job(device)
                model.state = .waiting
            },
            panel("localsend-panel-pin") { model in
                model.phase = .job(device)
                model.state = .needsPIN(wrong: true)
                model.pin = "1234"
            },
            panel("localsend-panel-sending") { model in
                model.phase = .job(device)
                model.state = .sending(sent: total * 2 / 5, total: total)
            },
            panel("localsend-panel-incoming") { model in
                model.phase = .incoming(LocalSendIncoming(
                    id: "catalog", sender: LocalSendDeviceInfo(alias: "Pixel 8", deviceModel: "Google", deviceType: "mobile"),
                    host: "192.168.1.24", files: LocalSendSamples.files))
            },
            panel("localsend-panel-message") { model in
                let words = LocalSendFormat.sent(device: device.alias, files: files.count, firstName: "IMG_2041.jpg",
                                                 bytes: total, text: text)
                model.phase = .message(title: words.title, detail: words.subtitle, success: true)
            },
        ]
    }
}
#endif
