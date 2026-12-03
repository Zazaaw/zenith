// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

// Zenith fork: the full layer in the Apple Music style. The cover's own
// colours, blurred, drift slowly behind everything; the square cover with the
// song, its progress, where it plays from and its buttons sits on the left;
// the lyrics are large on the right, the sung line bright with its words
// filling as they're sung, the lines before and after it fainter and softer,
// and each line moves on a spring a beat after the one above it. A pause in
// the singing shows three breathing dots. The corners (clock, top row,
// account, login hint) stay the full layer's own.

extension ZenithLockScreenMusicStyle {
    /// The name of the app the song plays from, for the line under the progress.
    @MainActor static func sourceName(_ playback: NotchPlayback?) -> String? {
        guard let pid = playback?.commandContext?.pid,
              let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return app.localizedName
    }
}

// MARK: - Backdrop

/// The blurred cover twice, larger than the screen, turning slowly in opposite
/// directions under a dim: the cover's colours drifting. It only moves while
/// the layer shows, and stays still under Reduce Motion or Battery Saver.
struct ZenithLockScreenMusicBackdrop: View {
    let image: NSImage?
    let base: Color
    let dim: Double
    let size: CGSize
    let live: Bool
    @ObservedObject private var appearance = ZenithAppearance.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moving = live && !reduceMotion && !appearance.isSavingBattery
        ZStack {
            base
            if let image {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { context in
                    let t = moving ? context.date.timeIntervalSinceReferenceDate : 0
                    let side = max(size.width, size.height) * 1.6
                    ZStack {
                        layer(image, side: side * 1.0)
                            .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 360) * 4))
                            .offset(x: sin(t / 11) * size.width * 0.06, y: cos(t / 13) * size.height * 0.05)
                        layer(image, side: side * 1.15)
                            .rotationEffect(.degrees(-t.truncatingRemainder(dividingBy: 360) * 3 + 140))
                            .offset(x: cos(t / 9) * size.width * 0.08, y: sin(t / 12) * size.height * 0.06)
                            .opacity(0.65)
                    }
                    .frame(width: size.width, height: size.height)
                    .saturation(1.25)
                }
            }
            // Darker towards the edges, so the lyrics always read.
            // Darker towards the edges, and never light enough to wash out white lyrics.
            Color.black.opacity(max(0.45, dim))
            RadialGradient(colors: [.black.opacity(0), .black.opacity(0.45)],
                           center: UnitPoint(x: 0.3, y: 0.4), startRadius: 0, endRadius: max(size.width, size.height) * 0.75)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    private func layer(_ image: NSImage, side: CGFloat) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.medium)
            .frame(width: side, height: side)
    }
}

// MARK: - Player

