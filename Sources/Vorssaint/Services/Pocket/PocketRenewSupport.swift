// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: renewing apps installed with a free Apple ID before their
// 7 days run out, so the owner doesn't have to. Each app's install script
// (Pocket/install.sh, and any other app built the same way) notes what it
// installed in ~/Library/Application Support/Zenith/Sideloads/<bundle id>.json:
// the project folder and script, the iPhone, and the profile's expiry.
// PocketRenewer reads those notes and, in the last two days, runs the script
// again with --renew while the iPhone can be reached (cable or the same
// Wi-Fi). Everything here is pure and compiled into the tests: reading a
// note, when an app is due, when to look again after an attempt, the
// command it runs, and the words Settings and the island show.

extension PocketDefaults {
    /// Renew sideloaded apps on their own before they expire. On by default:
    /// the whole point is not having to remember.
    static let autoRenew = "zenithPocketAutoRenew"   // Bool, default true
}

/// One install script's note about what it installed.
struct SideloadRecord: Codable, Equatable, Identifiable {
    var bundle: String
    /// The app's name as the owner knows it: "Pocket".
    var name: String
    /// The project folder the script lives in, absolute.
    var project: String
    /// The script's file name in that folder: "install.sh".
    var script: String
    /// The iPhone it went on: UDID and name.
    var device: String?
    var deviceName: String?
    /// When the installed profile runs out; nil when the script couldn't read it.
    var expiresAt: Date?
    var installedAt: Date?

    var id: String { bundle }
}

/// How the last attempt for an app ended.
enum SideloadOutcome: Equatable {
    /// Installed again; the date the new profile lasts until, when known.
    case renewed(Date?)
    /// The iPhone couldn't be reached (away, locked): tried again soon.
    case away
    /// Anything else: the build or the install failed, with the exit status.
    case failed(Int32)
}

enum SideloadRenewRules {
    /// Attempts start this long before the expiry, so a day away from the Mac
    /// still leaves another to catch it.
    static let window: TimeInterval = 2 * 86_400
    /// After the iPhone couldn't be reached.
    static let retryAway: TimeInterval = 30 * 60
    /// After a failed build or install: longer, it is unlikely to fix itself soon.
    static let retryFailed: TimeInterval = 2 * 3600
    /// The script's exit status for "the iPhone can't be reached right now".
    static let exitAway: Int32 = 3
    /// The script's exit status for "Xcode has no Apple ID to sign with".
    static let exitSignedOut: Int32 = 4
    /// The flag that makes a script quiet and exit with `exitAway` when away.
    static let renewFlag = "--renew"

