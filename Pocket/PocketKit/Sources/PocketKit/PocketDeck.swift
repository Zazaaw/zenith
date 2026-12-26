// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CryptoKit
import Foundation

// Pocket Deck: a grid of keys on the phone, each one thing the Mac does
// (a shortcut, an app, a link, a song, a toggle …), as a stream deck has.
// The keys are made in Zenith and kept on the Mac; the phone gets a copy in
// its own sealed box (`deckBoxID`) and sends back only a key's id
// (`PocketCommand.deck`). The Mac runs what it itself has under that id, so
// the phone can't ask for anything the person didn't put on the deck.

// MARK: The deck

public struct PocketDeck: Codable, Hashable, Sendable {
    /// The top level, in order; pages are cut from it per layout.
    public var keys: [PocketDeckKey]
    /// App icons (small HEIC or PNG) by bundle ID, for keys showing one.
    public var icons: [String: Data]
    /// The keys' pictures travel in boxes of their own (`deckPicturesBoxID`),
    /// too many for this one: each box's hash, in box order. A changed hash
    /// is a box the phone fetches again.
    public var pictureSets: [String]
    /// Keys of their own for an app: shown while that app is in front on
    /// the Mac (`PocketMacState.frontApp`), the main deck a tap away.
    public var profiles: [PocketDeckProfile]

    public init(keys: [PocketDeckKey], icons: [String: Data] = [:], pictureSets: [String] = [],
                profiles: [PocketDeckProfile] = []) {
        self.keys = keys; self.icons = icons; self.pictureSets = pictureSets; self.profiles = profiles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keys = try container.decodeIfPresent([PocketDeckKey].self, forKey: .keys) ?? []
        icons = try container.decodeIfPresent([String: Data].self, forKey: .icons) ?? [:]
        pictureSets = try container.decodeIfPresent([String].self, forKey: .pictureSets) ?? []
        profiles = (try? container.decodeIfPresent([PocketDeckProfile].self, forKey: .profiles)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keys, forKey: .keys)
        try container.encode(icons, forKey: .icons)
        try container.encode(pictureSets, forKey: .pictureSets)
        // Left out while empty, so a deck without profiles keeps its hash.
        if !profiles.isEmpty { try container.encode(profiles, forKey: .profiles) }
    }

    private enum CodingKeys: String, CodingKey { case keys, icons, pictureSets, profiles }

    /// Profiles one deck holds.
    public static let maxProfiles = 12

    /// The deck's sealed box stays under the relay's limit for one box.
    public static let maxBytes = 170_000
    /// Keys in all, folders' included.
    public static let maxKeys = 400
    /// Keys in one folder (a soundboard holds many).
    public static let maxFolderKeys = 240

    /// The key with `id`, in a folder or a profile or not.
    public func key(_ id: String) -> PocketDeckKey? {
        Self.find(id, in: keys) ?? profiles.lazy.compactMap { Self.find(id, in: $0.keys) }.first
    }

    /// The profile for the app in front, by bundle ID.
    public func profile(for bundleID: String?) -> PocketDeckProfile? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return profiles.first { $0.bundleID == bundleID }
    }

    /// The keys inside the folder key `id`; nil when it isn't one.
    public func folder(_ id: String) -> [PocketDeckKey]? {
        guard case .folder(let inside)? = key(id)?.action else { return nil }
        return inside
    }

    /// A folder holding Soundboard keys: opening it on the phone puts the
    /// Mac's soundboard on the microphone.
    public func isSoundboard(_ folderID: String) -> Bool {
        folder(folderID)?.contains { if case .soundboard = $0.action { true } else { false } } ?? false
    }

    /// Every key, folders' and profiles' too, depth first.
    public var allKeys: [PocketDeckKey] { Self.flatten(keys) + profiles.flatMap { Self.flatten($0.keys) } }

    /// The bundle IDs whose icons the keys (and the profiles' chips) show.
    public var appIcons: Set<String> {
        Set(allKeys.compactMap { if case .app(let id) = $0.icon { id } else { nil } }).union(profiles.map(\.bundleID))
    }

    /// The pictures the keys show, by name.
    public var pictureNames: Set<String> {
        Set(allKeys.compactMap { if case .picture(let name) = $0.icon { name } else { nil } })
    }

    private static func find(_ id: String, in keys: [PocketDeckKey]) -> PocketDeckKey? {
        for key in keys {
            if key.id == id { return key }
            if case .folder(let inside) = key.action, let found = find(id, in: inside) { return found }
        }
        return nil
    }

    private static func flatten(_ keys: [PocketDeckKey]) -> [PocketDeckKey] {
        keys.flatMap { key -> [PocketDeckKey] in
            if case .folder(let inside) = key.action { return [key] + flatten(inside) }
            return [key]
        }
    }

    /// The same bytes on every Mac for the same deck, for its hash.
    public func canonicalData() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dataEncodingStrategy = .base64
        return (try? encoder.encode(self)) ?? Data()
    }

    /// SHA-256 of `canonicalData`, hex: the state's `deckHash`.
    public var hash: String {
        SHA256.hash(data: canonicalData()).map { String(format: "%02x", $0) }.joined()
    }
}

