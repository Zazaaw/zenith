// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: LocalSend, the open protocol (v2) the LocalSend app speaks on
// Android, Windows, Linux and iOS, so this Mac swaps files with them on the
// same Wi-Fi: https://github.com/localsend/protocol. Everything here is pure
// and compiled into the tests: the settings, the protocol's messages, the
// devices, naming files that arrive, the PIN gate and the words a notice
// uses. LocalSendHTTP carries the messages, LocalSendReceiver and
// LocalSendSender run the transfers, LocalSendDiscovery finds the devices and
// LocalSendService ties them to the island and Settings.

// MARK: - Settings

enum LocalSendDefaults {
    static let enabled = "zenithLocalSendEnabled"       // Bool, default false (an Orbit feature)
    static let alias = "zenithLocalSendAlias"           // String, "" for the Mac's name
    static let pin = "zenithLocalSendPIN"               // String, "" for no PIN; never in backups
    static let saveFolder = "zenithLocalSendSaveFolder" // String path, "" for Downloads

    /// What the settings backup carries. The PIN stays on this Mac.
    static let backupKeys: Set<String> = [enabled, alias, saveFolder]

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: enabled) }

    /// The name other devices show: the one chosen, or the Mac's own.
    static func alias(in defaults: UserDefaults = .standard, computerName: String) -> String {
        LocalSendText.alias(defaults.string(forKey: alias) ?? "", computerName: computerName)
    }

    /// The PIN a sender must give, nil for none.
    static func pin(in defaults: UserDefaults = .standard) -> String? {
        LocalSendText.pin(defaults.string(forKey: pin) ?? "")
    }

    /// Where accepted files go: the chosen folder while it exists, else Downloads.
    static func saveFolder(in defaults: UserDefaults = .standard, downloads: URL,
                           exists: (URL) -> Bool = { url in
                               var isDirectory: ObjCBool = false
                               return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                                   && isDirectory.boolValue
                           }) -> URL {
        let path = (defaults.string(forKey: saveFolder) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return downloads }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        return exists(url) ? url : downloads
    }
}

/// Cleaning what a person types into Settings.
enum LocalSendText {
    static let maximumAliasLength = 40
    static let pinLength = 4...12

    static func alias(_ typed: String, computerName: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = trimmed.isEmpty ? computerName.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        let name = chosen.isEmpty ? "Mac" : chosen
        return String(name.prefix(maximumAliasLength))
    }

    /// A PIN in effect: trimmed, nil when empty.
    static func pin(_ typed: String) -> String? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Whether Settings may save `typed` as the PIN.
    static func isValidPIN(_ typed: String) -> Bool {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return pinLength.contains(trimmed.count) && !trimmed.contains(where: { $0.isWhitespace })
    }
}

// MARK: - Protocol

enum LocalSendProtocol {
    static let port: UInt16 = 53317
    static let multicastHost = "224.0.0.167"
    /// The protocol version Zenith speaks (major.minor).
    static let version = "2.1"
    static let apiBase = "/api/localsend/v2/"
    static let deviceModel = "Mac"

    enum Route: String, CaseIterable {
        case register, info, prepareUpload = "prepare-upload", upload, cancel

        var path: String { LocalSendProtocol.apiBase + rawValue }

        init?(path: String) {
            guard path.hasPrefix(LocalSendProtocol.apiBase) else { return nil }
            self.init(rawValue: String(path.dropFirst(LocalSendProtocol.apiBase.count)))
        }
    }

    /// Two versions speak to each other when their majors match.
    static func isCompatible(_ version: String?) -> Bool {
        guard let version, let major = version.split(separator: ".").first else { return true }
        return major == "2"
    }
}

/// "http" or "https", as the messages spell them.
enum LocalSendScheme: String, Codable, Equatable {
    case http, https
}

/// Device types are only for the glyph; unknown ones read as desktop, as
/// the official app does.
enum LocalSendDeviceType: String, CaseIterable, Equatable {
    case mobile, desktop, web, headless, server

    init(raw: String?) {
        self = raw.flatMap { LocalSendDeviceType(rawValue: $0.lowercased()) } ?? .desktop
    }

    /// The SF Symbol a device row shows; the model refines it where it says
    /// more (an iPad, a Mac, a PC).
    func symbol(model: String?) -> String {
        let model = (model ?? "").lowercased()
        switch self {
        case .mobile: return model.contains("ipad") || model.contains("tablet") ? "ipad" : "iphone"
        case .desktop:
            if model.contains("mac") || model.contains("apple") { return "laptopcomputer" }
            if model.contains("windows") || model.contains("linux") || model.contains("pc") { return "pc" }
            return "desktopcomputer"
        case .web: return "globe"
        case .headless: return "terminal"
        case .server: return "server.rack"
        }
    }
}

