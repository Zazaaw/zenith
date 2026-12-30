// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

// The runner lists every independently selectable suite. A filtered run says
// exactly which suites ran; an unknown or empty selection is an error.
@main
struct MetricsTests {
    static func main() {
        // Zenith fork: the tests run real code on the owner's Mac; nothing beeps,
        // chimes or listens to the keyboard while they do.
        ZenithQuiet.isOn = true
        let suite = TestSuite()
        let groups: [(String, () -> Void)] = [
            ("harness", {
                TestHarnessTests.run(suite)
                ZenithQuietTests.run(suite) // Zenith fork: tests make no sound
                PreferenceNamespaceTests.run(suite)
            }),
            ("metrics", {
                MetricsFeatureTests.run(suite)
                DiskCapacityTests.run(suite)
                MenuBarBatteryWarningTests.run(suite)
                ProcessNameContract.run(suite)
                SystemMonitorCPUTests.run(suite)
                SystemMonitorPlanTests.run(suite)
                SystemSectionBreakdownTests.run(suite)
            }),
            ("clipboard", {
                ClipboardFeatureTests.run(suite)
                PastePlainTests.run(suite)
            }),
            ("pointer-input", {
                PointerOnDisplayContract.run(suite)
                PointerInputFeatureTests.run(suite)
                MouseSpacesGestureTapTests.run(suite)
                SmoothScrollRoutingTests.run(suite)
                KeyboardDebounceTapTests.run(suite)
                PointerDisplayLookupContract.run(suite)
                SuperKeyTapContract.run(suite)
                PointerScreenContract.run(suite)
            }),
            ("scroll-modifier", {
                ScrollHorizontalModifierTests.run(suite)
                ScrollZoomFocusTests.run(suite)
            }),
            ("scroll-speed", { ScrollSpeedTests.run(suite) }),
            ("linear-scroll", { LinearScrollTapTests.run(suite) }),
            ("preferences", { PreferencesFeatureTests.run(suite) }),
            ("app-management", {
                AppManagementFeatureTests.run(suite)
                DiskImageHomebrewTests.run(suite)
            }),
            ("window-layout", { WindowLayoutFeatureTests.run(suite) }),
            ("media", { MediaFeatureTests.run(suite) }),
            ("media-layout", { MediaWorkspaceLayoutTests.run(suite) }),
            ("mixer", {
                MixerRenderContinuityTests.run(suite)
                MixerNativeDragTests.run(suite)
                MixerOutputAdjustmentContract.run(suite)
                MixerHeadphonesDisconnectContract.run(suite)
                MixerLevelCompensationContract.run(suite)
                MixerTapConfigurationTests.run(suite)
                MixerGainRampContract.run(suite)
                SoundOutputSwitchContract.run(suite)
                MixerUniversalRoutingContract.run(suite)
                AirPlayRingBufferContract.run(suite)
                AirPlayRouteContract.run(suite)
                AirPlayMixLimiterContract.run(suite)
                AirPlayStreamRegistryContract.run(suite)
                AirPlayFeedDriverContract.run(suite)
                AirPlayRateChangeContract.run(suite)
                AirPlayPrivateAPIContract.run(suite)
                AirPlayAvailabilityContract.run(suite)
                AirPlayConcurrentLanesContract.run(suite)
                AirPlayBacklogContract.run(suite)
                AirPlayIdleContract.run(suite)
                MixerInputVolumeContract.run(suite)
                MixerPercentKeyTests.run(suite)
                MixerFeatureTests.run(suite)
            }),
            ("audio-priority", { AudioPriorityTests.run(suite) }),
            ("shelf", { ShelfFeatureTests.run(suite) }),
            ("overlays", { OverlayPanelTests.run(suite) }),
            ("updates", {
                UpdateFeatureTests.run(suite)
                LaunchAtLoginSettingsTests.run(suite)
                PostUpdateStatusItemRecoveryTests.run(suite)
                UpdateAdminInstallContract.run(suite)
                UpdateHighlightsTests.run(suite)
                UpdateIntroFlowTests.run(suite)
                ReleaseDigestTests.run(suite)
            }),
            ("repository", { RepositoryFeatureTests.run(suite) }),
            ("screenshots", {
                ScreenshotClipboardTests.run(suite)
                ScreenshotAutoCopyTests.run(suite)
                ScreenshotCanvasSupportTests.run(suite)
                ScreenshotImageLayerTests.run(suite)
                ScreenshotImageImportTests.run(suite)
                ScreenshotImageFileTests.run(suite)
                ScreenshotCanvasModelTests.run(suite)
                ScreenTextCompletionTests.run(suite)
                ScreenshotOCRControlTests.run(suite)
                ScreenshotPreviewHoverTests.run(suite)
                ScreenshotWatermarkTests.run(suite)
                ScreenshotFeatureTests.run(suite)
                RecentCapturePanelTests.run(suite)
                ScreenshotSpotlightEditingTests.run(suite)
                ScreenshotShareCompletionTests.run(suite)
                ScreenshotAutoShelfTests.run(suite)
                ScreenshotScrollingCaptureTests.run(suite)
                ScreenshotAttachedCaptureTests.run(suite)
            }),
            ("recorder", {
                RecorderGIFWriterTests.run(suite)
                RecorderFastGIFWriterTests.run(suite)
                RecorderFeatureTests.run(suite)
                RecorderZoomAimingTests.run(suite)
                RecorderExportSpeedTests.run(suite)
                RecorderExportControlsTests.run(suite)
                RecorderExportRenderingTests.run(suite)
                RecorderFastGIFExportTests.run(suite)
            }),
            ("command-bar", {
                CommandBarFeatureTests.run(suite)
                CommandBarSelectionTests.run(suite)
            }),
            ("transient-paste", { TransientPasteTests.run(suite) }),
            ("notch-music", { NotchMusicExtrasTests.run(suite) }),
            ("notch", {
                NotchTests.run(suite)
                NotchCompactTests.run(suite)
                NotchCapsuleTests.run(suite)
                PlainTextLineMoverTests.run(suite)
                NotchVolumeKeyTests.run(suite)
                NotchPresentationProbeArgumentTests.run(suite)
                ZenithIslandTests.run(suite) // Zenith fork
            }),
            ("switcher-model", { SwitcherModelFeatureTests.run(suite) }),
            ("agents", { NotchAgentTests.run(suite) }),
            ("features", {
                FeatureCatalogTests.run(suite)
                MenuPanelSectionGateContract.run(suite)
                StartupGatingTests.run(suite)
            }),
            ("shortcut-clearing", { ShortcutClearingTests.run(suite) }),
            ("utilities", {
                UtilitiesFeatureTests.run(suite)
                TextSnippetExpansionTests.run(suite)
                QuickTogglesAlertTests.run(suite)
                QuickTogglesQuitAllTests.run(suite)
                QuitAppsRuntimeTests.run(suite)
                PortManagerRefreshTests.run(suite)
            }),
            ("settings", {
                SettingsFeatureTests.run(suite)
                SettingsSearchCoverageTests.run(suite)
                RadialFilePickerTests.run(suite)
                SettingsWindowTests.run { suite.expect($0, $1) }
                NotchSettingsChoiceTests.run(suite)
                MonitorTokenTests.run(suite)
                ZenithAboutTests.run(suite) // Zenith fork
            }),
            ("feature-hub-layout", { FeatureHubLayoutTests.run(suite) }),
            ("display-restoration", {
                DisplayRestorationTests.run(suite)
                BrightnessStepTests.run(suite)
                BrightnessKeyRoutingTests.run(suite)
            }),
            ("speaker-volume", {
                DisplaySpeakerVolumeTests.run(suite)
                MonitorVolumeKeySettingsTests.run(suite)
            }),
            ("software-dimming", { SoftwareDimmingRouteTests.run { suite.expect($0, $1) } }),
            ("capture", {
                ScreenshotSelectionRefreshContract.run(suite)
                ScreenshotCountdownTests.run(suite)
            }),
            ("keyboard", {
                KeyboardFeatureTests.run(suite)
                AssistiveKeyboardTests.run(suite)
                ScreenshotToolShortcutTests.run(suite)
            }),
            ("storage", {
                RecentCaptureStoreTests.run(suite)
                RecorderPresetImageStoreTests.run(suite)
                StorageFeatureTests.run(suite)
                ScratchpadStoreContractTests.run(suite)
            }),
            ("quit-protection", {
                QuitProtectionHUD.progressChecks(suite)
                QuitProtectionRoutingContract.QuitProtectionService.routingChecks(suite)
            }),
            ("scratchpad", { ScratchpadMarkTests.run { suite.expect($0, $1) } }),
            ("recording", {
                RecorderPreparationTests.run(suite)
                RecorderSampleTimingTests.run(suite)
                RecorderWriterTests.run(suite)
                RecorderExportChipTests.run { suite.expect($0, $1) }
            }),
            ("network", {
                NetworkFeatureTests.run(suite)
                SpeedTestTests.run(suite)
                NetworkAddressTests.run { suite.expect($0, $1) }
            }),
            ("app-updates", {
                AppUpdateHandoffTests.run(suite)
                AppUpdatesContract.run(suite)
                AppUpdateRulesContract.run(suite)
            }),
            ("localization", {
                LocalizationTests.run(suite)
                LocalizationFeatureContractTests.run(suite)
            }),
            ("cleaner", {
                CleanerEligibilityTests.run(suite)
                CleanerLastRunContract.run(suite)
                CleanerScanFlowTests.run(suite)
                CleanerLayoutTests.run(suite)
            }),
            ("homebrew-filter", { PanelHomebrewFilterPickerTests.run(suite) }),
            ("uninstaller", {
                HomebrewOwnershipTests.run(suite)
                HomebrewOperationLogRetentionTests.run(suite)
                UninstallerFlowTests.run(suite)
                UninstallerTrashTests.run(suite)
                UninstallerBulkSelectionTests.run(suite)
                MixedStateCheckboxTests.run(suite)
                UninstallerCommandBarCleanupTests.run(suite)
                SelfUninstallContract.run(suite)
            }),
            ("force-quit", { ProcessForceQuitTests.run(suite) }),
            ("launcher", { QuickLauncherContract.run(suite) }),
            ("dock-autohide", {
                DockPreviewPositionTests.run(suite)
                DockPreviewScrollTests.run(suite)
                DockAutohideHoldTests.run(suite)
                DockPreviewFrameRestorationTests.run(suite)
            }),
            ("spaces-order", { SpacesOrderTests.run(suite) }),
            ("switcher", {
                SwitcherHoverSelectionTests.run(suite)
                SwitcherAllWindowsTests.run(suite)
                AXWindowResolverTests.run(suite)
                SwitcherSearchLayoutTests.run(suite)
                SwitcherScrollContract.run(suite)
                SwitcherActivationTests.run(suite)
                AXHiddenSpaceLookupTests.run(suite)
                SwitcherWindowCloseTests.run(suite)
                WindowServerCaptureContract.run(suite)
            }),
            ("keep-awake", {
                KeepAwakeCatalogContract.run(suite)
                MenuPanelToggleLabelContract.run(suite)
                KeepAwakeLidSleepTests.run { suite.expect($0, $1) }
                KeepAwakeTimerHandoffTests.run { suite.expect($0, $1) }
            }),
            ("wallpaper", {
                WallpaperContract.run(suite)
                WallpaperThumbnailTests.run(suite)
            }),
            ("emoji", { CommandBarEmojiContract.run(suite) }),
            // Zenith fork.
            ("wakatime", {
                WakaTimeTests.run(suite)
                WakaTimeConfigPresenceTests.run(suite) // Zenith fork: the island's remembered config check
            }),
            ("lockscreen-widgets", { LockScreenWidgetsTests.run(suite) }),
            ("lockscreen-terminal", { LockScreenTerminalTests.run(suite) }),
            ("lockscreen-v2", { LockScreenV2Tests.run(suite) }),
            ("lockscreen-settings", { LockScreenSettingsTests.run(suite) }),
            ("lockscreen-jobs", { LockScreenJobFeedTests.run(suite) }),
            ("vercel", { VercelTests.run(suite) }),
            ("gh", { GitHubTests.run(suite) }),
            ("command-activity", { CommandActivityTests.run(suite) }),
            ("export-tracker", { ExportTrackerTests.run(suite) }),
            ("claude-hooks", { ClaudeHooksTests.run(suite) }),
            ("photo-actions", { PhotoActionsTests.run(suite) }),
            ("watermark", { WatermarkTests.run(suite) }),
            ("design-overlay", { DesignOverlayTests.run(suite) }),
            ("screenshot-beautify", { ScreenshotBeautifyTests.run(suite) }),
            ("menubar-hider", { MenuBarHiderTests.run(suite) }),
            ("notices", { ZenithNoticeTests.run(suite) }),
            ("island-room", { IslandRoundThreeTests.run(suite) }),
            ("island-motion", { IslandMotionTests.run(suite) }),
            ("island-motion-system", { IslandMotionSystemTests.run(suite) }), // Zenith fork: one motion source, agent frame rate
            ("music-saver", { MusicSaverTests.run(suite) }), // Zenith fork: the music bars and their tap in the battery saver
            ("lock-island", { LockIslandTests.run(suite) }),
            ("island-floor", { IslandFloorTests.run(suite) }),
            ("island-fit", { IslandFitTests.run(suite) }), // Zenith fork
            ("reply", { ReplyTests.run(suite) }),
            ("home-layout", { HomeLayoutTests.run(suite) }),
            ("tab-bar", { TabBarTests.run(suite) }),
            ("drop-zones", { DropZonesTests.run(suite) }),
            ("card-import", { CardImportTests.run(suite) }),
            ("card-backup", { BackupTests.run(suite) }), // Zenith fork
            ("dev-servers", { DevServersTests.run(suite) }),
            ("recap", { RecapTests.run(suite) }),
            ("gpt", { ZenithGPTTests.run(suite) }), // Zenith fork: the OpenAI key's requests
            ("batteries", { BatteriesTests.run(suite) }), // Zenith fork: readers, alerts, last known
            ("sky", { SkyTests.run(suite) }),
            ("qr", { QRTests.run(suite) }),
            ("workspaces", { WorkspacesTests.run(suite) }),
            ("repo-status", { GitTests.run(suite) }), // the Git page
            ("batteries-island", { BatteriesIslandTests.run(suite) }), // Zenith fork: the Batteries page, widget and card
            ("prompter", { PrompterTests.run(suite) }),
            ("fork-settings-search", { ForkSettingsSearchTests.run(suite) }),
            ("settings-sidebar", { SettingsSidebarTests.run(suite) }), // Zenith fork: the floating sidebar, its groups and icons
            ("settings-kit", { SettingsKitTests.run(suite) }), // Zenith fork: the Settings kit's tints, captions, More options, motion
            ("island-settings", { IslandSettingsPagesTests.run(suite) }), // Zenith fork: the Island group's pages
            ("remote-lock", { RemoteControlTests.run(suite) }), // Zenith fork: lock and status from an iPhone
            ("face-unlock-flow", { FaceUnlockFlowTests.run(suite) }), // Zenith fork: security, triggers, setup
            ("face-unlock-recognition", { FaceUnlockRecognitionTests.run(suite) }), // Zenith fork
            ("face-unlock-liveness", { FaceUnlockLivenessTests.run(suite) }), // Zenith fork: Glance's liveness self-test
            ("batteries-settings", { BatteriesSettingsTests.run(suite) }), // Zenith fork: Settings → Batteries
            ("mechakey", { MechakeyTests.run(suite) }), // Zenith fork: keyboard sounds, from Mechvibes' packs
            ("pocket", { PocketTests.run(suite) }), // Zenith fork: Zenith Pocket's Mac side
            ("pocket-claude", { PocketClaudeTests.run(suite) }), // Zenith fork: Claude Code on the phone, Away mode
            ("pocket-kickoff", { PocketKickoffTests.run(suite) }), // Zenith fork: Claude Code started from the phone
            ("pocket-settings", { PocketSettingsTests.run(suite) }), // Zenith fork: Settings → iPhone & Watch
            ("pocket-watchtower", { PocketWatchtowerTests.run(suite) }), // Zenith fork: sites and the safety of the person's work
            ("pocket-mac", { PocketMacTests.run(suite) }), // Zenith fork: Zenith Pocket's Mac tab
            ("pocket-remote", { PocketRemoteTests.run(suite) }), // Zenith fork: Pocket Remote's decisions
            ("pocket-expiry", { PocketExpiryTests.run(suite) }), // Zenith fork: the reminder before Pocket expires
            ("pocket-renew", { PocketRenewTests.run(suite) }), // Zenith fork: renewing sideloaded apps on their own
            ("pocket-wifi", { PocketWifiMacTests.run(suite) }), // Zenith fork: the way out, a week of it, and who joined
            ("pocket-projects", { PocketProjectsMacTests.run(suite) }), // Zenith fork: every site on Vercel, ideas and pushes
            ("pocket-phone-settings", { PocketPhoneSettingsTests.run(suite) }), // Zenith fork: settings from the phone
            ("pocket-deck", { PocketDeckMacTests.run(suite) }), // Zenith fork: Pocket Deck
            ("pocket-black-hole", { PocketBlackHoleTests.run(suite) }), // Zenith fork: Throw's black hole
            ("pocket-camera-presets", { PocketCameraPresetsTests.run(suite) }), // Zenith fork: Pocket Camera's presets
            ("pocket-away", { PocketAwayTests.run(suite) }), // Zenith fork: the away lock
            ("pocket-intruder", { PocketIntruderTests.run(suite) }), // Zenith fork: the wrong-password photo
            ("translate", { TranslateTests.run(suite) }), // Zenith fork: Translate's language choice, text and clipboard
            ("meetings", { MeetingsTests.run(suite) }), // Zenith fork: call links, the next meeting, notice timing
            ("caps-lock-island", { CapsLockIslandTests.run(suite) }), // Zenith fork: Caps Lock in the island
            ("cpu-hog", { CpuHogTests.run(suite) }), // Zenith fork: the notice for an app using a lot of CPU
            ("localsend", { LocalSendTests.run(suite) }), // Zenith fork: the protocol, naming, the loopback transfers
            ("orbit-catalog", { OrbitCatalogTests.run(suite) }), // Zenith fork: the Features page's catalog, routing and search
            ("appearance", { AppearanceSettingsTests.run(suite) }), // Zenith fork: Settings → Appearance, its glass and battery saver
            ("remove-background", { RemoveBackgroundTests.run(suite) }), // Zenith fork: naming, sources, crop bounds
            ("emoji-picker", { EmojiPickerTests.run(suite) }), // Zenith fork: Unicode's list, search, tones, recents
            ("calculator", { CalculatorTests.run(suite) }), // Zenith fork: the parser, evaluator, format and history
            ("app-lock", { AppLockTests.run(suite) }), // Zenith fork: when an app is covered, how an unlock ends
            ("privacy-blur", { PrivacyBlurTests.run(suite) }), // Zenith fork: regions, reveal, placement, auto-on
            ("pocket-files", { PocketFilesTests.run(suite) }), // Zenith fork: preferences, paths, listing, search
            ("desktop-widgets", { DesktopWidgetsTests.run(suite) }), // Zenith fork: preferences, placement, words, registries
            ("lid-fold", { LidFoldTests.run(suite) }), // Zenith fork: the sensor reports, the motion, safety and capture timing
        ]
        var selected = Set<String>()
        var listOnly = false
        for argument in CommandLine.arguments.dropFirst() {
            if argument == "--list" {
                listOnly = true
                continue
            }
            guard argument.hasPrefix("--suite="),
                  groups.contains(where: { $0.0 == String(argument.dropFirst(8)) }) else {
                fputs("Unknown test selection: \(argument)\n", stderr)
                exit(2)
            }
            selected.insert(String(argument.dropFirst(8)))
        }
        if listOnly {
            groups.forEach { print($0.0) }
            exit(0)
        }
        // notch-music is a focused subset already executed by notch. Running it
        // twice in an unfiltered pass also repeats stateful adapter fixtures.
        for (name, body) in groups where (selected.isEmpty && name != "notch-music") || selected.contains(name) {
            suite.run(name, body)
        }
        suite.finish()
    }
}
