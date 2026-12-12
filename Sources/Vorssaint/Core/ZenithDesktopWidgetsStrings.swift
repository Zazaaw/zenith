// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: Settings → Desktop Widgets and the widgets' own labels.
// English in every language, like Batteries and Zenith Pocket. Settings search
// still finds the page by Indonesian aliases (DesktopWidgetsSearch).

struct ZenithDesktopWidgetsStrings {
    // Page.
    let title = "Desktop Widgets"
    let subtitle = "Live widgets on your desktop: the line of the song that’s playing, a big clock, your batteries and what’s next. They sit under your icons and never take a click."
    let enable = "Turn on Desktop Widgets"
    let enableHint = "Shows the widgets you pick on your desktop."
    let stageCaption = "Your desktop, with the widgets where they sit."
    /// The stage's lyric while nothing plays. Written for Zenith, not from a song.
    let previewLyric = "Hum it back to me slowly"
    let previewNext = "the night is ours to keep"
    let shownCount: (Int) -> String = { $0 == 1 ? "1 widget" : "\($0) widgets" }

    // Widgets.
    let widgets = "Widgets"
    let widgetsFooter = "Each one updates only when what it shows changes."
    func name(_ kind: DesktopWidgetKind) -> String {
        switch kind {
        case .lyrics: return "Lyrics"
        case .clock: return "Clock"
        case .nowPlaying: return "Now Playing"
        case .batteries: return "Batteries"
        case .upNext: return "Up Next"
        case .wakaTime: return "WakaTime"
        case .weather: return "Weather"
        case .prayer: return "Prayer Times"
        case .system: return "System"
        }
    }

    func info(_ kind: DesktopWidgetKind) -> String {
        switch kind {
        case .lyrics: return "The line being sung, with the next one fading in behind it. Uses the island’s synced lyrics."
        case .clock: return "The time, big, with the date under it."
        case .nowPlaying: return "The song, its artwork and how far along it is."
        case .batteries: return "This Mac, your AirPods and the iPhone and Watch that Zenith Pocket reports."
        case .upNext: return "Your next event from Calendar, and how long until it starts."
        case .wakaTime: return "How long you’ve coded today, and the project you spent it on."
        case .weather: return "The temperature and sky where you are, with today’s high and low."
        case .prayer: return "The next of the five prayers and how long until it."
        case .system: return "How busy the processor and memory are."
        }
    }

    // Labels on the desktop.
    let labelLyrics = "Now playing · Lyrics"
    let labelNowPlaying = "Now playing"
    let labelBatteries = "Batteries"
    let labelUpNext = "Up next"
    let labelNow = "Now"
    let labelWakaTime = "Coded today"
    let labelWeather = "Weather"
    let labelPrayer = "Next prayer"
    let labelSystem = "System"
    let nothingNext = "Nothing else today"
    let thisMac = "This Mac"
    let cpu = "CPU"
    let memory = "Memory"
    let high = "H"
    let low = "L"
    let inTime: (String) -> String = { "in \($0)" }
    let until: (String) -> String = { "until \($0)" }

    // Layout.
    let layout = "Layout"
    let arrange = "Arrange on Desktop"
    let arrangeButton = "Arrange"
    let arrangeInfo = "The widgets float above your windows for a moment: drag each one where you want it, then click Done. Widgets near the right edge grow to the left."
    let arrangeHint = "Drag the widgets where you want them"
    let done = "Done"
    let size = "Size"
    let sizeSmall = "Small"
    let sizeMedium = "Medium"
    let sizeLarge = "Large"
    let reset = "Reset Layout"
    let resetButton = "Reset"
    let resetInfo = "Puts every widget back where it started."

    // Behavior.
    let behavior = "Behavior"
    let hideIdle = "Hide music widgets when nothing plays"
    let hideIdleInfo = "Lyrics and Now Playing step aside until a song starts."
    let lyricsOnline = "Look up lyrics online"
    let lyricsOnlineInfo = "Sends the song’s title, artist and album to lrclib.net (and MusicBrainz for artist names) to find synced lyrics. The island’s music page uses the same setting."

    // Callouts.
    let calendarNeeded = "Up Next needs access to your calendars. Allow Zenith in System Settings → Privacy & Security → Calendars."
    let openPrivacy = "Open Privacy Settings"
    let allowCalendar = "Allow Calendar Access"
    let locationNeeded = "Weather needs your location. Allow Zenith in System Settings → Privacy & Security → Location Services."
    let wakaTimeNeeded = "WakaTime needs your token. Add it on the Dynamic Island’s WakaTime page."
    let prayerNeeded = "Prayer Times needs a place. Choose a city on the Dynamic Island’s Sky page, or allow Location Services."
}

extension ZenithStrings {
    static func desktopWidgets(_ language: AppLanguage) -> ZenithDesktopWidgetsStrings { ZenithDesktopWidgetsStrings() }
}

/// Search words for the page, in English and the Indonesian Faiz types.
enum DesktopWidgetsSearch {
    static let aliases = ["widget", "widgets", "desktop", "wallpaper", "lyrics", "lirik", "jam", "clock",
                          "widget desktop", "layar desktop", "salat", "cuaca"]

    static func keywords(_ language: AppLanguage) -> [String] {
        let text = ZenithStrings.desktopWidgets(language)
        return [text.title, text.arrange] + DesktopWidgetKind.allCases.map(text.name)
    }
}