/// A device as the protocol describes it: in announcements, in /register
/// both ways, in /info and inside prepare-upload.
struct LocalSendDeviceInfo: Codable, Equatable {
    var alias: String
    var version: String?
    var deviceModel: String?
    var deviceType: String?
    var fingerprint: String?
    var port: Int?
    var scheme: LocalSendScheme?
    var download: Bool?
    /// Only in multicast messages: true asks everyone to answer.
    var announce: Bool?

    enum CodingKeys: String, CodingKey {
        case alias, version, deviceModel, deviceType, fingerprint, port, scheme = "protocol", download, announce
    }

    init(alias: String, version: String? = LocalSendProtocol.version, deviceModel: String? = nil,
         deviceType: String? = nil, fingerprint: String? = nil, port: Int? = nil, scheme: LocalSendScheme? = nil,
         download: Bool? = nil, announce: Bool? = nil) {
        self.alias = alias
        self.version = version
        self.deviceModel = deviceModel
        self.deviceType = deviceType
        self.fingerprint = fingerprint
        self.port = port
        self.scheme = scheme
        self.download = download
        self.announce = announce
    }

    /// Lenient: an unknown protocol word reads as nil, a missing alias as
    /// empty (rejected later), numbers given as strings still count.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        alias = (try? container.decodeIfPresent(String.self, forKey: .alias)) ?? ""
        version = try? container.decodeIfPresent(String.self, forKey: .version)
        deviceModel = try? container.decodeIfPresent(String.self, forKey: .deviceModel)
        deviceType = try? container.decodeIfPresent(String.self, forKey: .deviceType)
        fingerprint = try? container.decodeIfPresent(String.self, forKey: .fingerprint)
        if let number = try? container.decodeIfPresent(Int.self, forKey: .port) {
            port = number
        } else if let text = try? container.decodeIfPresent(String.self, forKey: .port) {
            port = Int(text)
        }
        let schemeText: String? = try? container.decodeIfPresent(String.self, forKey: .scheme)
        scheme = schemeText.flatMap { LocalSendScheme(rawValue: $0.lowercased()) }
        download = try? container.decodeIfPresent(Bool.self, forKey: .download)
        announce = try? container.decodeIfPresent(Bool.self, forKey: .announce)
    }

    var type: LocalSendDeviceType { LocalSendDeviceType(raw: deviceType) }

    /// Sound enough to list or to ask about: a name, at most 100 characters.
    var isValid: Bool {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 100 && LocalSendProtocol.isCompatible(version)
    }
}

/// One file in prepare-upload.
struct LocalSendFileInfo: Codable, Equatable {
    struct Metadata: Codable, Equatable {
        var modified: String?
        var accessed: String?
    }

    var id: String
    var fileName: String
    var size: Int64
    var fileType: String
    var sha256: String?
    var preview: String?
    var metadata: Metadata?

    init(id: String, fileName: String, size: Int64, fileType: String, sha256: String? = nil, preview: String? = nil,
         metadata: Metadata? = nil) {
        self.id = id
        self.fileName = fileName
        self.size = size
        self.fileType = fileType
        self.sha256 = sha256
        self.preview = preview
        self.metadata = metadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fileName = try container.decode(String.self, forKey: .fileName)
        if let number = try? container.decode(Int64.self, forKey: .size) {
            size = number
        } else {
            size = Int64(try container.decode(Double.self, forKey: .size))
        }
        fileType = (try? container.decodeIfPresent(String.self, forKey: .fileType)) ?? "application/octet-stream"
        sha256 = try? container.decodeIfPresent(String.self, forKey: .sha256)
        preview = try? container.decodeIfPresent(String.self, forKey: .preview)
        metadata = try? container.decodeIfPresent(Metadata.self, forKey: .metadata)
    }
}

struct LocalSendPrepareUpload: Codable, Equatable {
    var info: LocalSendDeviceInfo
    var files: [String: LocalSendFileInfo]
}

struct LocalSendPrepareUploadReply: Codable, Equatable {
    var sessionId: String
    var files: [String: String]
}

/// Encoding and decoding the messages, compact and with stable key order.
enum LocalSendMessages {
    /// The most a JSON request may carry (previews are inline thumbnails).
    static let maximumJSONBytes = 8 * 1024 * 1024
    /// The most files one request may offer.
    static let maximumFiles = 10_000

    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data("{}".utf8)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard data.count <= maximumJSONBytes else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// A prepare-upload worth asking about: a sound sender, one file or
    /// more (ids matching their keys), sane sizes and names.
    static func validated(_ request: LocalSendPrepareUpload) -> LocalSendPrepareUpload? {
        guard request.info.isValid, !request.files.isEmpty, request.files.count <= maximumFiles else { return nil }
        for (key, file) in request.files {
            guard key == file.id, !file.id.isEmpty, file.size >= 0,
                  !LocalSendNaming.components(of: file.fileName).isEmpty else { return nil }
        }
        return request
    }
}

