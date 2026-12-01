// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import SwiftUI

/// Zenith fork: Settings → iPhone & Watch, Expiry. When Pocket on the paired
/// iPhone stops opening (a free Apple ID's 7 days), once the phone has said,
/// in the warning colour on the last day and the error colour once expired,
/// with how to reinstall behind the ⓘ; then the island reminder's switch,
/// on by default. The section only reads `PocketStore.expiry` and writes the
/// switch; PocketExpiryReminder does the rest.
struct PocketExpirySection: View {
    @ObservedObject private var store = PocketStore.shared
    @AppStorage(PocketDefaults.expiryReminder) private var remind = true

    private let text = ZenithStrings.pocketExpiry(.enUS)

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketExpiry) {
            if let expiry = store.expiry {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    PocketExpiryLine(record: expiry, now: context.date, text: text)
                }
            }
            ZenithRow(text.remind, isOn: $remind, info: text.remindCaption)
        }
        .onChange(of: remind) { _, _ in ZenithNoticeCenter.shared.syncWithPreferences() }
    }
}

/// "Pocket on Faiz’s iPhone expires in 3 days (Thu 4 Dec)", its ⓘ saying
/// why and how to reinstall.
private struct PocketExpiryLine: View {
    let record: PocketExpiryRecord
    let now: Date
    let text: ZenithPocketExpiryStrings

    var body: some View {
        let tone = PocketExpiryText.tone(record, now: now)
        let line = PocketExpiryText.line(record, now: now, locale: L10n.shared.language.formattingLocale(), text: text)
        HStack(spacing: 10) {
            Image(systemName: tone == .normal ? "iphone" : PocketExpiryText.symbol)
                .font(.system(size: 15))
                .foregroundStyle(color(tone))
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(line)
                .font(ZenithType.body)
                .foregroundStyle(tone == .normal ? Color.primary : color(tone))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHint(text.info)
            ZenithInfoButton(title: line, text: text.info)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }

    private func color(_ tone: PocketExpiryText.Tone) -> Color {
        switch tone {
        case .normal: return .secondary
        case .lastDay: return ZenithStatus.warning
        case .expired: return ZenithStatus.error
        }
    }
}
