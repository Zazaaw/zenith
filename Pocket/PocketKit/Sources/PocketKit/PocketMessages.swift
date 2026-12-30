// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// MARK: Mac → phone

/// Everything the phone shows about the Mac, as of `PocketEnvelope.sentAt`.
/// Optional parts are nil when the Mac has nothing to say (no WakaTime key,
/// prayer times off, nothing playing …), and the phone hides them.
public struct PocketMacState: Codable, Hashable, Sendable {
    public struct Battery: Codable, Hashable, Sendable {
        public var percent: Int
        public var charging: Bool
        /// Minutes to full while charging, or left while on battery.
        public var minutesRemaining: Int?
        /// On power. With `charging` false this is a Mac held at a charge
        /// limit, which the phone says as "plugged in", not "on battery".
        /// Optional so a state from an older Zenith still reads.
        public var pluggedIn: Bool?
        public init(percent: Int, charging: Bool, minutesRemaining: Int? = nil, pluggedIn: Bool? = nil) {
            self.percent = percent; self.charging = charging; self.minutesRemaining = minutesRemaining; self.pluggedIn = pluggedIn
        }
    }

    public struct Coding: Codable, Hashable, Sendable {
        public var seconds: Int
        public var goalSeconds: Int?
        public var topLanguage: String?
        public var topLanguagePercent: Int?
        public init(seconds: Int, goalSeconds: Int? = nil, topLanguage: String? = nil, topLanguagePercent: Int? = nil) {
            self.seconds = seconds; self.goalSeconds = goalSeconds; self.topLanguage = topLanguage; self.topLanguagePercent = topLanguagePercent
        }
    }

    public struct Prayer: Codable, Hashable, Sendable {
        public var name: String
        public var at: Date
        public init(name: String, at: Date) { self.name = name; self.at = at }
    }

    /// One question a Claude Code session is waiting on.
    public struct AgentQuestion: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var project: String
        public var tool: String
        /// What it wants to run or touch, already shortened by the Mac.
        public var detail: String
        public var askedAt: Date
        /// True when Claude Code's hook waits for the phone's answer, so
        /// `.answer` reaches it (the Mac's own dialog stays open too, and the
        /// first answer wins). nil or false: only the Mac can answer it.
        public var answerable: Bool? = nil
        /// When the hook stops waiting for the phone.
        public var answerDeadline: Date? = nil
        public init(id: String, project: String, tool: String, detail: String, askedAt: Date,
                    answerable: Bool? = nil, answerDeadline: Date? = nil) {
            self.id = id; self.project = project; self.tool = tool; self.detail = detail; self.askedAt = askedAt
            self.answerable = answerable; self.answerDeadline = answerDeadline
        }
    }

    public struct AgentSession: Codable, Hashable, Sendable, Identifiable {
        public enum Status: String, Codable, Sendable { case running, waiting, done }
        public var id: String
        public var project: String
        public var status: Status
        public var since: Date
        public init(id: String, project: String, status: Status, since: Date) {
            self.id = id; self.project = project; self.status = status; self.since = since
        }
    }

    public struct NowPlaying: Codable, Hashable, Sendable {
        public var title: String
        public var artist: String
        public var playing: Bool
        public var elapsed: TimeInterval?
        public var duration: TimeInterval?
        public var album: String? = nil
        /// SHA-256 of the artwork JPEG kept in `artworkBoxID`, when shared.
        public var artworkHash: String? = nil
        public var app: String? = nil
        public init(title: String, artist: String, playing: Bool, elapsed: TimeInterval? = nil, duration: TimeInterval? = nil) {
            self.title = title; self.artist = artist; self.playing = playing; self.elapsed = elapsed; self.duration = duration
        }
    }

    /// A battery Zenith reads on the Mac side (AirPods, keyboards, …).
    public struct Accessory: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var kind: String
        public var percent: Int?
        public var charging: Bool
        public var seenAt: Date?
        public init(id: String, name: String, kind: String, percent: Int?, charging: Bool, seenAt: Date? = nil) {
            self.id = id; self.name = name; self.kind = kind; self.percent = percent; self.charging = charging; self.seenAt = seenAt
        }
    }

    public var macName: String
    public var battery: Battery?
    public var locked: Bool
    /// When keep-awake ends; `.distantFuture` for "until turned off"; nil when off.
    public var awakeUntil: Date?
    public var coding: Coding?
    public var nextPrayer: Prayer?
    public var questions: [AgentQuestion]
    public var sessions: [AgentSession]
    public var nowPlaying: NowPlaying?
    public var accessories: [Accessory]
    /// SHA-256 of the wallpaper thumbnail in its own box, so the phone only
    /// downloads it when it changed.
    public var wallpaperHash: String?
    // The second round (PocketExtras.swift). Optional, so older states still read.
    public var claude: PocketClaude? = nil
    public var health: PocketHealth? = nil
    public var sound: PocketSound? = nil
    public var tools: PocketTools? = nil
    public var sites: PocketSites? = nil
    public var safety: PocketSafety? = nil
    /// What the Remote tab may do (PocketRemote.swift); nil when Remote is off.
    public var remote: PocketRemoteOffer? = nil
    /// The last wrong-password photo on the lock screen; nil when there is none to show.
    public var intruder: PocketIntruder? = nil
    /// Today's five prayers in order, for StandBy's day line; nil from an
    /// older Zenith or without a place.
    public var prayers: [Prayer]? = nil
    /// The Zenith settings the phone may switch (PocketModules.swift); nil
    /// from an older Zenith or when the Mac doesn't allow it.
    public var settings: PocketMacSettings? = nil
    /// The hash of Pocket Deck's keys in their box (`PocketDeckBox`), so the
    /// phone fetches them only when they changed; nil while Deck is off.
    public var deckHash: String? = nil
    /// The app in front on the Mac, by bundle ID: only while the deck has a
    /// profile, so the phone can show that app's keys.
    public var frontApp: String? = nil
    /// Pocket Deck's soundboard: what plays, and whether it's on the
    /// microphone; nil while nothing plays and no soundboard is open.
    public var soundboard: PocketSoundboardState? = nil
    /// The day and the week in numbers (PocketRecap.swift).
    public var recap: PocketRecap? = nil
    /// The next days' five prayers, so their reminders are set even when the
    /// phone hears nothing from the Mac for a while.
    public var prayersAhead: [Prayer]? = nil
    /// Nobody touched the Mac for two minutes; only told while Claude waits.
    public var idle: Bool? = nil
    /// The apps signed for 7 days at a time, and their renewal (PocketRenew.swift).
    public var renew: PocketRenew? = nil
    /// The hash of the person's projects in their box (`PocketProjectsBox`);
    /// nil while they aren't shared.
    public var projectsHash: String? = nil
    /// The hash of what the Mac knows of its networks (`PocketWifiBox`).
    public var wifiHash: String? = nil

    public init(macName: String, battery: Battery? = nil, locked: Bool = false, awakeUntil: Date? = nil,
                coding: Coding? = nil, nextPrayer: Prayer? = nil, questions: [AgentQuestion] = [],
                sessions: [AgentSession] = [], nowPlaying: NowPlaying? = nil, accessories: [Accessory] = [],
                wallpaperHash: String? = nil) {
        self.macName = macName; self.battery = battery; self.locked = locked; self.awakeUntil = awakeUntil
        self.coding = coding; self.nextPrayer = nextPrayer; self.questions = questions; self.sessions = sessions
        self.nowPlaying = nowPlaying; self.accessories = accessories; self.wallpaperHash = wallpaperHash
    }
}