/// What the deck's box holds: the deck and the hash the state names it by,
/// so the phone knows which one it has.
public struct PocketDeckBox: Codable, Hashable, Sendable {
    public var hash: String
    public var deck: PocketDeck
    public init(deck: PocketDeck) { self.hash = deck.hash; self.deck = deck }
}

extension PocketPairing {
    /// The deck's keys and icons.
    public var deckBoxID: String { derive("box/deck") }
    /// The deck's pictures, `index` of `PocketDeckPictures.maxBoxes`.
    public func deckPicturesBoxID(_ index: Int) -> String { derive("box/deck/pictures/\(index)") }
}

// MARK: Pictures

/// One box of the keys' pictures (a meme on a Soundboard key …): small HEIC
/// or PNG by name, as `PocketDeckIcon.picture` names them.
public struct PocketDeckPictures: Codable, Hashable, Sendable {
    public var pictures: [String: Data]

    public init(pictures: [String: Data]) { self.pictures = pictures }

    /// A box's pictures, under the relay's limit once sealed (as a drop's).
    public static let maxBytes = 150_000
    /// Boxes in all: what doesn't fit shows the key's symbol instead.
    public static let maxBoxes = 8
    /// One picture, at most.
    public static let maxPictureBytes = 24_000

    /// SHA-256 of the box's sorted JSON, hex: its entry in `pictureSets`.
    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dataEncodingStrategy = .base64
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The pictures cut into boxes by name, each under `maxBytes`, so the
    /// same pictures always fall in the same boxes and one new picture
    /// changes as few as it can. Too big a picture, or one past the last
    /// box, is left out.
    public static func split(_ pictures: [String: Data]) -> [PocketDeckPictures] {
        var boxes: [PocketDeckPictures] = []
        var current: [String: Data] = [:]
        var size = 0
        for name in pictures.keys.sorted() {
            guard let data = pictures[name], !data.isEmpty, data.count <= maxPictureBytes else { continue }
            let cost = data.count + name.utf8.count + 8
            if size + cost > maxBytes, !current.isEmpty {
                boxes.append(PocketDeckPictures(pictures: current))
                current = [:]; size = 0
                if boxes.count == maxBoxes { return boxes }
            }
            current[name] = data
            size += cost
        }
        if !current.isEmpty, boxes.count < maxBoxes { boxes.append(PocketDeckPictures(pictures: current)) }
        return boxes
    }
}

// MARK: Profiles

/// Keys for one app, shown on the phone while it's in front on the Mac.
public struct PocketDeckProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The app, by bundle ID.
    public var bundleID: String
    /// Its name, as the phone shows it.
    public var name: String
    public var keys: [PocketDeckKey]
    public init(id: String = UUID().uuidString, bundleID: String, name: String, keys: [PocketDeckKey] = []) {
        self.id = id; self.bundleID = bundleID; self.name = name; self.keys = keys
    }
}

// MARK: A key