    /// Where the notes are: the same for every Zenith build (release or
    /// developer), since the scripts don't know which one runs.
    static func folder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Zenith/Sideloads", isDirectory: true)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(),
                                                   debugDescription: "Not an ISO 8601 date: \(text)")
        }
        return decoder
    }()

    /// A note's bytes; nil when it isn't one, or names a folder or script that
    /// could reach outside its project.
    static func decode(_ data: Data) -> SideloadRecord? {
        guard let record = try? decoder.decode(SideloadRecord.self, from: data),
              !record.bundle.isEmpty, !record.name.isEmpty,
              record.project.hasPrefix("/"), !record.project.contains("/../"),
              !record.script.isEmpty, !record.script.contains("/"), record.script != "..", record.script != "."
        else { return nil }
        return record
    }

    /// Every note in `folder`, by name.
    static func load(from folder: URL = folder()) -> [SideloadRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap(decode) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Whether the app is in its last two days, or past them.
    static func due(_ record: SideloadRecord, now: Date) -> Bool {
        guard let expires = record.expiresAt else { return false }
        return now >= expires.addingTimeInterval(-window)
    }

    /// When to look at an app next: the window's start while it is ahead,
    /// now when nothing was tried yet, later after a miss; nil when there is
    /// no date to go by or the last attempt renewed it (its new note decides).
    static func nextCheck(_ record: SideloadRecord, last: (at: Date, outcome: SideloadOutcome)?, now: Date) -> Date? {
        guard let expires = record.expiresAt else { return nil }
        let start = expires.addingTimeInterval(-window)
        if now < start { return start }
        guard let last else { return now }
        switch last.outcome {
        case .renewed: return nil
        case .away: return max(now, last.at.addingTimeInterval(retryAway))
        case .failed: return max(now, last.at.addingTimeInterval(retryFailed))
        }
    }

    /// An attempt's outcome from the script's exit status and the note it left.
    static func outcome(status: Int32, before: SideloadRecord, after: SideloadRecord?) -> SideloadOutcome {
        if status == exitAway { return .away }
        guard status == 0 else { return .failed(status) }
        let next = after?.expiresAt
        if let next, let old = before.expiresAt, next <= old { return .failed(0) }
        return .renewed(next)
    }

    /// The shell, the script and its flag, and the folder to run in.
    static func command(_ record: SideloadRecord) -> (executable: URL, arguments: [String], directory: URL) {
        let directory = URL(fileURLWithPath: record.project, isDirectory: true)
        return (URL(fileURLWithPath: "/bin/zsh"),
                [directory.appendingPathComponent(record.script).path, renewFlag], directory)
    }

    /// What a renewal asked for by hand adds: new profiles whatever is left,
    /// since the scripts keep one with over three days in it.
    static let askedEnvironment = ["RENEW_WITHIN_DAYS": "7"]

    /// How far the script has come, from what it printed.
    static func phase(log: String) -> PocketRenew.Phase {
        if log.contains("▸ Installing") { return .installing }
        return log.contains("▸ Building") ? .signing : .reaching
    }

    /// The apps asked for, as they are renewed: only noted ones, each once,
    /// Pocket last (installing it closes the app that asked).
    static func turn(_ asked: [String], records: [SideloadRecord]) -> [String] {
        let known = records.map(\.bundle).filter(asked.contains)
        return known.filter { $0 != PocketRenew.pocket } + known.filter { $0 == PocketRenew.pocket }
    }

    /// Why an asked renewal stopped; nil when it didn't.
    static func reason(_ outcome: SideloadOutcome, phase: PocketRenew.Phase) -> PocketRenew.Reason? {
        switch outcome {
        case .renewed: nil
        case .away: phase == .installing ? .locked : .away
        case .failed(exitSignedOut): .signedOut
        case .failed: .failed
        }
    }

    /// Each app's own log of its last attempt.
    static func log(for record: SideloadRecord, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Logs/Zenith/renew-\(record.bundle).log")
    }

    /// Whether renewing on its own is on.
    static func autoOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: PocketDefaults.autoRenew) as? Bool ?? true
    }
}

// MARK: - Words

enum SideloadText {
    /// Settings' line under the switch, by what is happening.
    static func status(_ record: SideloadRecord, renewing: Bool, last: SideloadOutcome?, auto: Bool,
                       now: Date, locale: Locale, calendar: Calendar = .current,
                       text: ZenithPocketExpiryStrings) -> String {
        let phone = record.deviceName ?? text.yourIPhone
        if renewing { return text.renewing(record.name, phone: phone) }
        switch last {
        case .away?: return text.waitingFor(phone)
        case .failed(SideloadRenewRules.exitSignedOut)?: return text.signedOut
        case .failed?: return text.renewFailed(record.name)
        case .renewed?, nil: break
        }
        guard let expires = record.expiresAt else { return text.noDate(record.name) }
        guard auto else { return text.manualOnly }
        let start = expires.addingTimeInterval(-SideloadRenewRules.window)
        if now >= start { return text.waitingFor(phone) }
        return text.renewsFrom(PocketExpiryText.day(start, locale: locale, calendar: calendar), phone: phone)
    }

    /// The island once renewed: "Pocket renewed" over "Signed until Tue 30 Dec on paiz".
    static func renewed(_ record: SideloadRecord, until: Date?, locale: Locale, calendar: Calendar = .current,
                        text: ZenithPocketExpiryStrings) -> (title: String, subtitle: String) {
        let phone = record.deviceName ?? text.yourIPhone
        guard let until else { return (text.renewedTitle(record.name), text.renewedOn(phone)) }
        return (text.renewedTitle(record.name),
                text.signedUntil(PocketExpiryText.day(until, locale: locale, calendar: calendar), phone: phone))
    }
}