/// The wallpaper thumbnail (JPEG, small), in its own box.
public struct PocketWallpaper: Codable, Hashable, Sendable {
    public var jpeg: Data
    public init(jpeg: Data) { self.jpeg = jpeg }
}

// MARK: Phone → Mac

/// The phone's own battery and its Watch's, for Zenith's Batteries.
public struct PocketDeviceReport: Codable, Hashable, Sendable {
    public struct Device: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable { case iphone, watch }
        public var kind: Kind
        public var name: String
        public var percent: Int
        public var charging: Bool
        public var readAt: Date
        public init(kind: Kind, name: String, percent: Int, charging: Bool, readAt: Date) {
            self.kind = kind; self.name = name; self.percent = percent; self.charging = charging; self.readAt = readAt
        }
    }
    public var devices: [Device]
    /// When this install of Pocket stops opening: its provisioning profile's
    /// expiry, sent by an app signed by a free Apple ID's Personal Team so
    /// Zenith can remind the person to reinstall it. nil from an App Store
    /// or TestFlight install (no profile in the bundle), the simulator, or
    /// an older app. Optional, so a report without it still reads on either side.
    public var appExpiresAt: Date? = nil
    public init(devices: [Device], appExpiresAt: Date? = nil) {
        self.devices = devices; self.appExpiresAt = appExpiresAt
    }
}

/// What the phone or Watch may ask the Mac to do. Nothing else exists: no
/// shell; files only through Pocket Files, when the Mac allows it.
public enum PocketCommand: Codable, Hashable, Sendable {
    case lock
    /// nil minutes = off; 0 = until turned off.
    case keepAwake(minutes: Int?)
    case media(MediaAction)
    case answer(questionID: String, allow: Bool)
    /// Ask the Mac to publish its state now (the app just opened).
    case refresh

