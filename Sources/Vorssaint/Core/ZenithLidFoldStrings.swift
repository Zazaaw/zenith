// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: Lid Fold's text, for its Settings page and the credits.
// English in every language, by the owner's decision, as Mechakey's.
// Settings search still finds the page by Indonesian aliases (LidFoldSearch).

struct ZenithLidFoldStrings {
    // Page.
    let title = "Lid Fold"
    let subtitle = "As you close the lid, your desktop tilts back with it, blurs from the top down and fades into dark edges. Lift the lid and it comes back sharp."
    let enable = "Enable Lid Fold"
    let enableHint = "Off, nothing runs. On, Zenith only listens to the lid sensor until the lid goes below your open angle."

    // Status and chips.
    let angleChip = "Lid"
    let statusOff = "Off"
    let statusChecking = "Looking for the lid sensor…"
    let statusNoSensor = "No lid sensor"
    let statusNeedsPermission = "Needs Screen Recording"
    let statusWaiting = "Open, desktop untouched"
    let statusFolding = "Folding"
    let statusInFocus = "Stopped, back in focus"
    let statusLidClosed = "Paused, lid closed"
    let statusExternalOnly = "Paused, built-in display not in use"
    let statusDisplayAsleep = "Paused, display asleep"
    let statusMirrored = "Paused, display mirrored"
    let statusSensorSilent = "Paused, lid sensor not answering"
    let statusRecovering = "Waiting for the built-in display…"

    // No sensor.
    let noSensorTitle = "This Mac has no lid sensor"
    let noSensor = "Lid Fold follows the lid angle sensor of newer MacBooks. Zenith can’t find one on this Mac, so there is nothing to follow."

    // Screen Recording.
    let permissionNeeded = "Lid Fold draws the folding desktop from a live picture of the built-in display, through Screen Recording. Without it, the desktop stays as it is."

    // Stage.
    let stageCaption = "A sample desktop folding as the lid closes. The real one keeps working underneath: clicks go straight through."
    let stageOpen = "Open"
    let stageHalf = "Halfway"
    let stageFolded = "Nearly closed"

    // Lid.
    let lidSection = "Lid"
    let liveAngle = "Lid angle now"
    let liveAngleInfo = "What the lid angle sensor reads right now."
    let noReading = "—"
    let openAngle = "Open angle"
    let openAngleInfo = "Above this angle your desktop is untouched. Below it, the desktop folds a little more with every degree, all the way at 8°."
    let useCurrentAngle = "Use Current Angle"
    let fromTheLid = "Set from the lid"
    let useCurrentAngleInfo = "Open the lid to where you like to work, then take that angle as the open angle."
    let currentAngleRefused = "Open the lid to where you like to work first (between 30° and 160°)."
    let lidFooter = "Lid Fold records the built-in display while the desktop folds, so macOS shows its screen recording indicator then. It stops a couple of seconds after the lid rises again."

    // Look.
    let lookSection = "Look"
    let tilt = "Fold strength"
    let tiltInfo = "How far the desktop tilts back and narrows at the top as the lid closes."
    let blur = "Blur"
    let blurInfo = "How soft the top of the desktop gets. The bottom, near the hinge, always stays sharp."
    let shade = "Edge shadow"
    let shadeInfo = "How much shadow gathers in the top corners and along the edges as the lid closes."
    let refocus = "Sharpen when the lid stops"
    let refocusInfo = "When the lid rests partway for about a second, the desktop eases back into focus, and folds again once the lid keeps closing."
    let shortcut = "Shortcut"
    let shortcutInfo = "Turns Lid Fold on or off from anywhere."
    let batteryNote = "While Appearance saves battery, the fold draws at 30 frames a second instead of the display’s rate."

    // Credits.
    let credit = "Lid Fold’s motion, its fold and blur, and how it reads the lid sensor are adapted from Softfold by Reff Wu (MIT License), and its display safety rules from Lid Plane by Jhey (GPL-3.0)."
    let softfoldCredit = "Softfold by Reff Wu, with Hinge by Noveum.ai, MIT License: the motion, the fold shader and the sensor reading."
    let lidPlaneCredit = "Lid Plane by Jhey, GNU GPL v3 or later: the display safety rules and the sensor’s report layout."
    let licenceLine = "Adapted from Softfold (MIT) and Lid Plane (GPL-3.0)."
    let showLicense = "Show licence"
    let hideLicense = "Hide licence"

    // Chips.
    func degrees(_ value: Int) -> String { "\(value)°" }
    func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    func openChip(_ value: Double) -> String { "Folds below \(Int(value.rounded()))°" }

    func status(_ status: LidFoldStatus) -> String {
        switch status {
        case .off: return statusOff
        case .checking: return statusChecking
        case .noSensor: return statusNoSensor
        case .needsPermission: return statusNeedsPermission
        case .waiting: return statusWaiting
        case .folding: return statusFolding
        case .inFocus: return statusInFocus
        case .paused(let state):
            switch state {
            case .lidClosed: return statusLidClosed
            case .externalOnly: return statusExternalOnly
            case .displayAsleep: return statusDisplayAsleep
            case .mirrored: return statusMirrored
            case .noSensor: return statusSensorSilent
            case .recovering, .ready: return statusRecovering
            }
        }
    }

    /// Every string, for the coverage tests.
    var all: [String] {
        Mirror(reflecting: self).children.compactMap { $0.value as? String }
    }
}

extension ZenithStrings {
    /// English in every language (see the file's note).
    static func lidFold(_ language: AppLanguage) -> ZenithLidFoldStrings {
        ZenithLidFoldStrings()
    }
}

/// Settings search: the page by its English words and the Indonesian ones its
/// owner types.
enum LidFoldSearch {
    static let aliases = ["lid fold", "lid", "fold", "softfold", "lid plane", "hinge", "lid angle", "close lid",
                          "perspective", "tilt", "blur desktop", "laptop lid",
                          "tutup laptop", "layar lipat", "lipat", "engsel", "sudut layar", "sudut lid",
                          "buram", "miring"]

    static func keywords(_ language: AppLanguage) -> [String] {
        let text = ZenithStrings.lidFold(language)
        return [text.enable, text.openAngle, text.useCurrentAngle, text.tilt, text.blur, text.shade,
                text.refocus, text.shortcut]
    }
}