public struct PocketDeckKey: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// What the key says; empty lets a live key say its own (the song, the setting).
    public var title: String
    public var icon: PocketDeckIcon
    /// The key's colour by name: blue, purple, amber, emerald, red, pink,
    /// cyan, slate. A string, so a colour a newer Mac adds still reads.
    public var tint: String
    public var action: PocketDeckAction
    /// Key Logic: what holding the key does instead (nil: the same as a tap).
    public var hold: PocketDeckAction?
    /// Key Logic: what two quick taps do instead (nil: none; a tap answers
    /// at once). A key with one waits a moment after a tap to tell them apart.
    public var doubleTap: PocketDeckAction?

    public init(id: String = UUID().uuidString, title: String, icon: PocketDeckIcon, tint: String = "slate",
                action: PocketDeckAction, hold: PocketDeckAction? = nil, doubleTap: PocketDeckAction? = nil) {
        self.id = id; self.title = title; self.icon = icon; self.tint = tint; self.action = action
        self.hold = hold; self.doubleTap = doubleTap
    }

    /// What `gesture` does on this key.
    public func action(for gesture: PocketDeckGesture) -> PocketDeckAction {
        switch gesture {
        case .tap: action
        case .hold: hold ?? action
        case .doubleTap: doubleTap ?? action
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        icon = (try? container.decode(PocketDeckIcon.self, forKey: .icon)) ?? .symbol("questionmark")
        tint = try container.decodeIfPresent(String.self, forKey: .tint) ?? "slate"
        // A key a newer Zenith made still shows; pressing it says so.
        action = (try? container.decode(PocketDeckAction.self, forKey: .action)) ?? .unsupported
        hold = try? container.decodeIfPresent(PocketDeckAction.self, forKey: .hold)
        doubleTap = try? container.decodeIfPresent(PocketDeckAction.self, forKey: .doubleTap)
    }

    private enum CodingKeys: String, CodingKey { case id, title, icon, tint, action, hold, doubleTap }

    public static let tints = ["blue", "purple", "amber", "emerald", "red", "pink", "cyan", "slate"]
}

public enum PocketDeckIcon: Codable, Hashable, Sendable {
    /// An SF Symbol name.
    case symbol(String)
    /// The app's own icon, from `PocketDeck.icons`.
    case app(String)
    case emoji(String)
    /// A picture by name, from the deck's picture boxes (`PocketDeckPictures`).
    case picture(String)
}

/// One Soundboard sound: a file in Zenith's own sound folder on the Mac.
public struct PocketDeckSound: Codable, Hashable, Sendable {
    /// The file's name in that folder; nothing outside it plays.
    public var file: String
    /// 0…1.
    public var volume: Double
    /// Seconds, as Zenith read it, for the key's progress.
    public var duration: Double?
    public init(file: String, volume: Double = 1, duration: Double? = nil) {
        self.file = file; self.volume = volume; self.duration = duration
    }
}

/// What the Mac's soundboard is doing, in `PocketMacState.soundboard`.
public struct PocketSoundboardState: Codable, Hashable, Sendable {
    public struct Playing: Codable, Hashable, Sendable {
        public var key: String
        public var startedAt: Date
        public var duration: Double
        public init(key: String, startedAt: Date, duration: Double) {
            self.key = key; self.startedAt = startedAt; self.duration = duration
        }
    }
    /// Sounds go into the microphone (BlackHole is the Mac's input now).
    public var onMic: Bool
    /// The microphone mixed in with them, by name.
    public var micName: String?
    /// Why the sounds aren't on the microphone, when they aren't while open.
    public var problem: String?
    public var playing: [Playing]
    public init(onMic: Bool, micName: String? = nil, problem: String? = nil, playing: [Playing] = []) {
        self.onMic = onMic; self.micName = micName; self.problem = problem; self.playing = playing
    }
}