    // The second round. A Mac that doesn't know one yet answers ok: false.
    /// The phone is open and watching (true) or went away (false); the Mac
    /// samples what only an open phone needs (health, sound) while it watches.
    case presence(watching: Bool)
    /// Away mode: hold finished Claude turns for a reply from the phone.
    case setAway(Bool)
    /// How long Away mode holds a finished turn: minutes, 0 = until I'm back.
    case setAwayWait(minutes: Int)
    /// A reply to a Claude Code session waiting in Away mode.
    case claudeReply(sessionID: String, text: String)
    case setVolume(Int)
    case setOutput(id: String)
    case muteMic(Bool)
    case seek(seconds: TimeInterval)
    case openWorkspace(id: String)
    /// minutes nil = stop the timer.
    case timer(minutes: Int?, label: String?)
    case pauseTimer(Bool)
    case stopDevServer(port: Int)
    case quitProcess(pid: Int32)
    /// Puts text on the Mac's clipboard.
    case sendText(String)
    /// Opens a link in the Mac's default browser (http/https only).
    case openURL(String)
    /// A file waits in drop slot `slot`; the Mac saves it to ~/Downloads/Pocket.
    case collectDrop(slot: Int)
    /// A Remote button pressed while the phone is away from the Mac's
    /// network (on it, buttons take the local link).
    case remote(PocketRemoteAction)
    /// Unlock the lock screen with Face Unlock's password, after Face ID on
    /// the phone. The Mac takes it only fresh and once (`pocketUnlockWindow`).
    case unlockMac
    /// The phone waits on the internet relay: join it there for the trackpad
    /// and the screen (PocketFar.swift). Only the pairing's key opens the link.
    case remoteFar
    /// Pocket Files: browse, search and carry files (PocketFiles.swift).
    /// The Mac answers with `PocketLive.files`, not a result.
    case files(PocketFilesRequest)
    /// Switches one of the settings the Mac listed in `PocketMacState.settings`.
    case setSetting(id: String, on: Bool)
    /// Throw: a finger came down on what's about to be thrown (true), so
    /// the Mac's notch opens as the phone's does, or it let go without
    /// throwing (false). What's thrown then comes as Send to Mac does
    /// (`sendText`, `openURL`, `collectDrop`), and lands through the open hole.
    case throwHold(Bool)
    /// Pocket Deck: the key with this id was pressed. The Mac does what it
    /// itself has under that id (PocketDeck.swift), nothing the phone says.
    case deck(key: String)
    /// Pocket Deck: a key held or tapped twice (a plain tap is `.deck`).
    case deckGesture(key: String, gesture: PocketDeckGesture)
    /// Pocket Deck: a dial turned, steps to the right (negative: left).
    case deckDial(key: String, steps: Int)
    /// A soundboard folder opened (true) or left (false) on the phone: the
    /// Mac puts its sounds and the microphone on BlackHole and makes that
    /// the Mac's input, then puts the input back.
    case soundboard(open: Bool)
    /// Kickoff: start Claude Code in the background on the Mac, in one of
    /// the folders it listed (`PocketClaude.projects`), with this task.
    /// `queue` waits for the tasks before it (and for the 5-hour limit to
    /// renew) instead of starting now. `photoSlot` is a drop slot holding a
    /// picture for Claude to look at. The Mac starts nothing unless the
    /// person let the phone do so there.
    case claudeStart(projectID: String, text: String, queue: Bool, photoSlot: Int?)
    /// Stop: the session ends its turn before its next step.
    case claudeStop(sessionID: String)
    /// Takes a task that hasn't started off the queue.
    case claudeCancelTask(id: String)
    /// Overnight: the Mac stays awake while the queue has work.
    case setOvernight(Bool)
    /// Renew: sign and install these apps again, in turn. The Mac knows only
    /// the ones its own install scripts noted; any other id is refused.
    case renew(apps: [String])
    /// Projects: look at the sites again now (the page opened, or was pulled).
    case projectsLook
    /// Projects: an idea, saved as an issue in the site's repository.
    case projectIdea(siteID: String, text: String)
    /// Projects: put a folder's commits online. Without a remote yet, the Mac
    /// makes a private repository for it. Only a folder the Mac listed.
    case pushProject(path: String)
    /// Wi-Fi: look at the way out again now. `phone`: the phone's own address
    /// on the network, so the Mac knows which of the things on it is the phone.
    case wifiLook(phone: String?)
    /// Wi-Fi: what a network is, and whether it's theirs to look around in.
    case nameNetwork(id: String, name: String, mine: Bool)
    /// Wi-Fi: whose a thing on the network is.
    case nameDevice(networkID: String, id: String, name: String, mine: Bool)

    public enum MediaAction: String, Codable, Sendable { case playPause, next, previous }
}

/// The Mac's reply to a command, so the phone can confirm or show why not.
public struct PocketCommandResult: Codable, Hashable, Sendable {
    public var commandID: UUID
    public var ok: Bool
    public var message: String?
    public init(commandID: UUID, ok: Bool, message: String? = nil) {
        self.commandID = commandID; self.ok = ok; self.message = message
    }
}

// MARK: Live messages

/// What travels over the Realtime channel. State goes both live (for an open
/// app) and into the box (for a closed one).
public enum PocketLive: Codable, Hashable, Sendable {
    case macState(PocketMacState)
    case report(PocketDeviceReport)
    case command(PocketCommand)
    case result(PocketCommandResult)
    case wallpaperChanged(hash: String)
    /// The Mac's answer to a `PocketCommand.files`.
    case files(PocketFilesReply)
    /// How a push the phone asked for ended (`PocketCommand.pushProject`).
    case projects(PocketPushed)
}

public enum PocketPurpose {
    public static let live = "live"
    public static func box(_ id: String) -> String { "box/" + id }
}
