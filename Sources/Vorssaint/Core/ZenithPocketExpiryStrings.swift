// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: Pocket's expiry, on Settings → iPhone & Watch and in the
// island's notice. A Pocket signed by a free Apple ID stops opening 7 days
// after each install; the phone tells Zenith the date. English in every
// language, like the rest of the page.

struct ZenithPocketExpiryStrings {
    // Settings.
    let section = "Expiry"
    let remind = "Remind me before Pocket expires"
    let remindCaption = "A notice in the island about a day before Pocket stops opening on your iPhone, and one if it has. Pocket tells this Mac its date when it was installed with a free Apple ID."
    let info = "Pocket installed with a free Apple ID (a Personal Team) stops opening 7 days after each install. Zenith renews it on its own when your iPhone is around (below); by hand, connect your iPhone to this Mac and run Pocket/install.sh from Zenith’s source folder again. Installing over it keeps the pairing."
    let yourIPhone = "your iPhone"

    // Notice.
    let tomorrowTitle = "Zenith Pocket expires tomorrow"
    let todayTitle = "Zenith Pocket expires today"
    let expiredTitle = "Zenith Pocket has expired"

    /// “Pocket on Faiz’s iPhone expires in 3 days (Thu 4 Dec)”.
    func expiresIn(_ phone: String, days: Int, date: String) -> String {
        "Pocket on \(phone) expires in \(days) \(days == 1 ? "day" : "days") (\(date))"
    }

    /// “Pocket on Faiz’s iPhone expires today at 14:05”.
    func expiresToday(_ phone: String, time: String) -> String {
        "Pocket on \(phone) expires today at \(time)"
    }

    /// “Pocket on Faiz’s iPhone expires tomorrow at 09:30”.
    func expiresTomorrow(_ phone: String, time: String) -> String {
        "Pocket on \(phone) expires tomorrow at \(time)"
    }

    /// “Pocket on Faiz’s iPhone expired on Thu 4 Dec”.
    func expired(_ phone: String, date: String) -> String {
        "Pocket on \(phone) expired on \(date)"
    }

    /// The notice's line before it expires.
    func keepWorking(_ phone: String) -> String { "Reinstall it on \(phone) to keep it working" }

    /// The notice's line once it has.
    func useAgain(_ phone: String) -> String { "Reinstall it on \(phone) to use it again" }

    // Renewing (PocketRenewer): Settings.
    let autoRenew = "Renew Pocket on its own"
    let autoRenewCaption = "In the last two days before it expires, Zenith builds and installs Pocket again whenever your iPhone is on this Mac’s Wi-Fi or cable, and says so in the island. It needs Xcode signed in with the same Apple ID, and Pocket installed once with Pocket/install.sh."
    let renewNow = "Renew Now"
    let signedOut = "Xcode is signed out. Add your Apple ID in Xcode → Settings → Accounts, then renew."
    let renewLog = "Show Log"
    let manualOnly = "Renewing on its own is off: use Renew Now before it expires."
    let notInstalledYet = "Install Pocket once with Pocket/install.sh: after that, Zenith can renew it."

    // Renewing: the island.
    let renewButton = "Renew"
    let laterButton = "Later"

    /// “Renewing Pocket on paiz…”.
    func renewing(_ app: String, phone: String) -> String { "Renewing \(app) on \(phone)…" }

    /// “Waiting for paiz: connect it to this Mac or put it on the same Wi-Fi”.
    func waitingFor(_ phone: String) -> String {
        "Waiting for \(phone): connect it to this Mac or put it on the same Wi-Fi"
    }

    /// “The last attempt to renew Pocket failed”.
    func renewFailed(_ app: String) -> String { "The last attempt to renew \(app) failed. Zenith tries again in a while." }

    /// “Pocket’s install didn’t say when it expires”.
    func noDate(_ app: String) -> String { "\(app)’s install didn’t say when it expires: run its install script again." }

    /// “Renews itself from Sun 28 Dec, when paiz is around”.
    func renewsFrom(_ date: String, phone: String) -> String { "Renews itself from \(date), when \(phone) is around" }

    /// “Pocket renewed”.
    func renewedTitle(_ app: String) -> String { "\(app) renewed" }

    /// “Signed until Tue 30 Dec on paiz”.
    func signedUntil(_ date: String, phone: String) -> String { "Signed until \(date) on \(phone)" }

    /// “Installed again on paiz”.
    func renewedOn(_ phone: String) -> String { "Installed again on \(phone)" }

    /// Every fixed string, for the coverage tests.
    var all: [String] {
        Mirror(reflecting: self).children.compactMap { $0.value as? String }
    }
}

extension ZenithStrings {
    /// English in every language (see the file's note).
    static func pocketExpiry(_ language: AppLanguage) -> ZenithPocketExpiryStrings {
        ZenithPocketExpiryStrings()
    }
}

/// Settings search's words for the expiry section, plain English and
/// Indonesian: what the owner types when the app stopped opening.
enum PocketExpirySearch {
    static let aliases = ["expire", "expires", "expiry", "expired", "kedaluwarsa", "kadaluarsa", "kadaluwarsa",
                          "reinstall", "install ulang", "pasang ulang", "7 hari", "seminggu", "free apple id",
                          "personal team", "provisioning", "pocket expired"]
}