/// What a key does. The phone only shows these; the Mac does them.
public enum PocketDeckAction: Codable, Hashable, Sendable {
    /// What Remote's buttons do: media, volume, brightness, Mission Control,
    /// locking, an app, a shortcut, a window placed.
    case remote(PocketRemoteAction)
    /// A link, or an app's own scheme (figma://, vscode://).
    case openURL(String)
    /// A file or folder on the Mac, opened as a double click would.
    case openFile(path: String)
    /// Typed into the front app, as the keyboard would.
    case typeText(String)
    /// Put on the Mac's clipboard.
    case copyText(String)
    /// One of the person's macOS Shortcuts, by name.
    case runShortcut(name: String)
    /// Keep-awake on or off.
    case keepAwake
    /// The microphone muted or not.
    case muteMic
    /// Zenith's timer: started for `minutes`, or stopped when one runs.
    case timer(minutes: Int)
    /// One of the Zenith settings the phone may switch, flipped.
    case setting(id: String)
    /// A Zenith workspace opened.
    case workspace(id: String)
    /// On the phone: opens Pocket's Claude tab. Shows how Claude Code is doing.
    case claude
    /// On the phone: a page of its own keys.
    case folder([PocketDeckKey])
    /// Soundboard: a sound played on the Mac, and into the microphone while
    /// its folder is open on the phone. Pressed while it plays, it stops.
    case soundboard(PocketDeckSound)
    /// Soundboard: every sound stops.
    case stopSounds
    /// Multi-action: these, in order (no folders, sounds or other lists inside).
    case multi([PocketDeckAction])
    /// Inside a multi-action: a wait before the next step.
    case pause(milliseconds: Int)
    /// A dial: turned left or right on the phone, a step at a time.
    case dial(PocketDeckDial)
    /// A key from a newer Zenith this build doesn't know.
    case unsupported

    /// Done on the phone, not sent to the Mac.
    public var isOnPhone: Bool {
        switch self {
        case .claude, .folder, .unsupported: true
        default: false
        }
    }
}

/// How a key was pressed on the phone.
public enum PocketDeckGesture: String, Codable, Hashable, Sendable {
    case tap, hold, doubleTap
}

/// What a dial turns. A string, so one a newer Mac adds still reads.
public enum PocketDeckDial: String, Codable, Hashable, Sendable, CaseIterable {
    /// The Mac's volume.
    case volume
    /// The display's brightness.
    case brightness
    /// ⌘- and ⌘= in the front app.
    case zoom
    /// ← and → in the front app (a timeline, slides, a photo).
    case arrows
    /// The front app's tabs (⌃⇧⇥ and ⌃⇥).
    case tabs
    /// Undo and redo (⌘Z and ⇧⌘Z).
    case history

    /// Steps one turn may send at most.
    public static let maxSteps = 12
    /// The longest pause in a multi-action, in milliseconds.
    public static let maxPause = 5000
}

extension PocketDeckAction {
    /// Steps one multi-action holds.
    public static let maxSteps = 12

    /// May be a step of a multi-action.
    public var isStep: Bool {
        switch self {
        case .folder, .multi, .soundboard, .stopSounds, .claude, .dial, .unsupported: false
        default: true
        }
    }
}

// MARK: Pages

/// How the deck is held: upright, or on its side for a desk.
public enum PocketDeckLayout: String, Codable, Hashable, Sendable, CaseIterable {
    case upright, side

    /// A soundboard upright: small pads, four across.
    case pads

    public var columns: Int {
        switch self {
        case .upright: 3
        case .side: 5
        case .pads: 4
        }
    }
    public var rows: Int {
        switch self {
        case .upright: 4
        case .side: 3
        case .pads: 5
        }
    }
    public var perPage: Int { columns * rows }
}

/// One place on a page.
public enum PocketDeckSlot: Hashable, Sendable, Identifiable {
    case key(PocketDeckKey)
    /// The way out of a folder, first on each of its pages.
    case back

    public var id: String {
        switch self {
        case .key(let key): key.id
        case .back: "back"
        }
    }
}

public enum PocketDeckPaging {
    /// `keys` cut into pages of `layout`; in a folder each page starts with
    /// Back. Always one page at least, so an empty deck still has a grid.
    public static func pages(_ keys: [PocketDeckKey], layout: PocketDeckLayout, inFolder: Bool = false) -> [[PocketDeckSlot]] {
        let room = layout.perPage - (inFolder ? 1 : 0)
        guard !keys.isEmpty else { return [inFolder ? [.back] : []] }
        return stride(from: 0, to: keys.count, by: room).map { start in
            let page = keys[start..<min(start + room, keys.count)].map(PocketDeckSlot.key)
            return inFolder ? [.back] + page : page
        }
    }

