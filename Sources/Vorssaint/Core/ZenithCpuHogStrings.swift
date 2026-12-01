// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: the words of the island's notice for an app using a lot of
// CPU (CpuHogSupport): the notice, its two choices and its switch on the
// Dynamic Island page. English in every language, as Zenith's own features
// are. Settings search still finds the switch by Indonesian aliases
// (CpuHogSearch).

struct ZenithCpuHogStrings {
    // The notice.
    /// "{app} is using {percent}% CPU"
    let title = "{app} is using {percent}% CPU"
    let forMinute = "for 1 minute"
    /// "for {n} minutes"
    let forMinutes = "for {n} minutes"
    let forOverAnHour = "for over an hour"
    /// "for over {n} hours"
    let forOverHours = "for over {n} hours"
    let quit = "Quit"
    let ignore = "Ignore"

    // Settings → Dynamic Island → Activity → Notices.
    let toggle = "App using a lot of CPU"
    let toggleInfo = "When an app keeps using more than 30% CPU for 2 minutes, the island says so, with Quit and Ignore. Its helpers count as the app. At most once every 30 minutes per app; Ignore keeps it quiet until the app quits."
}

extension ZenithStrings {
    /// English in every language (see the file's note).
    static func cpuHog(_ language: AppLanguage) -> ZenithCpuHogStrings {
        ZenithCpuHogStrings()
    }
}

/// Settings search: the switch by its English words and the Indonesian ones
/// its owner types.
enum CpuHogSearch {
    static let aliases = ["cpu", "high cpu", "cpu usage", "cpu hog", "heavy app", "app using cpu", "cpu tinggi",
                          "pemakaian cpu", "aplikasi berat", "aplikasi boros", "boros baterai", "laptop panas"]
}
