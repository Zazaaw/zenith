// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: LocalSend's words: its Settings page, the island's notices,
// the send panel and the drop zone. English in every language, as Zenith's
// own features are. Settings search still finds the page by Indonesian
// aliases (LocalSendSearch). Placeholders in braces are filled by
// LocalSendFormat.

struct ZenithLocalSendStrings {
    // Page.
    let title = "LocalSend"
    let subtitle = "Swap files with Android phones, Windows and Linux PCs on the same Wi‑Fi, through the free LocalSend app on the other device. Nothing goes through the internet."
    let enable = "Enable LocalSend"
    let enableHint = "Off, Zenith doesn’t listen for or announce itself to other devices."
    let firstTime = "The first time LocalSend turns on, macOS may ask whether Zenith can find devices on your local network and accept incoming connections. Allow both, or phones and PCs can’t see this Mac."
    let chipEncrypted = "Encrypted"
    let chipPlain = "Unencrypted"
    let chipPIN = "PIN"
    let chipNearbyOne = "1 device nearby"
    /// "{n} devices nearby"
    let chipNearbyMany = "{n} devices nearby"

    // Status.
    let status = "Status"
    let statusOff = "Off"
    let statusBusy = "Port in use"
    let statusStopped = "Stopped"
    let statusReady = "Ready to receive"
    let statusStarting = "Starting…"
    let statusPortInUse = "Port 53317 is in use, often by the LocalSend app on this Mac. Quit it, then turn LocalSend off and on again."
    /// "Zenith couldn’t start listening: {error}"
    let statusFailed = "Zenith couldn’t start listening: {error}"
    let tryAgain = "Try Again"

    // Stage.
    let stageCaption = "Devices running LocalSend on this Wi‑Fi see this Mac by its name. Every file that comes in waits for your Accept."
    let stageReceive = "Receive"
    let stageSend = "Send"

    // This Mac.
    let thisMacSection = "This Mac"
    let deviceName = "Device name"
    let deviceNameInfo = "What other devices show for this Mac. Empty uses the Mac’s own name."
    let fingerprint = "Fingerprint"
    let fingerprintInfo = "LocalSend devices recognise this Mac by its certificate’s fingerprint, made on this Mac the first time LocalSend turned on. It never leaves the Mac except as part of the certificate."
    let encryption = "Encryption"
    let encryptionHTTPS = "HTTPS"
    let encryptionHTTP = "HTTP"
    let encryptionInfoHTTPS = "Transfers are encrypted with this Mac’s own certificate, and Zenith checks each device’s certificate against the fingerprint it announced."
    let encryptionInfoHTTP = "This macOS version can’t keep LocalSend’s certificate outside the keychain, so transfers aren’t encrypted. Only use it on a network you trust."

    // Receiving.
    let receivingSection = "Receiving"
    let askBefore = "Ask before receiving"
    let askBeforeInfo = "Every transfer waits for Accept in the island. Zenith never takes files on its own, and nothing is saved until you accept."
    let requirePIN = "Require a PIN"
    let requirePINInfo = "Senders type this PIN before their request reaches you. Wrong guesses lock a device out for a minute."
    let pinPlaceholder = "4–12 characters"
    let pinInvalid = "Use 4 to 12 characters, without spaces."
    let saveTo = "Save to"
    let saveToInfo = "Files keep their names; one that’s already there becomes “name 2”. Folders arrive as folders."
    let choose = "Choose…"
    let useDownloads = "Use Downloads"

    // Sending.
    let sendingSection = "Sending"
    let sendFiles = "Send Files…"
    let sendRow = "Send to a device"
    let sendFilesInfo = "Pick files or folders, then a device on this Wi‑Fi. You can also drop files on the island and choose LocalSend."
    let nearby = "Nearby"
    let nearbyNone = "No devices found yet. Open LocalSend on the other device, on the same Wi‑Fi."
    let lookAgain = "Look Again"
    let lookAgainRow = "Find devices"
    let lookAgainInfo = "Asks every LocalSend device on this Wi‑Fi to answer. Zenith only does this while you’re choosing where to send."

    // More options.
    let resetIdentity = "Reset…"
    let resetIdentityRow = "New fingerprint"
    let resetConfirm = "Make a new fingerprint?"
    let resetIdentityInfo = "Makes a new certificate. Devices that remembered this Mac see it as a new device."
    let footnote = "LocalSend is an open protocol by the LocalSend project. Zenith speaks it natively: nothing leaves this Mac except files you send to a device you chose, and nothing is collected."