    /// The page holding the key `id`, to keep it in view when the layout turns.
    public static func page(of id: String, in keys: [PocketDeckKey], layout: PocketDeckLayout, inFolder: Bool = false) -> Int {
        guard let index = keys.firstIndex(where: { $0.id == id }) else { return 0 }
        return index / (layout.perPage - (inFolder ? 1 : 0))
    }
}

// MARK: Live faces

/// What a key shows right now: its own title, or what the Mac says (the
/// song playing, the mic muted, the timer's minutes left).
public struct PocketDeckFace: Hashable, Sendable {
    public var title: String
    /// A short second line.
    public var detail: String?
    /// A symbol that says the state (play or pause), in place of the key's own.
    public var symbol: String?
    /// For a toggle: on or off. nil for keys that aren't one.
    public var on: Bool?
    /// 0…1 when the key fills (the song).
    public var progress: Double?
    /// The key wants a look (mic muted, Claude waiting).
    public var alert: Bool

    public init(title: String, detail: String? = nil, symbol: String? = nil, on: Bool? = nil,
                progress: Double? = nil, alert: Bool = false) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.on = on
        self.progress = progress; self.alert = alert
    }
}

public enum PocketDeckPresentation {
    public static func face(_ key: PocketDeckKey, state: PocketMacState?, now: Date) -> PocketDeckFace {
        let own = key.title
        func titled(_ fallback: String) -> String { own.isEmpty ? fallback : own }
        switch key.action {
        case .remote(.playPause):
            guard let song = state?.nowPlaying else { return PocketDeckFace(title: titled("Play"), detail: "nothing playing") }
            var progress: Double?
            if let elapsed = song.elapsed, let duration = song.duration, duration > 0 {
                progress = min(1, max(0, elapsed / duration))
            }
            return PocketDeckFace(title: song.title, detail: song.artist.isEmpty ? nil : song.artist,
                                  symbol: song.playing ? "pause.fill" : "play.fill", on: song.playing, progress: progress)
        case .remote(.volumeUp), .remote(.volumeDown):
            guard let sound = state?.sound else { return PocketDeckFace(title: titled("Volume")) }
            return PocketDeckFace(title: titled("Volume"), detail: sound.muted ? "muted" : "\(sound.volume)%")
        case .remote(.mute):
            guard let sound = state?.sound else { return PocketDeckFace(title: titled("Mute")) }
            return PocketDeckFace(title: titled("Mute"), detail: sound.muted ? "muted" : "\(sound.volume)%",
                                  symbol: sound.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", on: sound.muted)
        case .muteMic:
            guard let muted = state?.sound?.micMuted else { return PocketDeckFace(title: titled("Mic")) }
            return PocketDeckFace(title: muted ? "Mic off" : "Mic on", detail: muted ? "muted" : "live",
                                  symbol: muted ? "mic.slash.fill" : "mic.fill", on: muted, alert: muted)
        case .keepAwake:
            guard let until = state?.awakeUntil else { return PocketDeckFace(title: titled("Awake"), detail: "off", on: false) }
            return PocketDeckFace(title: titled("Awake"), detail: awakeLine(until, now: now), on: true)
        case .timer(let minutes):
            if let timer = state?.tools?.timer, let left = timerLeft(timer, now: now) {
                return PocketDeckFace(title: clock(left), detail: timer.paused ? "paused" : (timer.label.isEmpty ? "left" : timer.label),
                                      symbol: timer.paused ? "pause.circle.fill" : "timer", on: true)
            }
            return PocketDeckFace(title: titled("Timer"), detail: "\(minutes) min", on: false)
        case .setting(let id):
            guard let toggle = state?.settings?.toggles.first(where: { $0.id == id }) else {
                return PocketDeckFace(title: titled(id), detail: state?.settings == nil ? "off on the Mac" : nil)
            }
            return PocketDeckFace(title: titled(toggle.title), detail: toggle.on ? "on" : "off", on: toggle.on)
        case .workspace(let id):
            let name = state?.tools?.workspaces.first(where: { $0.id == id })?.name
            return PocketDeckFace(title: titled(name ?? "Workspace"), detail: name == nil && state != nil ? "not on the Mac" : nil)
        case .claude:
            return claude(own, state: state)
        case .openURL(let link):
            guard let port = localPort(link) else { return PocketDeckFace(title: own) }
            guard let servers = state?.tools?.devServers else { return PocketDeckFace(title: titled(":\(port)")) }
            let up = servers.contains { $0.port == port }
            return PocketDeckFace(title: titled(":\(port)"), detail: up ? "up" : "down", on: up)
        case .folder(let inside):
            return PocketDeckFace(title: titled("Folder"), detail: inside.count == 1 ? "1 key" : "\(inside.count) keys")
        case .soundboard(let sound):
            if let playing = state?.soundboard?.playing.first(where: { $0.key == key.id }) {
                let progress = playing.duration > 0 ? min(1, max(0, now.timeIntervalSince(playing.startedAt) / playing.duration)) : nil
                return PocketDeckFace(title: own, detail: "playing", symbol: "stop.fill", on: true, progress: progress)
            }
            return PocketDeckFace(title: own, detail: sound.duration.map { String(format: "%.1fs", $0) })
        case .stopSounds:
            let count = state?.soundboard?.playing.count ?? 0
            return PocketDeckFace(title: titled("Stop all"), detail: count > 0 ? "\(count) playing" : nil, alert: count > 0)
        case .unsupported:
            return PocketDeckFace(title: own, detail: "update Pocket")
        case .multi(let steps):
            let count = steps.filter { if case .pause = $0 { false } else { true } }.count
            return PocketDeckFace(title: titled("Steps"), detail: count == 1 ? "1 step" : "\(count) steps")
        case .dial(let dial):
            return dialFace(dial, own: own, state: state)
        default:
            return PocketDeckFace(title: own)
        }
    }

    /// A dial's name, and the level it turns when the Mac says it.
    private static func dialFace(_ dial: PocketDeckDial, own: String, state: PocketMacState?) -> PocketDeckFace {
        func titled(_ fallback: String) -> String { own.isEmpty ? fallback : own }
        switch dial {
        case .volume:
            let detail = state?.sound.map { $0.muted ? "muted" : "\($0.volume)%" }
            return PocketDeckFace(title: titled("Volume"), detail: detail, symbol: "speaker.wave.2.fill",
                                  progress: state?.sound.map { Double($0.volume) / 100 })
        case .brightness: return PocketDeckFace(title: titled("Brightness"), symbol: "sun.max.fill")
        case .zoom: return PocketDeckFace(title: titled("Zoom"), symbol: "plus.magnifyingglass")
        case .arrows: return PocketDeckFace(title: titled("Scrub"), symbol: "arrow.left.and.right")
        case .tabs: return PocketDeckFace(title: titled("Tabs"), symbol: "square.on.square")
        case .history: return PocketDeckFace(title: titled("Undo"), symbol: "arrow.uturn.backward")
        }
    }

    /// The small marks a key wears for what else it does: held, tapped twice.
    public static func logicMarks(_ key: PocketDeckKey) -> [String] {
        [key.hold.map { _ in "hand.tap.fill" }, key.doubleTap.map { _ in "2.circle.fill" }].compactMap { $0 }
    }

    private static func claude(_ own: String, state: PocketMacState?) -> PocketDeckFace {
        let title = own.isEmpty ? "Claude" : own
        guard let state else { return PocketDeckFace(title: title) }
        if !state.questions.isEmpty {
            let count = state.questions.count
            return PocketDeckFace(title: title, detail: count == 1 ? "1 question" : "\(count) questions", alert: true)
        }
        if state.sessions.contains(where: { $0.status == .running }) {
            return PocketDeckFace(title: title, detail: "working", on: true)
        }
        if state.sessions.contains(where: { $0.status == .waiting }) {
            return PocketDeckFace(title: title, detail: "waiting on you", alert: true)
        }
        return PocketDeckFace(title: title, detail: "idle", on: false)
    }

    /// The port of a link to this Mac (localhost, 127.0.0.1), for a dev server's key.
    public static func localPort(_ link: String) -> Int? {
        guard let url = URL(string: link), let host = url.host?.lowercased(),
              ["localhost", "127.0.0.1", "0.0.0.0", "[::1]", "::1"].contains(host), let port = url.port else { return nil }
        return port
    }

    static func timerLeft(_ timer: PocketTools.Timer, now: Date) -> TimeInterval? {
        if timer.paused { return timer.remaining }
        if let ends = timer.endsAt { return max(0, ends.timeIntervalSince(now)) }
        return timer.remaining
    }

    /// 12:40, or 1:05:00 past the hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    static func awakeLine(_ until: Date, now: Date) -> String {
        guard until != .distantFuture, until.timeIntervalSince(now) < 365 * 86_400 else { return "until off" }
        let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes)m left" }
        return minutes % 60 == 0 ? "\(minutes / 60)h left" : "\(minutes / 60)h \(minutes % 60)m left"
    }
}

