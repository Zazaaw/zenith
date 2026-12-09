// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: where the intruder photo keeps its choices. Off until the
/// person turns it on.
enum PocketIntruderDefaults {
    static let enabled = "zenithIntruderPhoto"        // Bool, default false
    static let tries = "zenithIntruderTries"          // Int, wrong passwords before the photo
    static let sendToPhone = "zenithIntruderToPhone"  // Bool, default true
    static let last = "zenithIntruderLast"            // Data, PocketIntruderRecord (JSON)
}

struct PocketIntruderSettings: Equatable {
    var enabled: Bool
    var tries: Int
    var sendToPhone: Bool

    static let triesChoices = [1, 2, 3, 5]
    static let defaultTries = 2

    static func current(_ defaults: UserDefaults = .standard) -> PocketIntruderSettings {
        let tries = defaults.object(forKey: PocketIntruderDefaults.tries) as? Int ?? defaultTries
        return PocketIntruderSettings(
            enabled: defaults.bool(forKey: PocketIntruderDefaults.enabled),
            tries: triesChoices.contains(tries) ? tries : defaultTries,
            sendToPhone: defaults.object(forKey: PocketIntruderDefaults.sendToPhone) as? Bool ?? true)
    }
}

/// The last time someone got the password wrong: when, how many times while
/// the Mac stayed locked, and the photo's file and hash when one was taken.
struct PocketIntruderRecord: Codable, Equatable {
    var at: Date
    var attempts: Int
    var photo: String?
    var hash: String?
    /// Shown to the owner in the island after they unlocked.
    var told = false

    static func load(_ defaults: UserDefaults = .standard) -> PocketIntruderRecord? {
        guard let data = defaults.data(forKey: PocketIntruderDefaults.last) else { return nil }
        return try? JSONDecoder().decode(PocketIntruderRecord.self, from: data)
    }

    static func save(_ record: PocketIntruderRecord?, _ defaults: UserDefaults = .standard) {
        guard let record, let data = try? JSONEncoder().encode(record) else {
            defaults.removeObject(forKey: PocketIntruderDefaults.last)
            return
        }
        defaults.set(data, forKey: PocketIntruderDefaults.last)
    }
}

/// macOS counts wrong passwords for the account in its account policy
/// (`failedLoginCount`, back to 0 after a password sign-in). The count is
/// readable by the account itself; this reads it out of the policy's plist.
enum PocketIntruderCount {
    static func failedLogins(policy data: Data) -> Int? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any] else { return nil }
        if let count = dictionary["failedLoginCount"] as? Int { return count }
        if let count = dictionary["failedLoginCount"] as? NSNumber { return count.intValue }
        if let text = dictionary["failedLoginCount"] as? String { return Int(text) }
        return nil
    }
}

/// One locked spell, on plain values: the count when the Mac locked, then
/// every reading; it says when to take the photo (once, at the chosen number
/// of wrong passwords) and how many there were. Touch ID unlocks don't
/// reset macOS's count, so everything is measured from the lock's own start.
struct PocketIntruderWatch: Equatable {
    private(set) var baseline: Int?
    private(set) var attempts = 0
    private(set) var photographed = false

    /// The screen locked with `count` wrong passwords already on record.
    mutating func locked(count: Int?) {
        baseline = count
        attempts = 0
        photographed = false
    }

    /// A reading while locked. Returns true once, when the photo is due.
    mutating func read(count: Int?, tries: Int) -> Bool {
        guard let count else { return false }
        guard let base = baseline else {
            baseline = count
            return false
        }
        // The count went down: a password sign-in reset it. Start from there.
        if count < base {
            baseline = count
            return false
        }
        attempts = max(attempts, count - base)
        guard !photographed, attempts >= max(1, tries) else { return false }
        photographed = true
        return true
    }
}

/// The words, on Settings → iPhone & Watch and in the island.
struct ZenithPocketIntruderStrings {
    let section = "Wrong Password"
    let footer = "The photo stays on this Mac, in a folder only your account can read. With Pocket paired it also goes to your iPhone, sealed like everything else Pocket sends."
    let enable = "Take a photo after wrong passwords"
    let enableCaption = "When someone types the wrong password on the lock screen, the camera takes one photo. You’ll see it in the island after you unlock."
    let tries = "Take it after"
    let toPhone = "Send it to my iPhone"
    let toPhoneCaption = "Shows on Pocket’s Home with the time and how many tries, the next time Pocket opens."
    let photos = "Photos"
    let showFolder = "Show in Finder"
    let cameraNeeded = "Zenith needs the camera (System Settings → Privacy & Security → Camera)."

    /// “2 wrong passwords”.
    func tries(_ count: Int) -> String { "\(count) wrong \(count == 1 ? "password" : "passwords")" }

    /// The island's title: “2 wrong passwords while you were away”.
    func noticeTitle(_ count: Int) -> String { "\(tries(count)) while you were away" }

    /// The island's line: “At 10:42 · photo taken” or “At 10:42”.
    func noticeSubtitle(time: String, photo: Bool) -> String { photo ? "At \(time) · click to see the photo" : "At \(time)" }

    /// “Last: 2 wrong passwords at 10:42, yesterday”.
    func last(_ count: Int, when: String) -> String { "Last: \(tries(count)) at \(when)" }

    var all: [String] {
        Mirror(reflecting: self).children.compactMap { $0.value as? String }
    }
}

extension ZenithStrings {
    /// English in every language, like the rest of the page.
    static func pocketIntruder(_ language: AppLanguage) -> ZenithPocketIntruderStrings {
        ZenithPocketIntruderStrings()
    }
}
