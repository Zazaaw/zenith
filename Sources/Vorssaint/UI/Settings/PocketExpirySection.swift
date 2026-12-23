// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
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
    @AppStorage(PocketDefaults.autoRenew) private var autoRenew = true
    @ObservedObject private var renewer = PocketRenewer.shared

    private let text = ZenithStrings.pocketExpiry(.enUS)

    var body: some View {
        ZenithSection(text.section, anchor: .zenithPocketExpiry) {
            if let expiry = store.expiry {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    PocketExpiryLine(record: expiry, now: context.date, text: text)
                }
            }
            ZenithRow(text.remind, isOn: $remind, info: text.remindCaption)
            // Zenith fork: renewing on its own (PocketRenewer), with each install note's state.
            ZenithRow(text.autoRenew, isOn: $autoRenew, info: text.autoRenewCaption)
            if renewer.records.isEmpty {
                ZenithRowStatus(text: text.notInstalledYet, symbol: "info.circle", color: .secondary)
            }
            ForEach(renewer.records) { record in
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    SideloadRenewRow(record: record, renewer: renewer, auto: autoRenew, now: context.date, text: text)
                }
            }
        }
        .onChange(of: remind) { _, _ in ZenithNoticeCenter.shared.syncWithPreferences() }
        .onChange(of: autoRenew) { _, _ in PocketRenewer.shared.sync() }
        .onAppear { PocketRenewer.shared.sync() }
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

/// Zenith fork: one renewable app: what is happening with it, Show Log once
/// an attempt has run, and Renew Now.
private struct SideloadRenewRow: View {
    let record: SideloadRecord
    @ObservedObject var renewer: PocketRenewer
    let auto: Bool
    let now: Date
    let text: ZenithPocketExpiryStrings

    var body: some View {
        let renewing = renewer.renewing == record.bundle
        let last = renewer.last[record.bundle]?.outcome
        let status = SideloadText.status(record, renewing: renewing, last: last, auto: auto, now: now,
                                         locale: L10n.shared.language.formattingLocale(), text: text)
        HStack(spacing: 10) {
            Group {
                if renewing { ProgressView().controlSize(.small) }
                else { Image(systemName: symbol(last)).foregroundStyle(color(last)) }
            }
            .frame(width: 22)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).font(ZenithType.body)
                Text(status).font(ZenithType.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if last != nil, !renewing {
                Button(text.renewLog) { NSWorkspace.shared.open(SideloadRenewRules.log(for: record)) }
            }
            Button(text.renewNow) { renewer.renewNow(record.bundle) }
                .disabled(renewer.renewing != nil)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .contain)
    }

    private func symbol(_ last: SideloadOutcome?) -> String {
        switch last {
        case .renewed?: return "checkmark.circle.fill"
        case .failed?: return "exclamationmark.triangle.fill"
        case .away?, nil: return "arrow.triangle.2.circlepath"
        }
    }

    private func color(_ last: SideloadOutcome?) -> Color {
        switch last {
        case .renewed?: return ZenithStatus.success
        case .failed?: return ZenithStatus.warning
        case .away?, nil: return .secondary
        }
    }
}