// MARK: Keycaps

extension PocketDeckPresentation {
    /// ⌃⌥⇧⌘ then the key, as macOS menus write a shortcut.
    public static func shortcut(_ press: PocketRemoteKeyPress) -> String {
        var text = ""
        if press.modifiers.contains(.control) { text += "⌃" }
        if press.modifiers.contains(.option) { text += "⌥" }
        if press.modifiers.contains(.shift) { text += "⇧" }
        if press.modifiers.contains(.command) { text += "⌘" }
        return text + keyName(press.key)
    }

    public static func keyName(_ key: PocketRemoteKey) -> String {
        switch key {
        case .return: "↩"
        case .tab: "⇥"
        case .space: "Space"
        case .delete: "⌫"
        case .forwardDelete: "⌦"
        case .escape: "⎋"
        case .up: "↑"
        case .down: "↓"
        case .left: "←"
        case .right: "→"
        case .home: "↖"
        case .end: "↘"
        case .pageUp: "⇞"
        case .pageDown: "⇟"
        case .function(let number): "F\(number)"
        case .character(let character): character.uppercased()
        }
    }

    /// The keycap a shortcut key wears; nil for every other key.
    public static func keycap(_ action: PocketDeckAction) -> String? {
        guard case .remote(.shortcut(let press)) = action else { return nil }
        return shortcut(press)
    }
}