/// The square cover, the song and where it plays from, its progress and its buttons.
struct ZenithLockScreenMusicPlayer: View {
    let playback: NotchPlayback
    let artwork: NSImage?
    let source: String?
    let metrics: ZenithLockScreenMusicMetrics
    let ink: Color
    let preview: Bool
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let side = metrics.coverSide
        VStack(alignment: .leading, spacing: 0) {
            cover(side: side)
            Text(playback.track.title ?? FeatureStrings.radialMenu(l10n.language).mediaNowPlaying)
                .font(.system(size: metrics.titleSize, weight: .bold))
                .tracking(-0.3)
                .foregroundStyle(ink)
                .lineLimit(1)
                .padding(.top, metrics.metaGap)
            if let byline = byline {
                Text(byline)
                    .font(.system(size: metrics.artistSize, weight: .regular))
                    .foregroundStyle(ink.opacity(0.6))
                    .lineLimit(1)
                    .padding(.top, 3 * metrics.scale)
            }
            if playback.duration > 0 {
                progress.padding(.top, metrics.progressGap)
            }
            ZenithLockScreenTransport(playback: playback, sideSize: 26 * metrics.scale, mainSize: 34 * metrics.scale,
                                      spacing: 40 * metrics.scale, buttonWidth: 56 * metrics.scale,
                                      buttonHeight: 44 * metrics.scale, ink: ink, preview: preview)
                .frame(width: side)
                .padding(.top, metrics.controlsGap)
        }
        .frame(width: side, alignment: .leading)
    }

    /// "Artist — Album", or whichever of the two is known.
    private var byline: String? {
        switch (playback.track.artist, playback.track.album) {
        case let (artist?, album?) where !album.isEmpty: return "\(artist) — \(album)"
        case let (artist?, _): return artist
        case let (nil, album?): return album
        default: return nil
        }
    }

    private func cover(side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.035, style: .continuous)
        return Group {
            if let artwork {
                Image(nsImage: artwork).resizable().interpolation(.high).scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.22, weight: .light))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: side * 0.09, y: side * 0.05)
        .accessibilityHidden(true)
    }

    private var progress: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !playback.isPlaying)) { context in
            let position = playback.position(at: context.date)
            let fraction = min(1, max(0, position / playback.duration))
            VStack(spacing: 9 * metrics.scale) {
                Capsule()
                    .fill(ink.opacity(0.22))
                    .overlay(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.85)).frame(width: metrics.coverSide * fraction)
                    }
                    .frame(width: metrics.coverSide, height: metrics.barHeight)
                ZStack {
                    HStack {
                        Text(NotchLockScreenSupport.timestamp(position))
                        Spacer()
                        Text("−" + NotchLockScreenSupport.timestamp(playback.duration - position))
                    }
                    Text(source ?? ZenithLockScreenMusicText.fallbackSource)
                        .lineLimit(1)
                }
                .font(.system(size: metrics.timesSize, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ink.opacity(0.55))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Lyrics

/// The large lyrics on the right: the window of lines around the sung one,
/// each placed by `ZenithLockScreenLyricStack` and moving on its own spring a
/// beat after the one above it.
struct ZenithLockScreenMusicLyrics: View {
    let lyrics: NotchLyrics
    let playback: NotchPlayback
    let offset: Double
    let metrics: ZenithLockScreenMusicMetrics
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = metrics.size
        TimelineView(.explicit(lyrics.changeDates(for: playback, offset: offset, from: .now))) { context in
            let active = lyrics.activeIndex(at: playback.position(at: context.date), offset: offset)
            lines(active: active)
        }
        .frame(width: metrics.lyricsWidth, height: metrics.lyricMiddle * 2)
        .padding(.leading, metrics.lyricsLeft)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .mask {
            LinearGradient(stops: [
                .init(color: .clear, location: 0.06),
                .init(color: .black, location: 0.22),
                .init(color: .black, location: 0.8),
                .init(color: .clear, location: 0.96),
            ], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
    }

    private func lines(active: Int?) -> some View {
        let anchor = active ?? -1
        return ZenithLockScreenLyricStack(spacing: metrics.lineGap) {
            ForEach(ZenithLockScreenMusicStyle.window(lineCount: lyrics.lines.count, active: active), id: \.self) { index in
                let distance = index - anchor
                line(index, distance: distance)
                    .layoutValue(key: ZenithLockScreenSungLineKey.self, value: index == active)
                    .transition(.opacity)
                    .animation(reduceMotion ? IslandMotion.easeInOut(0.25)
                               : .spring(response: 0.6, dampingFraction: 0.8)
                                   .delay(Double(max(0, distance)) * ZenithLockScreenMusicStyle.cascade),
                               value: active)
            }
        }
    }

    @ViewBuilder private func line(_ index: Int, distance: Int) -> some View {
        let look = ZenithLockScreenMusicStyle.look(distance)
        Group {
            if lyrics.lines[index].text.isEmpty {
                ZenithLockScreenBreathingDots(size: metrics.lyricSize * 0.3, ink: ink,
                                              moving: distance == 0 && playback.isPlaying && !reduceMotion)
                    .padding(.vertical, metrics.lyricSize * 0.3)
            } else {
                // The sung line always fills word by word in this style.
                ZenithLockScreenSungLine(lyrics: lyrics, index: index, playback: playback, offset: offset,
                                         karaoke: distance == 0, ink: ink, sungOpacity: 1, restOpacity: 0.32)
                    .font(.system(size: metrics.lyricSize, weight: .heavy))
                    .tracking(-0.025 * metrics.lyricSize)
                    .lineSpacing(metrics.lyricSize * 0.05)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .white.opacity(distance == 0 ? 0.16 : 0), radius: metrics.lyricSize * 0.35)
            }
        }
        .frame(width: metrics.lyricsWidth, alignment: .leading)
        .opacity(look.opacity)
        .blur(radius: look.blur * metrics.scale)
    }
}

/// Three dots breathing in turn, for a pause in the singing.
struct ZenithLockScreenBreathingDots: View {
    let size: CGFloat
    let ink: Color
    let moving: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { context in
            let t = moving ? context.date.timeIntervalSinceReferenceDate : 0
            HStack(spacing: size) {
                ForEach(0..<3, id: \.self) { dot in
                    let phase = moving ? (sin(t * 2.4 - Double(dot) * 0.8) + 1) / 2 : 1
                    Circle()
                        .fill(ink.opacity(0.35 + 0.6 * phase))
                        .frame(width: size, height: size)
                        .scaleEffect(0.7 + 0.3 * phase)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The style's own words (English in every language, as Zenith's pages are).
enum ZenithLockScreenMusicText {
    static let fallbackSource = "Music"
    static let style = "Style"
    static let styleCaption = "How the full-screen lyrics are laid out."
    static let classic = "Classic"
    static let appleMusic = "Apple Music"
    static let backgroundNote = "The Apple Music style always uses the cover's colours, blurred and moving slowly."
}
