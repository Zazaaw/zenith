// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Settings search for the fork's own features. Upstream's
/// directory indexes upstream's pages; this adds one result per section the
/// fork adds, landing on its page and, where it has one, on its section's
/// anchor or its island module, so the page scrolls to it and outlines it.
///
/// Keywords are the localized labels each section shows, so they follow the
/// app's language. Aliases are plain English and Indonesian words a label
/// does not use, such as "sholat" for Prayer times: they find a result in
/// every language and show its title rather than themselves.
enum ZenithSettingsSearch {
    /// Adds the fork's results, and the aliases of the fork's pages that
    /// upstream's directory already lists.
    static func extend(_ items: inout [SettingsSearchItem], language: AppLanguage, state: SettingsSearchState) {
        for index in items.indices {
            if let words = pageAliases[items[index].id] { items[index].aliases += words }
        }
        items += self.items(language: language, state: state)
    }

    /// Pages that are fork pages already, or that the fork rewrote.
    static let pageAliases: [SettingsSearchItem.ID: [String]] = [
        .page(.workspaces): ["workspace", "ruang kerja", "mode kerja", "preset kerja", "profil kerja"],
        .page(.lockScreen): ["lock screen", "lockscreen", "layar kunci", "kunci layar", "layar terkunci"],
        .page(.remote): ZenithRemoteSearch.aliases,
        .page(.pocket): PocketSearch.aliases,
        .page(.faceUnlock): FaceUnlockSearch.aliases,
        .page(.batteries): BatteriesSearch.aliases,
        .page(.translate): TranslateSearch.aliases,
        .page(.meetings): MeetingsSearch.aliases,
        .page(.mechakey): MechakeySearch.aliases,
        .page(.removeBackground): RemoveBackgroundSearch.aliases, // Zenith fork: Orbit wave 2
        .page(.emojiPicker): EmojiPickerSearch.aliases,
        .page(.calculator): CalculatorSearch.aliases,
        .page(.appLock): AppLockSearch.aliases, // Zenith fork: App Lock
        .page(.privacyBlur): PrivacyBlurSearch.aliases, // Zenith fork: Privacy
        .page(.lidFold): LidFoldSearch.aliases, // Zenith fork: Lid Fold
        .page(.localSend): LocalSendSearch.aliases, // Zenith fork: LocalSend
        .page(.desktopWidgets): DesktopWidgetsSearch.aliases, // Zenith fork: Desktop Widgets
        .page(.finderTools): ["finder", "cut paste", "cut and paste", "potong tempel", "pindah file", "rename",
                              "ganti nama", "F2", "dmg", "disk image", "install app", "pasang aplikasi"],
        // The sound and capture tools' own pages.
        .page(.volumeMixer): SoundCaptureSearch.volumeMixer,
        .page(.soundOutput): SoundCaptureSearch.soundOutput,
        .page(.musicBlocker): SoundCaptureSearch.musicBlocker,
        .page(.micMute): SoundCaptureSearch.micMute,
        .page(.screenshot): SoundCaptureSearch.screenshot,
        .page(.screenRecording): SoundCaptureSearch.screenRecording,
        .page(.textCapture): SoundCaptureSearch.textCapture,
        .page(.colorPicker): SoundCaptureSearch.colorPicker,
        .page(.cameraPreview): SoundCaptureSearch.cameraPreview,
        .page(.about): ["tentang", "tentang aplikasi", "versi", "version", "Satu Visual", "Zenith"],
    ]