// MARK: The page's sentence

extension PocketDeckPresentation {
    /// Deck's hero: how many keys are ready, or why there are none.
    /// `deckOn` is the Mac's word (a hash in its state); `keys` what this
    /// phone holds, nil before the first copy arrived.
    public static func sentence(keys: Int?, deckOn: Bool, heard: Bool, locked: Bool) -> PocketSentence {
        guard heard else {
            return PocketSentence(lead: "Your keys show once ", value: "your Mac", after: " answers.",
                                  rest: "They're made in Zenith and kept there.", tone: .quiet)
        }
        guard deckOn else {
            return PocketSentence(lead: "Deck is ", value: "off", after: " on your Mac.",
                                  rest: "Turn it on in Zenith, under Settings, iPhone & Watch.", tone: .quiet)
        }
        guard let keys else {
            return PocketSentence(lead: "Your keys are ", value: "on their way", after: ".",
                                  rest: "A moment, while the Mac's copy comes down.", tone: .info)
        }
        guard keys > 0 else {
            return PocketSentence(lead: "Your deck is ", value: "empty", after: ".",
                                  rest: "Add keys in Zenith: Settings, iPhone & Watch, Deck.", tone: .quiet)
        }
        let count = keys == 1 ? "1 key" : "\(keys) keys"
        if locked {
            return PocketSentence(lead: "", value: count, after: ", most of them waiting.",
                                  rest: "Your Mac is locked: sound, the mic, staying awake and the timer still work.",
                                  tone: .attention)
        }
        return PocketSentence(lead: "", value: count, after: " ready for your Mac.",
                              rest: "Turn the phone on its side for the whole deck at once.", tone: .good)
    }

    /// Keys that do something, folders not counted.
    public static func keyCount(_ deck: PocketDeck) -> Int {
        deck.allKeys.filter { if case .folder = $0.action { false } else { true } }.count
    }
}