// MARK: - Devices

/// A device seen on the network, ready to send to.
struct LocalSendDevice: Identifiable, Equatable {
    let fingerprint: String
    var alias: String
    var deviceModel: String?
    var type: LocalSendDeviceType
    var host: String
    var port: Int
    var scheme: LocalSendScheme
    var lastSeen: Date

    var id: String { fingerprint }
    var symbol: String { type.symbol(model: deviceModel) }

    /// A device from a message and where it came from; nil without a
    /// fingerprint to know it by, or for this Mac itself.
    static func from(_ info: LocalSendDeviceInfo, host: String, own fingerprint: String,
                     defaultPort: Int = Int(LocalSendProtocol.port), now: Date = Date()) -> LocalSendDevice? {
        guard info.isValid, let print = info.fingerprint?.trimmingCharacters(in: .whitespaces), !print.isEmpty,
              !LocalSendFingerprint.matches(print, fingerprint), !host.isEmpty else { return nil }
        let port = info.port.flatMap { (1...65535).contains($0) ? $0 : nil } ?? defaultPort
        return LocalSendDevice(fingerprint: print, alias: info.alias.trimmingCharacters(in: .whitespacesAndNewlines),
                               deviceModel: info.deviceModel, type: info.type, host: host, port: port,
                               scheme: info.scheme ?? .https, lastSeen: now)
    }
}

/// The devices nearby, by fingerprint: a newer sighting replaces the older,
/// and one not seen for a while drops out.
struct LocalSendDeviceList: Equatable {
    /// How long a device stays listed without a word from it.
    static let lifetime: TimeInterval = 10 * 60

    private(set) var devices: [LocalSendDevice] = []

    @discardableResult
    mutating func update(_ device: LocalSendDevice) -> Bool {
        if let index = devices.firstIndex(where: { LocalSendFingerprint.matches($0.fingerprint, device.fingerprint) }) {
            let changed = devices[index].alias != device.alias || devices[index].host != device.host
                || devices[index].port != device.port || devices[index].scheme != device.scheme
            devices[index] = device
            return changed
        }
        devices.append(device)
        return true
    }

    mutating func prune(now: Date) {
        devices.removeAll { now.timeIntervalSince($0.lastSeen) > Self.lifetime }
    }

    mutating func removeAll() { devices.removeAll() }

    /// By name, then by address, so the list holds still while it refreshes.
    var sorted: [LocalSendDevice] {
        devices.sorted {
            let order = $0.alias.localizedCaseInsensitiveCompare($1.alias)
            return order == .orderedSame ? $0.host < $1.host : order == .orderedAscending
        }
    }
}

// MARK: - Files that arrive

enum LocalSendNaming {
    /// Extensions that read as one, so "backup.tar.gz" becomes "backup 2.tar.gz".
    private static let doubleExtensions = ["tar.gz", "tar.bz2", "tar.xz", "tar.zst"]
    static let maximumComponentLength = 255

    /// A sender's file name as safe path components under the save folder:
    /// folders the LocalSend app sends as "Folder/file.jpg" keep their
    /// shape, while "..", ".", empty parts, a leading slash, colons and
    /// control characters can never climb out or hide.
    static func components(of fileName: String) -> [String] {
        let unified = fileName.replacingOccurrences(of: "\\", with: "/")
        return unified.split(separator: "/", omittingEmptySubsequences: true).compactMap { part in
            var name = String(part).unicodeScalars
                .filter { !CharacterSet.controlCharacters.contains($0) }
                .map(String.init).joined()
                .replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.allSatisfy({ $0 == "." }) { return nil }
            if name.utf8.count > maximumComponentLength {
                let (stem, ext) = split(name)
                let room = max(1, maximumComponentLength - ext.utf8.count - 1)
                var shortened = ""
                for character in stem where (shortened + String(character)).utf8.count <= room {
                    shortened.append(character)
                }
                name = ext.isEmpty ? shortened : shortened + "." + ext
            }
            return name
        }
    }

    /// "name.ext" → ("name", "ext"); a leading dot is part of the name.
    static func split(_ name: String) -> (stem: String, ext: String) {
        let lower = name.lowercased()
        for double in doubleExtensions where lower.hasSuffix("." + double) && lower.count > double.count + 1 {
            let stem = String(name.dropLast(double.count + 1))
            return (stem, String(name.suffix(double.count)))
        }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ext = String(name[name.index(after: dot)...])
        guard !ext.isEmpty, !ext.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), ext)
    }

    /// `name`, or "name 2.ext", "name 3.ext"… for the first one free.
    static func unique(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        let (stem, ext) = split(name)
        var number = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            if !taken(candidate) || number > 9_999 { return candidate }
            number += 1
        }
    }
}

