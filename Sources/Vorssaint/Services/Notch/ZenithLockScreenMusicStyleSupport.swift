// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation

// Zenith fork: the Apple Music style's pure rules for the lock screen's full
// layer (ZenithLockScreenMusicStyle.swift draws it): its sizes from the
// screen's, which lines show around the sung one and how each one looks.

/// The style's sizes, from the screen's: pure, so the tests reach them.
struct ZenithLockScreenMusicMetrics: Equatable {
    let size: CGSize

    var scale: CGFloat { min(size.width / 1512, size.height / 982) }
    var coverSide: CGFloat { (min(size.height * 0.39, size.width * 0.25)).rounded() }
    var columnLeft: CGFloat { (size.width * 0.08).rounded() }
    var titleSize: CGFloat { 22 * scale }
    var artistSize: CGFloat { 16 * scale }
    var metaGap: CGFloat { 28 * scale }
    var progressGap: CGFloat { 20 * scale }
    var barHeight: CGFloat { max(3, 5 * scale) }
    var timesSize: CGFloat { 12 * scale }
    var controlsGap: CGFloat { 16 * scale }
    /// The player's height, for centring it on the screen.
    var columnHeight: CGFloat {
        coverSide + metaGap + titleSize * 1.3 + artistSize * 1.4 + progressGap + barHeight + 9 * scale + timesSize * 1.3
            + controlsGap + 44 * scale
    }
    var columnTop: CGFloat { max(90 * scale, ((size.height - columnHeight) / 2 - 10 * scale).rounded()) }
    var lyricsLeft: CGFloat { (size.width * 0.42).rounded() }
    var lyricsWidth: CGFloat { (size.width - lyricsLeft - size.width * 0.05).rounded() }
    var lyricSize: CGFloat { (52 * scale).rounded() }
    var lineGap: CGFloat { (22 * scale).rounded() }
    /// Where the sung line's middle sits, a little above the screen's middle.
    var lyricMiddle: CGFloat { (size.height * 0.45).rounded() }
}

enum ZenithLockScreenMusicStyle {
    /// The blur the style's backdrop never goes under, in points.
    static let minimumBlur: Double = 60
    /// Lines shown before and after the sung one.
    static let previous = 2
    static let upcoming = 5
    /// The extra beat each line below waits before it moves.
    static let cascade: Double = 0.045

    /// How a line looks by its distance from the sung one (negative: sung already).
    static func look(_ distance: Int) -> (opacity: Double, blur: CGFloat) {
        if distance == 0 { return (1, 0) }
        if distance < 0 { return distance == -1 ? (0.4, 2.5) : (0.2, 5) }
        return (max(0.14, 0.42 - Double(distance - 1) * 0.08), min(12, CGFloat(distance) * 2.4))
    }

    /// The indices to draw around the sung line (or the first lines before any is sung).
    static func window(lineCount: Int, active: Int?) -> [Int] {
        guard lineCount > 0 else { return [] }
        let anchor = active ?? -1
        let first = max(0, anchor - previous)
        let last = min(lineCount - 1, anchor + upcoming)
        return first <= last ? Array(first...last) : []
    }
}

