// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual
// Lid Fold is adapted from Softfold by Reff Wu (MIT) and Lid Plane by Jhey
// (GPL-3.0-or-later) — see the notice in About and in LidFoldRenderer.swift.

import AppKit
import SwiftUI

/// Zenith fork: Settings → Lid Fold, a feature page on the Settings kit
/// (docs/SETTINGS-KIT.md): the hero with the master switch (which asks for
/// Screen Recording and takes the open angle from the lid the first time it
/// turns on), the fold drawn over a sample desktop on the stage, the lid's
/// live angle and the open angle, how strong the fold is, More options, and
/// the credit. Everything writes `LidFoldDefaults`; `LidFoldService` follows.
struct LidFoldSettingsPage: View {
    @ObservedObject private var service = LidFoldService.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(LidFoldDefaults.enabled) private var enabled = false
    @AppStorage(LidFoldDefaults.openAngle) private var openAngle = LidFoldAngles.defaultOpen
    @AppStorage(LidFoldDefaults.tilt) private var tilt = 1.0
    @AppStorage(LidFoldDefaults.blur) private var blur = 1.0
    @AppStorage(LidFoldDefaults.shade) private var shade = 1.0
    @AppStorage(LidFoldDefaults.refocus) private var refocus = true
    @AppStorage(LidFoldDefaults.shortcut) private var shortcut = ""
    @State private var shortcutMessage: String?
    @State private var calibrationRefused = false
    @State private var stageState = 1
    @State private var showsLicense = false

    private let text = ZenithStrings.lidFold(.enUS)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZenithHero(title: text.title, subtitle: text.subtitle, chips: chips,
                           isOn: Binding(get: { enabled }, set: { service.setEnabled($0) }),
                           switchLabel: text.enable, switchHint: text.enableHint, animation: .lidFold)
                    .zenithSectionAnchor(.zenithLidFold, cornerRadius: ZenithKitSurface.heroRadius + 6, inset: 6)
                if service.sensorPresent == false {
                    ZenithCallout(.info, title: text.noSensorTitle, text.noSensor)
                }
                if enabled, service.sensorPresent != false, !permissions.screenRecording {
                    ZenithCallout(.warning, text.permissionNeeded)
                    CapturePermissionSection(kind: .screenRecording)
                }
                stage
                Group {
                    lid
                    look
                }
                .disabled(service.sensorPresent == false)
                .opacity(service.sensorPresent == false ? 0.5 : 1)
                credit
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear { service.watch(true) }
        .onDisappear { service.watch(false) }
    }

    private var foldLook: LidFoldLook { LidFoldLook(tilt: tilt, blur: blur, shade: shade) }

    private var chips: [ZenithChip] {
        var chips: [ZenithChip] = []
        if enabled {
            let status = service.status
            let dot: Color? = switch status {
            case .folding: ZenithStatus.progress
            case .waiting, .inFocus: ZenithStatus.success
            case .needsPermission, .paused, .noSensor: ZenithStatus.warning
            case .off, .checking: nil
            }
            if status != .off { chips.append(ZenithChip(text.status(status), dot: dot)) }
        } else if service.sensorPresent == false {
            chips.append(ZenithChip(text.statusNoSensor))
        }
        chips.append(ZenithChip(text.openChip(openAngle)))
        if let degree = service.degree { chips.append(ZenithChip("\(text.angleChip) \(text.degrees(degree))")) }
        return chips
    }

    // MARK: Stage

    private static let stageProgress = [0.0, 0.45, 0.85]

    private var stage: some View {
        ZenithStage(caption: text.stageCaption, states: [text.stageOpen, text.stageHalf, text.stageFolded],
                    selection: $stageState, height: 230) {
            LidFoldStageArt(progress: Self.stageProgress[min(max(stageState, 0), 2)], shape: foldLook.shape)
        }
    }

    // MARK: Lid

    private var lid: some View {
        ZenithSection(text.lidSection, anchor: .zenithLidFoldLid, footer: text.lidFooter) {
            ZenithRow(text.liveAngle, info: text.liveAngleInfo) {
                Text(verbatim: service.degree.map(text.degrees) ?? text.noReading)
                    .font(ZenithType.figures(13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ZenithRow(text.openAngle, value: Binding(get: { LidFoldAngles.sanitizedOpen(openAngle) },
                                                     set: { openAngle = $0.rounded() }),
                      in: LidFoldAngles.openRange, step: 1, info: text.openAngleInfo,
                      valueLabel: text.degrees(Int(LidFoldAngles.sanitizedOpen(openAngle).rounded())))
            ZenithRow(text.fromTheLid, info: text.useCurrentAngleInfo,
                      essential: calibrationRefused ? text.currentAngleRefused : nil, button: text.useCurrentAngle) {
                calibrationRefused = !service.useCurrentAngle()
            }
        }
    }

    // MARK: Look

    private var look: some View {
        ZenithSection(text.lookSection, anchor: .zenithLidFoldLook, footer: text.batteryNote) {
            ZenithRow(text.tilt, value: $tilt, in: 0...1, info: text.tiltInfo, valueLabel: text.percent(tilt),
                      minimumSymbol: "rectangle", maximumSymbol: "perspective")
            ZenithRow(text.blur, value: $blur, in: 0...1, info: text.blurInfo, valueLabel: text.percent(blur),
                      minimumSymbol: "circle", maximumSymbol: "aqi.medium")
            shortcutRow
            ZenithMoreOptions(id: "lidFold", anchors: [.zenithLidFoldMore]) {
                ZenithRow(text.refocus, isOn: $refocus, info: text.refocusInfo)
                    .zenithSectionAnchor(.zenithLidFoldMore, cornerRadius: 10, inset: 4)
                ZenithRow(text.shade, value: $shade, in: 0...1, info: text.shadeInfo, valueLabel: text.percent(shade))
            }
        }
    }

    private var shortcutRow: some View {
        let s = l10n.s
        let warning = shortcutMessage ?? (service.shortcutRefused ? s.shortcutNotCaptured : nil)
        return ZenithRow(text.shortcut, info: text.shortcutInfo, warning: warning, shortcut: {
            ShortcutRecorderButton(
                shortcut: GlobalShortcut(storageValue: shortcut) ?? .radialMenuDefault,
                isEnabled: true,
                waitingTitle: s.shortcutPressKeys,
                emptyTitle: shortcut.isEmpty ? s.shortcutNone : nil,
                clearAction: {
                    shortcutMessage = nil
                    shortcut = ""
                    service.syncShortcut()
                },
                notCapturedAction: { shortcutMessage = s.shortcutNotCaptured },
                recordingChanged: { recording in if recording { shortcutMessage = nil } },
                invalidAction: { shortcutMessage = s.shortcutInvalid },
                captureAction: { captured in
                    if let owner = service.conflict(for: captured) {
                        shortcutMessage = s.shortcutConflictFormat.replacingOccurrences(of: "%@", with: owner)
                        return
                    }
                    shortcutMessage = nil
                    shortcut = captured.storageValue
                    service.syncShortcut()
                }
            )
        })
    }

    // MARK: Credit

    private var credit: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZenithFootnote(text.licenceLine)
                Button(showsLicense ? text.hideLicense : text.showLicense) { showsLicense.toggle() }
                    .buttonStyle(.link)
                    .font(ZenithType.caption)
            }
            if showsLicense {
                Text(verbatim: LidFoldCredits.softfoldLicense)
                    .font(ZenithType.mono(10))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
            }
        }
    }
}