// MARK: - The PIN gate

/// Wrong PINs from one address lock it out for a while, so a PIN of a few
/// digits can't be guessed by trying them all.
struct LocalSendPinGate {
    static let attempts = 5
    static let lockout: TimeInterval = 60

    private var failures: [String: (count: Int, since: TimeInterval)] = [:]

    enum Verdict: Equatable { case allowed, required, wrong, locked }

    /// Checks `given` against `pin` for `host` at `now`.
    mutating func check(pin: String?, given: String?, host: String, now: TimeInterval) -> Verdict {
        guard let pin else { return .allowed }
        if let record = failures[host], record.count >= Self.attempts {
            if now - record.since < Self.lockout { return .locked }
            failures[host] = nil
        }
        guard let given, !given.isEmpty else { return .required }
        if given == pin {
            failures[host] = nil
            return .allowed
        }
        let record = failures[host]
        failures[host] = (count: (record?.count ?? 0) + 1, since: now)
        return failures[host]!.count >= Self.attempts ? .locked : .wrong
    }
}

// MARK: - Words

enum LocalSendFormat {
    /// A size in Finder's units (1000 per step): "830 bytes", "12 KB",
    /// "3.2 MB", "1.4 GB", whole numbers from 100 up.
    static func size(_ bytes: Int64) -> String {
        let bytes = max(0, bytes)
        if bytes < 1000 { return bytes == 1 ? "1 byte" : "\(bytes) bytes" }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1000
        var unit = 0
        while value >= 999.5 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if unit == 0 || value >= 99.95 { return "\(Int(value.rounded())) \(units[unit])" }
        let rounded = (value * 10).rounded() / 10
        // English in every language, as the rest of LocalSend's words.
        let text = rounded == rounded.rounded() ? "\(Int(rounded))"
            : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        return "\(text) \(units[unit])"
    }

    static func fill(_ template: String, _ values: [String: String]) -> String {
        values.reduce(template) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }

    /// The last component of a sent name: what the person recognises.
    static func displayName(_ fileName: String) -> String {
        LocalSendNaming.components(of: fileName).last ?? fileName
    }

    /// The island's question for an incoming transfer.
    static func request(sender: String, files: [LocalSendFileInfo],
                        text: ZenithLocalSendStrings) -> (title: String, subtitle: String) {
        let total = files.reduce(Int64(0)) { $0 + max(0, $1.size) }
        let sorted = files.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
        let first = sorted.first.map { displayName($0.fileName) } ?? ""
        if files.count == 1 {
            return (fill(text.requestOne, ["device": sender]), first + " · " + size(total))
        }
        let title = fill(text.requestMany, ["device": sender, "n": "\(files.count)"])
        let names = fill(text.andMore, ["file": first, "n": "\(files.count - 1)"])
        return (title, names + " · " + size(total))
    }

    /// The island's notice once a transfer came in.
    static func received(sender: String, saved: [String], expected: Int, folder: String,
                         text: ZenithLocalSendStrings) -> (title: String, subtitle: String) {
        let place = fill(text.inFolder, ["folder": folder])
        if saved.count == expected, expected > 0 {
            let title = saved.count == 1
                ? fill(text.receivedOne, ["file": saved[0], "device": sender])
                : fill(text.receivedMany, ["n": "\(saved.count)", "device": sender])
            return (title, place)
        }
        let title = fill(text.receiveStopped, ["device": sender])
        if saved.isEmpty { return (title, text.nothingSaved) }
        return (title, fill(text.partlySaved, ["n": "\(saved.count)", "total": "\(expected)"]) + " · " + place)
    }

    /// The island's notice when a send ends.
    static func sent(device: String, files: Int, firstName: String, bytes: Int64,
                     text: ZenithLocalSendStrings) -> (title: String, subtitle: String) {
        let title = files == 1 ? fill(text.sentOne, ["file": firstName, "device": device])
            : fill(text.sentMany, ["n": "\(files)", "device": device])
        return (title, size(bytes))
    }

    /// "1 file · 3.2 MB" or "3 files · 12.4 MB".
    static func summary(files: Int, bytes: Int64, text: ZenithLocalSendStrings) -> String {
        (files == 1 ? text.oneFile : fill(text.manyFiles, ["n": "\(files)"])) + " · " + size(bytes)
    }

    /// "3.2 MB of 12.4 MB".
    static func progress(sent: Int64, total: Int64, text: ZenithLocalSendStrings) -> String {
        fill(text.progressOf, ["sent": size(sent), "total": size(total)])
    }

    /// Whole percent, 0 to 100, for a ring or a spoken value.
    static func percent(sent: Int64, total: Int64) -> Int {
        guard total > 0 else { return sent > 0 ? 100 : 0 }
        return Int((Double(min(max(0, sent), total)) / Double(total) * 100).rounded(.down))
    }
}