    static func items(language: AppLanguage, state: SettingsSearchState) -> [SettingsSearchItem] {
        let wakaToken = ZenithStrings.wakaTimeToken(language)
        let wakaGoal = ZenithStrings.wakaTimeGoal(language)
        let vercel = ZenithStrings.vercel(language)
        let vercelAlerts = ZenithStrings.vercelAlerts(language)
        let gitHub = ZenithStrings.gitHub(language)
        let hooks = ZenithStrings.claudeHooks(language)
        let chime = ZenithStrings.claudeChime(language) // Zenith fork: when Claude needs you
        let card = ZenithStrings.cardImport(language)
        let backup = ZenithStrings.cardBackup(language)
        let servers = ZenithStrings.devServers(language)
        let git = ZenithStrings.git(language)
        let sky = ZenithStrings.sky(language)
        let recap = ZenithStrings.recap(language)
        let prompter = ZenithStrings.prompter(language)
        let camera = ZenithStrings.camera(language)
        let reply = ZenithStrings.reply(language)
        let lockScreen = ZenithStrings.lockScreenSettings(language)
        let lockPage = ZenithStrings.lockScreenPage(language)
        let lockIsland = ZenithStrings.lockIsland(language) // the padlock island's switches
        let remote = ZenithStrings.remote(language) // iPhone Remote
        let pocket = ZenithStrings.pocket(language) // iPhone & Watch
        let watchtower = ZenithStrings.pocketWatchtower(language)
        let pocketExpiry = ZenithStrings.pocketExpiry(language) // its reinstall reminder
        let pocketAway = ZenithStrings.pocketAway(language) // Zenith fork: the away lock
        let pocketIntruder = ZenithStrings.pocketIntruder(language) // Zenith fork: the wrong-password photo
        let pocketFiles = ZenithStrings.pocketFiles(language) // Zenith fork: Pocket Files
        let pocketDeck = ZenithStrings.pocketDeck(language) // Zenith fork: Pocket Deck
        let pocketRemote = ZenithStrings.pocketRemote(language) // Zenith fork: Pocket Remote
        let face = ZenithStrings.faceUnlock(language) // Face Unlock
        let batteries = ZenithStrings.batteries(language) // Batteries
        let translate = ZenithStrings.translate(language) // Translate
        let meetings = ZenithStrings.meetings(language) // Meetings
        let mechakey = ZenithStrings.mechakey(language) // Mechakey
        let removeBackground = ZenithStrings.removeBackground(language) // Orbit wave 2
        let emojiPicker = ZenithStrings.emojiPicker(language)
        let calculator = ZenithStrings.calculator(language)
        let appLock = ZenithStrings.appLock(language) // App Lock
        let privacyBlur = ZenithStrings.privacyBlur(language) // Privacy
        let lidFold = ZenithStrings.lidFold(language) // Lid Fold
        let localSend = ZenithStrings.localSend(language) // LocalSend
        let desktop = ZenithStrings.desktopWidgets(language) // Desktop Widgets
        let appearance = ZenithStrings.appearancePage(language) // Appearance
        let theme = FeatureStrings.appearance(language) // its Theme keeps General's localized words
        let general = FeatureStrings.generalSettings(language)
        let widgets = ZenithStrings.lockScreenWidgets(language)
        let terminal = ZenithStrings.lockScreenTerminal(language)
        let terminalTitle = ZenithStrings.lockScreenTerminalTitle(language)
        let commands = ZenithStrings.commandActivity(language)
        let exports = ZenithStrings.exportTracker(language)
        let notices = ZenithStrings.notices(language)
        let tabBar = ZenithStrings.tabBar(language)
        let dropZones = ZenithStrings.dropZones(language)
        let watermark = ZenithStrings.watermark(language)
        let overlay = ZenithStrings.designOverlay(language)
        let beautify = ZenithStrings.beautify(language)
        let qr = ZenithStrings.qr(language)
        let hider = ZenithStrings.menuBarHider(language)
        let strings = Strings.localized(language)
        let shot = FeatureStrings.screenshot(language)
        let recorder = FeatureStrings.recorder(language)

        var items: [SettingsSearchItem] = [
            // Dynamic Island › Content: the fork's modules and their options.
            module(.wakatime, .zenithWakaTime, title: "WakaTime",
                   keywords: [wakaToken.tokenTitle, wakaGoal.goalTitle],
                   aliases: ["coding time", "waktu coding", "waktu ngoding", "ngoding", "statistik coding"]),
            module(.vercel, .zenithVercel, title: "Vercel",
                   keywords: [vercel.tokenTitle, vercel.liveActivity, vercelAlerts.failureAlerts],
                   aliases: ["deploy", "deployment", "deploy gagal", "build gagal"]),
            module(.github, .zenithGitHub, title: "GitHub", keywords: [gitHub.lookAgain, "GitHub CLI"],
                   aliases: ["gh", "pull request", "PR", "code review", "review"]),
            module(.cardImport, .zenithCardImport, title: card.title,
                   keywords: [card.detect, card.folder, card.separateRaw, card.videoFolder, card.skipImported,
                              card.rename, card.ejectWhenDone],
                   aliases: ["SD card", "kartu SD", "kartu memori", "kartu kamera", "memory card", "CFexpress", "DCIM",
                             "import foto", "impor foto"]),
            section(.zenithCardBackup, in: .module(.cardImport), title: backup.settingsTitle,
                    icon: "externaldrive.badge.checkmark",
                    keywords: [backup.addDestination, backup.automatic, backup.verifyAfter, backup.reminder],
                    aliases: ["backups", "cadangan", "cadangkan", "backup kartu", "verifikasi backup", "SHA-256"]),
            module(.devServers, .zenithDevServers, title: servers.title,
                   keywords: [servers.detect, servers.announce, servers.indicator, servers.extraPorts, servers.extraNames],
                   aliases: ["dev server", "localhost", "server lokal", "next dev", "vite", "artisan serve"]),
            module(.git, .zenithGit, title: git.title,
                   keywords: [git.fromEditor, git.fromTerminal, git.fetch, git.indicator, git.pinned],
                   aliases: ["repo", "repository", "repositori", "branch", "commit"]),
            section(.zenithPrayerTimes, in: .module(.sky), title: sky.prayerTab, icon: "moon.stars",
                    keywords: [sky.calculation, sky.method, sky.asr, sky.adjustments, sky.names, sky.location,
                               sky.prayerActivity, sky.sound],
                    aliases: ["prayer", "sholat", "shalat", "salat", "jadwal sholat", "waktu sholat", "adzan", "azan",
                              "imsak", "subuh", "dzuhur", "ashar", "maghrib", "isya", "Kemenag"]),
            section(.zenithGoldenHour, in: .module(.sky), title: sky.goldenTab, icon: "sun.horizon",
                    keywords: [sky.goldenActivity],
                    aliases: ["golden hour", "blue hour", "sunset", "senja", "matahari terbenam", "jam emas"]),
            module(.sky, .zenithSky, title: sky.title, keywords: [], aliases: ["langit"]),
            module(.recap, .zenithRecap, title: recap.title,
                   keywords: [recap.dailyRecap, recap.showAt, recap.weekdaysOnly, recap.include],
                   aliases: ["recap", "rekap", "rekap harian", "hari ini", "ringkasan harian", "rangkuman",
                             "daily summary"]),
            module(.prompter, .zenithPrompter, title: prompter.title,
                   keywords: [prompter.scripts, prompter.reading, prompter.mirrorTitle, prompter.guideTitle,
                              prompter.voiceTitle, prompter.shortcutTitle],
                   aliases: ["teleprompter", "naskah", "skrip", "script", "autocue"]),
            section(.zenithCameraAutoStart, in: .module(.camera), title: camera.autoStart, icon: "web.camera",
                    keywords: [], aliases: ["mirror kamera", "cermin kamera", "kamera otomatis"], feature: .cameraPreview),
            section(.zenithReply, in: .module(.notifications), title: reply.autoWhatsApp,
                    icon: "arrowshape.turn.up.left", keywords: [],
                    aliases: ["reply", "balas", "balas pesan", "WhatsApp", "iMessage"], feature: .notchNotifications),
            // Lock Screen: one result per tab, each landing on its tab.
            page(.zenithLockScreen, title: lockScreen.overWallpaper, icon: "lock.display",
                 keywords: [lockPage.activityRow, widgets.weather, widgets.reminders, sky.lockPrayer, sky.lockGolden,
                            lockScreen.jobs, lockScreen.jobExport, lockScreen.jobCardImport, lockScreen.jobBackup,
                            lockScreen.jobCommand, lockScreen.jobVercel, lockPage.jobExport, lockPage.jobCardImport,
                            lockPage.jobCommand, lockIsland.section, lockIsland.charging, lockIsland.focus,
                            lockIsland.farewell, lockIsland.welcome],
                 aliases: ["activity row", "baris aktivitas", "cuaca", "pengingat", "progress", "progres",
                           "progres pekerjaan", "gembok", "padlock", "see you", "welcome back", "selamat datang"]),
            page(.zenithLockScreenMusic, title: lockPage.tabMusic, icon: "music.note",
                 keywords: [lockPage.music, lockScreen.nowPlaying, lockScreen.titleControls, lockScreen.lyrics,
                            lockScreen.karaoke, lockPage.lyricShade, lockPage.lyricTiming],
                 aliases: ["lirik", "lyrics", "karaoke", "lagu", "musik", "now playing", "sedang diputar",
                           "bayangan lirik", "lyric shade", "timing lirik", "geser lirik", "lyric offset",
                           "lyrics delay", "lirik telat", "sinkron lirik"]),
            page(.zenithLockScreenTerminal, title: terminal.title, icon: "terminal",
                 keywords: [lockScreen.terminal, terminal.lines, terminal.showProjects, terminalTitle.windowTitle,
                            terminalTitle.useComputerName, lockScreen.placement],
                 aliases: ["terminal readout", "terminal layar kunci", "posisi terminal"]),
            page(.zenithLockScreenLyrics, title: lockScreen.fullSection, icon: "music.note.list",
                 keywords: [lockScreen.full, lockScreen.fullDisc, lockPage.fullDiscSpin, lockScreen.fullAccount,
                            lockPage.fullAccount, lockScreen.fullDevice, lockScreen.fullClock, lockScreen.fullLoginHint,
                            lockPage.topRight, lockScreen.background, lockPage.style, lockScreen.backgroundSolid,
                            lockScreen.backgroundBlurred, lockScreen.color, lockScreen.colorFromCover,
                            lockScreen.colorChoose, lockPage.tone, lockPage.toneVivid, lockPage.toneMuted, lockScreen.blur],
                 aliases: ["full lyrics", "full-screen lyrics", "lirik layar penuh", "lirik penuh", "piringan hitam",
                           "piringan muter", "spin the record", "vinyl", "pojok kanan atas", "top right corner",
                           "cover color", "background color", "latar", "latar belakang", "blur", "warna latar",
                           "warna sendiri", "warna sampul", "sampul blur", "nada warna", "redam", "muted color"]),
            // iPhone Remote: lock and check status from an iPhone.
            page(.zenithRemote, title: remote.enable, icon: "iphone.radiowaves.left.and.right",
                 keywords: [remote.title, remote.checklist, remote.remoteLogin, remote.tailscale, remote.devices,
                            remote.shortcut, remote.test, remote.hardening, remote.recent],
                 aliases: ZenithRemoteSearch.aliases),
            // iPhone & Watch: Zenith Pocket's switch, relay, pairing and sharing.
            page(.zenithPocket, title: pocket.enable, icon: "macbook.and.iphone",
                 keywords: [pocket.title], aliases: PocketSearch.aliases),
            page(.zenithPocketRelay, title: pocket.relay, icon: "server.rack",
                 keywords: [pocket.projectURL, pocket.anonKey],
                 aliases: ["supabase", "relay", "anon key", "project url", "server", "kunci publik"]),
            page(.zenithPocketPairing, title: pocket.pairing, icon: "qrcode",
                 keywords: [pocket.pairPhone, pocket.scanTitle, pocket.unpair],
                 aliases: ["pair", "pasangkan", "pasang hp", "sambungkan hp", "qr", "scan qr hp", "scan",
                           "unpair", "lepas pasangan"]),
            page(.zenithPocketSharing, title: pocket.sharing, icon: "square.and.arrow.up",
                 keywords: [pocket.shareWallpaper, pocket.shareAgents, pocket.shareNowPlaying, pocket.allowAnswers, pocket.allowKickoff],
                 aliases: ["wallpaper hp", "claude di hp", "jawab claude", "approve from phone", "berbagi"]),
            page(.zenithPocketWatchtower, title: watchtower.title, icon: "binoculars",
                 keywords: PocketWatchtowerSearch.keywords(language), aliases: PocketWatchtowerSearch.aliases),
            page(.zenithPocketExpiry, title: pocketExpiry.remind, icon: PocketExpiryText.symbol,
                 keywords: [pocketExpiry.section], aliases: PocketExpirySearch.aliases),
            page(.zenithPocketRemote, title: pocketRemote.section, icon: "iphone.radiowaves.left.and.right",
                 keywords: [pocketRemote.buttons, pocketRemote.trackpad, pocketRemote.screen, pocketRemote.askFirst],
                 aliases: PocketRemoteSearch.aliases), // Zenith fork: Pocket Remote
            page(.zenithPocketAway, title: pocketAway.lock, icon: "iphone.slash",
                 keywords: [pocketAway.section, pocketAway.phone, pocketAway.distance, pocketAway.delay],
                 aliases: ["auto lock", "kunci otomatis", "proximity", "near lock", "hp jauh", "kunci saat pergi",
                           "bluetooth lock", "walk away"]), // Zenith fork: the away lock
            page(.zenithPocketIntruder, title: pocketIntruder.enable, icon: "lock.trianglebadge.exclamationmark",
                 keywords: [pocketIntruder.section, pocketIntruder.tries, pocketIntruder.toPhone],
                 aliases: ["intruder", "penyusup", "password salah", "foto penyusup", "salah password", "wrong password",
                           "snoop", "maling"]), // Zenith fork: the wrong-password photo
            page(.zenithPocketFiles, title: pocketFiles.enable, icon: "folder",
                 keywords: [pocketFiles.section, pocketFiles.favorites, pocketFiles.inbox, pocketFiles.showHidden],
                 aliases: PocketFilesSearch.aliases), // Zenith fork: Pocket Files
            page(.zenithPocketDeck, title: pocketDeck.enable, icon: "square.grid.3x3.fill",
                 keywords: [pocketDeck.section, pocketDeck.edit],
                 aliases: PocketDeckSearch.aliases), // Zenith fork: Pocket Deck
            // Face Unlock: unlock by looking at the Mac.
            page(.zenithFaceUnlock, title: face.enable, icon: "faceid",
                 keywords: [face.title, face.setUp, face.session, face.sessionOpen, face.sessionLocked, face.lockNow,
                            face.unlockWithTouchID, face.autoLock, face.triggers, face.onLock, face.onWake,
                            face.onHover, face.onSpace, face.scanning, face.scanDuration, face.retryOnHover,
                            face.autoRetry, face.camera, face.recognition, face.matchStrictness, face.detectionDistance, face.liveness,
                            face.livenessLevel, face.animation, face.faces, face.addFace, face.password,
                            face.passwordStored, face.passwordMissing, face.reset, face.lab, face.openLab, face.notes],
                 aliases: FaceUnlockSearch.aliases),
            // Batteries: the switch and the devices, when to warn, the iPhone and the Watch.
            // Meetings: the switch and calendars, the notice and the strip, the providers.
            page(.zenithMeetings, title: meetings.enable, icon: "video",
                 keywords: [meetings.title, meetings.calendarAccess, meetings.calendars],
                 aliases: MeetingsSearch.aliases),
            page(.zenithMeetingsCalls, title: meetings.before, icon: "bell.badge",
                 keywords: [meetings.lead, meetings.during, meetings.showsStrip, meetings.join, meetings.mute],
                 aliases: ["join meeting", "notice", "strip", "mute", "gabung", "pengingat rapat", "bisukan mic"]),
            page(.zenithMeetingsProviders, title: meetings.providers, icon: "video.badge.checkmark",
                 keywords: MeetingProvider.allCases.map(\.name),
                 aliases: ["zoom", "google meet", "teams", "webex", "slack", "facetime", "whereby", "jitsi"]),
            page(.zenithBatteries, title: batteries.enable, icon: "battery.75percent",
                 keywords: [batteries.title, batteries.look, batteries.layout, batteries.rings, batteries.list,
                            batteries.devices, batteries.hide, batteries.hidden],
                 aliases: BatteriesSearch.aliases),
            page(.zenithBatteriesAlerts, title: batteries.lowBatteryAlert, icon: "bell.badge",
                 keywords: [batteries.warnAt, batteries.checkEvery, batteries.airPodsScanning],
                 aliases: ["low battery", "battery alert", "AirPods", "peringatan baterai", "baterai lemah",
                           "baterai habis", "batre lemah", "batre habis"]),
            page(.zenithBatteriesIPhone, title: batteries.iOSSection, icon: "iphone",
                 keywords: [batteries.readIOS, batteries.needsTools, batteries.install, "libimobiledevice"],
                 aliases: ["iPhone battery", "iPad", "Apple Watch", "watch", "baterai iPhone", "baterai HP", "batre HP",
                           "jam tangan", "baterai jam"]),
            // Translate: the switch and the shortcut, the languages, the downloads.
            page(.zenithTranslate, title: translate.enable, icon: "translate",
                 keywords: [translate.title, translate.shortcutTitle], aliases: TranslateSearch.aliases),
            page(.zenithTranslateLanguages, title: translate.languagesSection, icon: "character.bubble",
                 keywords: [translate.target, translate.secondTarget, translate.showDetection],
                 aliases: ["target language", "detect language", "bahasa tujuan", "bahasa kedua", "deteksi bahasa"]),
            page(.zenithTranslateDownloads, title: translate.downloadsSection, icon: "arrow.down.circle",
                 keywords: [translate.download, translate.manageDownloads, translate.checkPair],
                 aliases: ["offline", "download language", "unduh bahasa", "bahasa terunduh"]),
            // Mechakey: the switch, the packs and how typing sounds.
            page(.zenithMechakey, title: mechakey.enable, icon: "pianokeys",
                 keywords: [mechakey.title, mechakey.soundPack, mechakey.preview, mechakey.volume, mechakey.typing,
                            mechakey.keyUp, mechakey.ignoreRepeat, mechakey.shortcut],
                 aliases: MechakeySearch.aliases),
            page(.zenithMechakeyRepeat, title: mechakey.ignoreRepeat, icon: "repeat",
                 keywords: [mechakey.title, mechakey.ignoreRepeatCaption],
                 aliases: ["key repeat", "held key", "tahan tombol", "ulang tombol"]),
            // Orbit wave 2: Remove Background, the Emoji Picker and the Calculator.
            page(.zenithRemoveBackground, title: removeBackground.enable, icon: "person.and.background.dotted",
                 keywords: [removeBackground.title, removeBackground.shortcut, removeBackground.commandBarRow],
                 aliases: RemoveBackgroundSearch.aliases),
            page(.zenithRemoveBackgroundResult, title: removeBackground.resultSection, icon: "square.and.arrow.down",
                 keywords: [removeBackground.output, removeBackground.framing],
                 aliases: ["crop to subject", "save beside", "potong ke objek", "simpan di samping"]),
            page(.zenithEmojiPicker, title: emojiPicker.enable, icon: "face.smiling",
                 keywords: [emojiPicker.title, emojiPicker.shortcut, emojiPicker.showInCommandBar],
                 aliases: EmojiPickerSearch.aliases),
            page(.zenithEmojiPickerPicking, title: emojiPicker.pickingSection, icon: "hand.raised",
                 keywords: [emojiPicker.skinTone, emojiPicker.recentCount, emojiPicker.clearRecents],
                 aliases: ["skin tone", "recent emoji", "warna kulit", "emoji terakhir"]),
            page(.zenithCalculator, title: calculator.enable, icon: "plus.forwardslash.minus",
                 keywords: [calculator.title, calculator.showInIsland, calculator.showInCommandBar],
                 aliases: CalculatorSearch.aliases),
            page(.zenithCalculatorAnswers, title: calculator.answersSection, icon: "number",
                 keywords: [calculator.decimalPlaces, calculator.clearHistory],
                 aliases: ["decimal places", "history", "angka desimal", "riwayat hitungan"]),
            // App Lock: the switch, the apps, locking again and hiding.
            page(.zenithAppLock, title: appLock.enable, icon: "lock.app.dashed",
                 keywords: [appLock.title, appLock.systemMethod, appLock.faceMethod], aliases: AppLockSearch.aliases),
            page(.zenithAppLockApps, title: appLock.appsSection, icon: "square.stack",
                 keywords: [appLock.addApp, appLock.addRunning],
                 aliases: ["locked apps", "add app", "aplikasi terkunci", "tambah aplikasi"]),
            page(.zenithAppLockRelock, title: appLock.relockSection, icon: "timer",
                 keywords: [appLock.relock, appLock.scope, appLock.lockWithMac, appLock.lockNow],
                 aliases: ["relock", "lock again", "kunci lagi", "kunci ulang"]),
            page(.zenithAppLockHide, title: appLock.hideWhenInactive, icon: "eye.slash",
                 keywords: [appLock.title, appLock.hideWhenInactiveCaption],
                 aliases: ["mission control", "hide app", "sembunyikan aplikasi"]),
            // Privacy: Privacy Blur and its sections.
            page(.zenithPrivacyBlur, title: privacyBlur.enable, icon: "eye.slash",
                 keywords: [privacyBlur.title, privacyBlur.subtitle], aliases: PrivacyBlurSearch.aliases),
            page(.zenithPrivacyBlurApps, title: privacyBlur.appsSection, icon: "app.badge",
                 keywords: [privacyBlur.addApp, "WhatsApp", "Telegram", "Slack", "Discord", "Messages"],
                 aliases: ["chat apps", "aplikasi chat", "tambah aplikasi"]),
            page(.zenithPrivacyBlurRegions, title: privacyBlur.itemsSection, icon: "rectangle.split.2x1",
                 keywords: [privacyBlur.messages, privacyBlur.previews, privacyBlur.media, privacyBlur.avatars,
                            privacyBlur.names, privacyBlur.input, privacyBlur.modeItems, privacyBlur.modeWindow],
                 aliases: ["chat list", "daftar chat", "nama dan foto", "foto profil", "pesan terakhir", "media"]),
            page(.zenithPrivacyBlurReveal, title: privacyBlur.revealSection, icon: "cursorarrow.rays",
                 keywords: [privacyBlur.hoverReveal, privacyBlur.noDelay, privacyBlur.shortcut],
                 aliases: ["hover", "peek", "intip", "arahkan kursor"]),
            page(.zenithPrivacyBlurKeys, title: privacyBlur.holdKey, icon: "option",
                 keywords: [privacyBlur.revealWhileTyping, privacyBlur.holdKeyCaption],
                 aliases: ["hold option", "typing", "tahan tombol", "saat mengetik"]),
            page(.zenithPrivacyBlurSharing, title: privacyBlur.presentation, icon: "rectangle.on.rectangle",
                 keywords: [privacyBlur.whenSection, privacyBlur.whenSharing, privacyBlur.detectionNote],
                 aliases: ["screen sharing", "screen recording", "projector", "zoom", "berbagi layar", "rekam layar",
                           "mode presentasi"]),
            // Lid Fold: the switch, the lid, the look and its More options.
            page(.zenithLidFold, title: lidFold.enable, icon: "laptopcomputer",
                 keywords: [lidFold.title], aliases: LidFoldSearch.aliases),
            page(.zenithLidFoldLid, title: lidFold.openAngle, icon: "angle",
                 keywords: [lidFold.useCurrentAngle, lidFold.liveAngle, lidFold.lidSection],
                 aliases: ["open angle", "viewing angle", "calibrate", "sudut buka", "kalibrasi", "sudut sekarang"]),
            page(.zenithLidFoldLook, title: lidFold.tilt, icon: "perspective",
                 keywords: [lidFold.lookSection, lidFold.blur, lidFold.shortcut],
                 aliases: ["fold strength", "blur amount", "kekuatan lipatan", "jumlah buram"]),
            page(.zenithLidFoldMore, title: lidFold.refocus, icon: "scope",
                 keywords: [lidFold.shade, lidFold.refocusInfo],
                 aliases: ["edge shadow", "sharpen", "focus", "bayangan tepi", "pertajam", "fokus lagi"]),
            // Desktop Widgets: the switch, the widgets, the layout and behavior.
            page(.zenithDesktopWidgets, title: desktop.enable, icon: "widget.small",
                 keywords: [desktop.title, desktop.subtitle], aliases: DesktopWidgetsSearch.aliases),
            page(.zenithDesktopWidgetsList, title: desktop.widgets, icon: "square.grid.2x2",
                 keywords: DesktopWidgetKind.allCases.map(desktop.name), aliases: ["pilih widget"]),
            page(.zenithDesktopWidgetsLayout, title: desktop.arrange, icon: "hand.draw",
                 keywords: [desktop.layout, desktop.size, desktop.reset], aliases: ["atur widget", "geser widget"]),
            page(.zenithDesktopWidgetsBehavior, title: desktop.hideIdle, icon: "music.note",
                 keywords: [desktop.behavior, desktop.lyricsOnline], aliases: ["sembunyikan widget"]),
            // LocalSend: the switch, this Mac, receiving and sending.
            page(.zenithLocalSend, title: localSend.enable, icon: "paperplane",
                 keywords: [localSend.title, localSend.subtitle], aliases: LocalSendSearch.aliases),
            page(.zenithLocalSendThisMac, title: localSend.deviceName, icon: "laptopcomputer",
                 keywords: [localSend.thisMacSection, localSend.fingerprint, localSend.encryption],
                 aliases: ["device name", "alias", "nama perangkat", "sidik jari"]),
            page(.zenithLocalSendReceiving, title: localSend.receivingSection, icon: "tray.and.arrow.down",
                 keywords: [localSend.askBefore, localSend.requirePIN, localSend.saveTo],
                 aliases: ["pin", "downloads", "save folder", "simpan ke", "folder unduhan", "terima file"]),
            page(.zenithLocalSendSending, title: localSend.sendFiles, icon: "paperplane",
                 keywords: [localSend.sendingSection, localSend.nearby, localSend.lookAgain],
                 aliases: ["send to phone", "send to android", "kirim ke hp", "kirim ke android", "kirim file"]),
            // Appearance: the page, then its theme, motion, glass and battery.
            SettingsSearchItem(id: .page(.appearance), destination: FeatureSettingsDestination(.appearance),
                               title: appearance.title, icon: "paintpalette", keywords: [appearance.subtitle],
                               aliases: AppearanceSearch.aliases),
            page(.zenithAppearanceTheme, title: appearance.theme, icon: "circle.lefthalf.filled",
                 keywords: [theme.label, theme.system, theme.light, theme.dark, theme.liquidGlass,
                            general.liquidGlassOtherWindows],
                 aliases: AppearanceSearch.theme),
            page(.zenithAppearanceMotion, title: appearance.motion, icon: "wind",
                 keywords: IslandMotionPreset.allCases.map(appearance.preset)
                    + [appearance.bounce, appearance.blur, appearance.contentPace, appearance.speed],
                 aliases: AppearanceSearch.motion),
            page(.zenithAppearanceGlass, title: appearance.glass, icon: "square.stack.3d.down.forward",
                 keywords: IslandGlassStyle.allCases.map(appearance.glassStyle)
                    + [appearance.gradientHeight, appearance.tint],
                 aliases: AppearanceSearch.glass),
            page(.zenithAppearanceBattery, title: appearance.saveBattery, icon: "leaf",
                 keywords: [appearance.battery, appearance.savingNow], aliases: AppearanceSearch.battery),
            // Dynamic Island › Activity: the fork's cards.
            section(.zenithCommandActivity, in: .activity, title: commands.section, icon: "terminal",
                    keywords: [commands.toggle, commands.showAfter, commands.showFolder, commands.ignore, commands.hook],
                    aliases: ["terminal", "zsh", "perintah terminal", "long command", "shell hook"]),
            section(.zenithExportTracker, in: .activity, title: exports.section, icon: "square.and.arrow.up",
                    keywords: [exports.toggle, exports.folders, exports.minimumSize, exports.sound, exports.notify],
                    aliases: ["export", "ekspor", "render", "DaVinci Resolve", "OBS", "Lightroom"]),
            section(.zenithNotices, in: .activity, title: notices.section, icon: "capsule",
                    keywords: [notices.lowBattery, notices.veryLowBattery, notices.chargeReaches, notices.charger,
                               notices.audio, notices.download, ZenithStrings.cpuHog(language).toggle],
                    aliases: ["notice", "kapsul", "notifikasi kapsul", "baterai", "headphones", "AirPods"]
                        + CpuHogSearch.aliases),
            // Dynamic Island › Layout.
            section(.zenithTabBar, in: .layout, title: tabBar.section, icon: "rectangle.split.3x1",
                    keywords: [tabBar.show, tabBar.tabs, tabBar.currentPage, tabBar.badges],
                    aliases: ["tab", "pil tab", "pill"]),
            // Shelf.
            page(.zenithDropZones, title: dropZones.title, icon: "square.and.arrow.down.on.square",
                 keywords: NotchDropTarget.allCases.map { $0.zenithTitle(language) },
                 aliases: ["drop zone", "zona drop", "hapus latar", "remove background"]),
            page(.zenithWatermark, title: watermark.title, icon: "signature",
                 keywords: [watermark.defaultPreset, watermark.content, watermark.chooseLogo, watermark.shadow],
                 aliases: ["tanda air", "watermark foto", "logo foto"]),
            // Screen capture.
            page(.zenithDesignOverlay, title: overlay.title, icon: "square.on.square.dashed",
                 keywords: [overlay.shortcut, overlay.defaultOpacity, overlay.defaultBlend, overlay.grid],
                 aliases: ["overlay", "Figma", "pixel perfect", "QA desain", "overlay desain", "referensi desain"],
                 feature: .screenshot),
            page(.zenithBeautify, title: beautify.title, icon: "wand.and.stars",
                 keywords: [beautify.afterCapture],
                 aliases: ["percantik", "bingkai", "frame", "mockup", "Instagram"], feature: .screenshot),
            // Rows under More options on the sound and capture pages: search opens the fold.
            page(.zenithMixerVisibleApps, title: strings.mixerVisibleApps, icon: "eye.slash",
                 keywords: [strings.mixerAllShown, strings.mixerHiddenCountLabel],
                 aliases: ["hide app", "sembunyikan aplikasi", "daftar aplikasi"], feature: .mixer),
            page(.zenithScreenshotLoupe, title: shot.loupeStartsOnToggle, icon: "magnifyingglass",
                 keywords: [shot.loupeRememberZoomToggle, shot.loupeDefaultZoomLabel, shot.loupeWheelZoomLabel,
                            shot.hideVorssaintWindowsToggle],
                 aliases: ["loupe", "kaca pembesar", "zoom"], feature: .screenshot),
            page(.zenithScreenshotMore, title: shot.defaultActionLabel, icon: "photo.badge.checkmark",
                 keywords: [shot.confirmationPreviewToggle, shot.confirmationPreviewDurationLabel,
                            shot.previewPositionLabel, shot.previewFocusToggle],
                 aliases: ["after capture", "setelah tangkap", "preview"], feature: .screenshot),
            page(.zenithRecordingMore, title: recorder.qualityLabel, icon: "dial.medium",
                 keywords: [recorder.frameRateLabel, recorder.gifFrameRateLabel],
                 aliases: ["fps", "kualitas rekaman", "frame rate"], feature: .screenRecorder),
            // Clipboard.
            page(.zenithQR, title: qr.title, icon: "qrcode",
                 keywords: [qr.correction, qr.logo, qr.fromClipboard, qr.scan, qr.newCode],
                 aliases: ["QR", "kode QR", "pindai", "pindai QR", "scan QR", "barcode"]),
            // Menu Bar, where the hider's section follows the panel's and the icon's.
            SettingsSearchItem(id: .setting(.zenithMenuBarHider),
                               destination: FeatureSettingsDestination(.menuBar, sectionAnchor: .zenithMenuBarHider),
                               title: hider.title, icon: "menubar.arrow.up.rectangle",
                               keywords: [hider.enable, hider.alwaysHidden, hider.delay, hider.clickOutside, hider.hover,
                                          hider.notch, hider.shortcutToggle, hider.shortcut],
                               aliases: ["menu bar", "sembunyikan ikon", "sembunyikan ikon menu bar", "ikon menu bar",
                                         "hidden bar", "Bartender"]),
        ]
        // Claude Code's hooks show in the Agents module while Claude is on.
        if state.on(DefaultsKey.notchAgentsClaude) {
            items.append(section(.zenithClaudeHooks, in: .module(.agents), title: hooks.section, icon: "sparkles",
                                 keywords: [hooks.connect, hooks.sound, chime.alert, chime.soundAndIsland, chime.needsYou],
                                 aliases: ["Claude Code", "hooks", "live steps", "langkah Claude", "chime", "Tink", "bunyi",
                                           "suara Claude", "Claude butuh kamu"], feature: .notchAgents))
        }
        return items
    }