// MARK: - Stage art

/// The fold drawn by the real renderer over a sample desktop, offscreen,
/// once per state and look. Until it is ready (or without Metal) the flat
/// sample shows.
struct LidFoldStageArt: View {
    let progress: Double
    let shape: LidFoldShape
    @State private var image: CGImage?

    private struct Key: Equatable {
        let progress: Double
        let shape: LidFoldShape
    }

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(decorative: LidFoldSampleDesktop.image, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.25)))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .padding(.vertical, 12)
        .task(id: Key(progress: progress, shape: shape)) {
            image = await LidFoldStageArt.render(progress: progress, shape: shape)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ZenithStrings.lidFold(.enUS).stageCaption)
    }

    /// One still at a time from one renderer, off the main thread.
    static func render(progress: Double, shape: LidFoldShape) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            LidFoldStill.render(LidFoldSampleDesktop.image, progress: progress, shape: shape)
        }.value
    }
}

/// The offscreen still renderer, made once and used one still at a time.
enum LidFoldStill {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var renderer: LidFoldRenderer?
    nonisolated(unsafe) private static var failed = false

    static func render(_ image: CGImage, progress: Double, shape: LidFoldShape) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if renderer == nil, !failed {
            renderer = try? LidFoldRenderer.make()
            failed = renderer == nil
        }
        return renderer?.still(image, progress: progress, shape: shape)
    }
}

/// A sample desktop for the stage and the catalog: a wallpaper in Zenith's
/// indigo to coral, a menu bar, two windows and a Dock. Drawn with
/// CoreGraphics only, so any thread may draw it.
enum LidFoldSampleDesktop {
    static let image: CGImage = draw(width: 1280, height: 800)