    // Notices.
    /// "{device} wants to send a file"
    let requestOne = "{device} wants to send a file"
    /// "{device} wants to send {n} files"
    let requestMany = "{device} wants to send {n} files"
    /// "{file} and {n} more"
    let andMore = "{file} and {n} more"
    let accept = "Accept"
    let decline = "Decline"
    /// "{file} from {device}"
    let receivedOne = "{file} from {device}"
    /// "{n} files from {device}"
    let receivedMany = "{n} files from {device}"
    /// "in {folder}"
    let inFolder = "in {folder}"
    /// "Transfer from {device} stopped"
    let receiveStopped = "Transfer from {device} stopped"
    let nothingSaved = "Nothing was saved"
    /// "{n} of {total} saved"
    let partlySaved = "{n} of {total} saved"
    /// "Sent {file} to {device}"
    let sentOne = "Sent {file} to {device}"
    /// "Sent {n} files to {device}"
    let sentMany = "Sent {n} files to {device}"
    /// "{device} declined"
    let declined = "{device} declined"
    let declinedDetail = "Nothing was sent"
    /// "Couldn’t send to {device}"
    let sendFailed = "Couldn’t send to {device}"
    let failedUnreachable = "It didn’t answer. Is LocalSend open there, on the same Wi‑Fi?"
    let failedBusy = "It’s busy with another transfer"
    let failedTooMany = "Too many wrong PINs. Try again in a minute"
    let failedFile = "A file couldn’t be read"
    /// "It answered {status}"
    let failedRefused = "It answered {status}"

    // The send panel.
    let panelTitle = "Send with LocalSend"
    let oneFile = "1 file"
    /// "{n} files"
    let manyFiles = "{n} files"
    let searching = "Looking for devices on this Wi‑Fi…"
    let searchingHint = "Open LocalSend on the other device, on the same Wi‑Fi."
    /// "Waiting for {device} to accept…"
    let waiting = "Waiting for {device} to accept…"
    /// "Sending to {device}…"
    let sending = "Sending to {device}…"
    /// "{sent} of {total}"
    let progressOf = "{sent} of {total}"
    /// "{device} asks for a PIN"
    let pinTitle = "{device} asks for a PIN"
    let pinWrong = "That PIN didn’t match. Try again."
    let pin = "PIN"
    let send = "Send"
    let cancel = "Cancel"
    let close = "Close"
    let sent = "Sent"
    let nothingToSend = "These items have no files to send."

    // Device types.
    func type(_ type: LocalSendDeviceType) -> String {
        switch type {
        case .mobile: return "Phone"
        case .desktop: return "Computer"
        case .web: return "Browser"
        case .headless: return "Terminal"
        case .server: return "Server"
        }
    }

    // The island's drop zone.
    let dropZone = "LocalSend"
    let dropZoneWhen = "Files, sent to a phone or PC nearby"
    let dropZoneOff = "Turn on LocalSend"

    /// Every string, for the coverage tests.
    var all: [String] {
        Mirror(reflecting: self).children.compactMap { $0.value as? String }
    }

    func nearbyCount(_ count: Int) -> String {
        count == 1 ? chipNearbyOne : chipNearbyMany.replacingOccurrences(of: "{n}", with: "\(count)")
    }

    /// Why a send ended without the files arriving.
    func failure(_ failure: LocalSendSendJob.Failure) -> String {
        switch failure {
        case .unreachable: return failedUnreachable
        case .tooManyAttempts: return failedTooMany
        case .file: return failedFile
        case .refused(let status): return failedRefused.replacingOccurrences(of: "{status}", with: "\(status)")
        }
    }
}

extension ZenithStrings {
    /// English in every language (see the file's note).
    static func localSend(_ language: AppLanguage) -> ZenithLocalSendStrings {
        ZenithLocalSendStrings()
    }
}

/// Settings search: the page by its English words and the Indonesian ones its
/// owner types.
enum LocalSendSearch {
    static let aliases = ["localsend", "local send", "send files", "share files", "file transfer", "android",
                          "windows", "linux", "phone", "pc", "wifi", "wi-fi", "nearby", "receive files",
                          "kirim file", "terima file", "berbagi file", "transfer file", "hp", "ponsel", "laptop",
                          "jaringan lokal", "satu wifi", "airdrop android"]

    static func keywords(_ language: AppLanguage) -> [String] {
        let text = ZenithStrings.localSend(language)
        return [text.enable, text.deviceName, text.requirePIN, text.saveTo, text.sendFiles, text.nearby,
                text.askBefore, text.fingerprint]
    }
}