    /// The anchors that only name a search result; the page it opens has no
    /// such section. Zenith fork: the hider has a section of its own on Menu Bar now.
    static let unplacedAnchors: Set<SettingsSectionAnchor> = []

    // MARK: Builders

    /// A module of the island's Content tab, which opens with its options
    /// outlined. A section rather than a `.notch` result, whose identity the
    /// command bar keeps for the island's own labels.
    private static func module(_ module: NotchModule, _ anchor: SettingsSectionAnchor, title: String,
                               keywords: [String], aliases: [String]) -> SettingsSearchItem {
        section(anchor, in: .module(module), title: title, icon: module.symbol, keywords: keywords, aliases: aliases)
    }

    /// A section inside one of the island's tabs or module options.
    private static func section(_ anchor: SettingsSectionAnchor, in location: NotchSettingsLocation, title: String,
                                icon: String, keywords: [String], aliases: [String],
                                feature: AppFeature? = nil) -> SettingsSearchItem {
        SettingsSearchItem(id: .setting(anchor), destination: FeatureSettingsDestination(notch: location, sectionAnchor: anchor),
                           title: title, icon: icon, keywords: keywords, feature: feature, aliases: aliases)
    }

    /// A section of an ordinary Settings page.
    private static func page(_ anchor: SettingsSectionAnchor, title: String, icon: String, keywords: [String],
                             aliases: [String], feature: AppFeature? = nil) -> SettingsSearchItem {
        SettingsSearchItem(id: .setting(anchor), destination: FeatureSettingsDestination(anchor.page, sectionAnchor: anchor),
                           title: title, icon: icon, keywords: keywords, feature: feature, aliases: aliases)
    }
}

private extension SettingsSearchItem {
    init(id: ID, destination: FeatureSettingsDestination, title: String, icon: String, keywords: [String],
         feature: AppFeature? = nil, aliases: [String]) {
        self.init(id: id, destination: destination, title: title, icon: icon, keywords: keywords, feature: feature)
        self.aliases = aliases
    }
}