    static func draw(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: space, components: [r, g, b, a])!
        }
        // Wallpaper.
        let wallpaper = CGGradient(colorsSpace: space, colors: [color(0.2, 0.18, 0.55), color(0.55, 0.3, 0.7),
                                                                color(0.98, 0.5, 0.45)] as CFArray,
                                   locations: [0, 0.55, 1])!
        context.drawLinearGradient(wallpaper, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        context.setFillColor(color(1, 1, 1, 0.12))
        context.fillEllipse(in: CGRect(x: w * 0.55, y: h * 0.45, width: w * 0.5, height: w * 0.5))
        // Menu bar.
        context.setFillColor(color(1, 1, 1, 0.28))
        context.fill(CGRect(x: 0, y: h - 28, width: w, height: 28))
        context.setFillColor(color(0, 0, 0, 0.55))
        for (x, width) in [(18.0, 16.0), (48.0, 46.0), (104.0, 30.0), (144.0, 36.0), (190.0, 44.0)] {
            context.fill(CGRect(x: x, y: h - 19, width: width, height: 10))
        }
        for x in stride(from: w - 210, to: w - 20, by: 34) {
            context.fill(CGRect(x: x, y: h - 19, width: 20, height: 10))
        }
        // Windows.
        func window(_ frame: CGRect, accent: CGColor, lines: Int) {
            let path = CGPath(roundedRect: frame, cornerWidth: 12, cornerHeight: 12, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0, 0, 0, 0.35))
            context.addPath(path)
            context.setFillColor(color(0.97, 0.97, 0.98))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(path)
            context.clip()
            context.setFillColor(color(0.9, 0.9, 0.92))
            context.fill(CGRect(x: frame.minX, y: frame.maxY - 36, width: frame.width, height: 36))
            for (index, light) in [color(1, 0.37, 0.34), color(1, 0.74, 0.18), color(0.16, 0.79, 0.25)].enumerated() {
                context.setFillColor(light)
                context.fillEllipse(in: CGRect(x: frame.minX + 14 + CGFloat(index) * 20, y: frame.maxY - 24,
                                               width: 12, height: 12))
            }
            context.setFillColor(accent)
            context.fill(CGRect(x: frame.minX + 24, y: frame.maxY - 86, width: frame.width * 0.45, height: 22))
            context.setFillColor(color(0.55, 0.56, 0.6))
            for line in 0..<lines {
                let width = frame.width * [0.82, 0.7, 0.88, 0.6, 0.76, 0.5, 0.8][line % 7]
                context.fill(CGRect(x: frame.minX + 24, y: frame.maxY - 122 - CGFloat(line) * 26,
                                    width: width - 24, height: 10))
            }
            context.restoreGState()
        }
        window(CGRect(x: w * 0.07, y: h * 0.24, width: w * 0.5, height: h * 0.62), accent: color(0.35, 0.3, 0.85),
               lines: 12)
        window(CGRect(x: w * 0.5, y: h * 0.17, width: w * 0.42, height: h * 0.46), accent: color(0.95, 0.45, 0.4),
               lines: 7)
        // Dock.
        let dock = CGRect(x: w * 0.28, y: 10, width: w * 0.44, height: 62)
        context.addPath(CGPath(roundedRect: dock, cornerWidth: 18, cornerHeight: 18, transform: nil))
        context.setFillColor(color(1, 1, 1, 0.35))
        context.fillPath()
        let icons = [color(0.25, 0.55, 1), color(0.3, 0.8, 0.45), color(1, 0.6, 0.2), color(0.9, 0.3, 0.45),
                     color(0.6, 0.4, 0.95), color(0.2, 0.75, 0.85), color(0.95, 0.8, 0.25), color(0.45, 0.45, 0.5)]
        for (index, icon) in icons.enumerated() {
            let x = dock.minX + 14 + CGFloat(index) * (dock.width - 28) / CGFloat(icons.count)
            context.addPath(CGPath(roundedRect: CGRect(x: x, y: dock.minY + 9, width: 44, height: 44),
                                   cornerWidth: 11, cornerHeight: 11, transform: nil))
            context.setFillColor(icon)
            context.fillPath()
        }
        return context.makeImage()!
    }
}

// MARK: - Credits

/// Zenith fork: the credit for Lid Fold, on its page and in About beside the
/// others: Softfold by Reff Wu (MIT, its notice in full as the licence asks)
/// and Lid Plane by Jhey (GPL-3.0-or-later, Zenith's own licence).
struct LidFoldCredits: View {
    @State private var showsLicense = false
    private let text = ZenithStrings.lidFold(.enUS)
    static let softfoldLink = "https://github.com/ReffWu/softfold"
    static let lidPlaneLink = "https://github.com/jh3y/lid-plane"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ZenithRadius.panel, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            credit(text.softfoldCredit, link: Self.softfoldLink)
            credit(text.lidPlaneCredit, link: Self.lidPlaneLink)
            Button(showsLicense ? text.hideLicense : text.showLicense) { showsLicense.toggle() }
                .buttonStyle(.link)
                .font(ZenithType.footnote)
            if showsLicense {
                Text(verbatim: Self.softfoldLicense)
                    .font(ZenithType.mono(10))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(ZenithSurface.cardFill, in: shape)
        .overlay(shape.strokeBorder(ZenithSurface.hairline))
    }

    private func credit(_ line: String, link: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let url = URL(string: link) {
                Link(destination: url) { Text(verbatim: link).font(ZenithType.mono(10.5)) }
            }
        }
    }

    /// Softfold's licence, verbatim.
    static let softfoldLicense = """
    MIT License

    Copyright (c) 2026 Reff Wu (Softfold)
    Copyright (c) 2026 Noveum.ai (Hinge, the project Softfold was forked from)

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.
    """
}
