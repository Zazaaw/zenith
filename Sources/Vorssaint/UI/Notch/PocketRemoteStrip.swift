// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

// Zenith fork: the island while Pocket Remote shows this Mac's screen on the
// phone (PocketRemoteViewing), so nobody watches unnoticed. Left of the
// camera an iPhone in the purple macOS gives screen sharing; right of it,
// "Viewing". In the floating capsule, both in one row. Still: nothing moves,
// so it costs nothing while it stays. It takes the wings over whatever else
// the island shows, as Caps Lock does, and gives them back when it ends.

enum PocketRemoteStripLayout {
    static let labelFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    static let wing: CGFloat = 56

    static var labelWidth: CGFloat { NotchCapsuleLayout.width(PocketRemoteIslandText.label, font: labelFont) }

    static func stripWing(in geometry: NotchGeometry) -> CGFloat {
        max(wing, labelWidth + 24) + NotchTimerSupport.stripCameraGap
    }

    /// The floating capsule's row: the phone, then "Viewing".
    static func capsuleSurface(geometry: NotchGeometry) -> CGSize {
        let layout = NotchCapsuleLayout.self
        return layout.surface(content: layout.symbolWidth + layout.spacing + labelWidth,
                              maximum: layout.Maximum.activity, geometry: geometry)
    }

    static var tint: Color { ZenithIslandPalette.color(hex: PocketRemoteIslandText.tintHex) }
}

private struct PocketRemoteGlyph: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: PocketRemoteIslandText.symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(PocketRemoteStripLayout.tint)
    }
}

private struct PocketRemoteLabel: View {
    var body: some View {
        Text(PocketRemoteIslandText.label)
            .font(Font(PocketRemoteStripLayout.labelFont))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
    }
}

struct PocketRemoteActivityStrip: View {
    @ObservedObject var service: NotchService
    /// Where the island draws it: its own strip as of the last update, or
    /// another display's when the island shows on every display.
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var viewing = PocketRemoteViewing.shared

    var body: some View {
        NotchStripHold(true, shows: viewing.isShown) { _ in strip }
    }

    private var strip: some View {
        let geometry = displayGeometry ?? service.compactActivityGeometry
        let height = geometry.compactActivityContentHeight
        let wing = geometry.compactActivityWingWidth
        return HStack(spacing: 0) {
            PocketRemoteGlyph(size: min(14, NotchTimerSupport.stripIconSize(height: height)))
                .frame(width: wing, height: height)
            Color.clear.frame(width: geometry.compactActivityCameraGap)
            PocketRemoteLabel()
                .frame(width: wing, height: height)
        }
        .frame(height: height)
        .padding(.horizontal, geometry.compactActivityHorizontalPadding)
        .padding(.top, geometry.compactActivityTopPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PocketRemoteIslandText.isOn)
    }
}

/// The floating capsule's row: the phone, then "Viewing".
struct PocketRemoteCapsuleStrip: View {
    @ObservedObject var service: NotchService
    let size: CGSize
    /// Another display's capsule, when the island shows on every display.
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var viewing = PocketRemoteViewing.shared

    var body: some View {
        NotchStripHold(true, shows: viewing.isShown) { _ in row }
    }

    private var row: some View {
        let geometry = displayGeometry ?? service.geometry
        let layout = NotchCapsuleLayout.self
        let side = layout.side(geometry)
        return HStack(spacing: layout.spacing) {
            PocketRemoteGlyph(size: layout.symbolSize)
                .frame(width: layout.symbolWidth, height: layout.symbolWidth)
            PocketRemoteLabel()
            Spacer(minLength: 0)
        }
        .padding(.leading, side + layout.endPadding)
        .padding(.trailing, side + layout.endPadding)
        .frame(width: size.width, height: geometry.stripHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PocketRemoteIslandText.isOn)
    }
}
