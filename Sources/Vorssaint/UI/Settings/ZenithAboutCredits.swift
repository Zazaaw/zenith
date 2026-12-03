// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// Zenith fork: About's "Made with" list. Each part of Zenith that comes from
/// someone else's work, with "Made by" and its maker, the project and its
/// licence, and a link; the upstream toolkit first and Zenith's own part last,
/// so the page never reads as if one person built everything.
struct ZenithAboutCredits: View {
    private typealias Text_ = ZenithAboutCreditsText

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ZenithRadius.panel, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Text_.title)
                    .font(ZenithType.sectionTitle)
                    .tracking(ZenithType.sectionTitleTracking)
                    .accessibilityAddTraits(.isHeader)
                Text(Text_.caption)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(Text_.credits.enumerated()), id: \.element.id) { index, credit in
                    if index > 0 { Divider().overlay(ZenithSurface.hairline) }
                    row(credit)
                }
            }
            .background(ZenithSurface.cardFill, in: shape)
            .overlay(shape.strokeBorder(ZenithSurface.hairline))
        }
    }

    private func row(_ credit: Text_.Credit) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: credit.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(ZenithSurface.cardFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ZenithSurface.hairline))
            VStack(alignment: .leading, spacing: 2) {
                Text(credit.feature)
                    .font(.system(size: 13, weight: .semibold))
                (Text(Text_.madeBy + " ").foregroundStyle(.secondary) + Text(credit.maker))
                    .font(.system(size: 12.5))
                Text(verbatim: "\(credit.project) · \(credit.license)")
                    .font(ZenithType.mono(10.5))
                    .foregroundStyle(.tertiary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let url = URL(string: credit.link) {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(credit.link)
                .accessibilityLabel(Text(verbatim: "\(credit.project): \(credit.link)"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}
