// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import UniformTypeIdentifiers

// Zenith fork: Pocket Files on the Mac side, the pure part: the preferences,
// what a path may be, how a folder is listed and paged, and the lines the
// phone shows. PocketFilesPart does the work.

enum PocketFilesDefaults {
    /// Off until turned on: reading the Mac's files from the phone is a decision to make on purpose.
    static let enabled = "zenithPocketFilesEnabled"       // Bool, default false
    static let favorites = "zenithPocketFilesFavorites"   // [String] folder paths; unset = Desktop, Documents, Downloads
    static let showHidden = "zenithPocketFilesShowHidden" // Bool, default false
    static let inbox = "zenithPocketFilesInbox"           // String folder path; unset = ~/Downloads/Pocket

    static let backupKeys: Set<String> = [enabled, favorites, showHidden, inbox]
}

enum PocketFilesSettings {
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: PocketFilesDefaults.enabled)
    }

    static func showsHidden(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: PocketFilesDefaults.showHidden)
    }

    static func defaultFavorites(home: String) -> [String] {
        ["Desktop", "Documents", "Downloads"].map { (home as NSString).appendingPathComponent($0) }
    }

    /// The pinned folders, in the order they were pinned.
    static func favorites(home: String = NSHomeDirectory(), in defaults: UserDefaults = .standard) -> [String] {
        guard let stored = defaults.array(forKey: PocketFilesDefaults.favorites) as? [String] else {
            return defaultFavorites(home: home)
        }
        var seen = Set<String>()
        return stored.compactMap(PocketFilesRules.normalized).filter { seen.insert($0).inserted }
    }

    static func setFavorite(_ path: String, on: Bool, home: String = NSHomeDirectory(),
                            in defaults: UserDefaults = .standard) {
        guard let path = PocketFilesRules.normalized(path) else { return }
        var list = favorites(home: home, in: defaults).filter { $0 != path }
        if on { list.append(path) }
        defaults.set(list, forKey: PocketFilesDefaults.favorites)
    }

    /// Where files from the phone land when no folder was chosen.
    static func inbox(home: String = NSHomeDirectory(), in defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: PocketFilesDefaults.inbox).flatMap(PocketFilesRules.normalized)
            ?? (home as NSString).appendingPathComponent("Downloads/Pocket")
    }
}

enum PocketFilesRules {
    /// An absolute, standardized path, or nil for anything else (relative,
    /// "~", empty, a NUL).
    static func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        let standard = (path as NSString).standardizingPath
        guard standard.hasPrefix("/") else { return nil }
        return standard
    }

    static func parent(of path: String) -> String? {
        guard path != "/" else { return nil }
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    /// The name to show for a folder: the disk's for "/".
    static func displayName(_ path: String, volume: String? = nil) -> String {
        path == "/" ? (volume ?? "Macintosh HD") : (path as NSString).lastPathComponent
    }

    /// Folders first, then by name as Finder sorts it (numbers in order).
    static func sorted(_ entries: [PocketFileEntry]) -> [PocketFileEntry] {
        entries.sorted { a, b in
            if a.folder != b.folder { return a.folder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    static func page(_ entries: [PocketFileEntry], _ page: Int) -> [PocketFileEntry] {
        let start = max(0, page) * PocketFiles.pageSize
        guard start < entries.count else { return [] }
        return Array(entries[start..<min(entries.count, start + PocketFiles.pageSize)])
    }

    /// Whether the Mac can draw a thumbnail worth sending.
    static func previewable(_ type: UTType?) -> Bool {
        guard let type else { return false }
        return [UTType.image, .movie, .pdf, .presentation, .spreadsheet].contains { type.conforms(to: $0) }
            || type.identifier == "com.apple.iwork.pages.sffpages" || type.identifier == "com.apple.iwork.keynote.sffkey"
    }

    /// A recent file worth listing: not inside a hidden folder or ~/Library.
    static func isPersonal(_ path: String, home: String) -> Bool {
        let library = (home as NSString).appendingPathComponent("Library") + "/"
        guard !path.hasPrefix(library) else { return false }
        return !path.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// Spotlight's name pattern for a search: the query's own `*` and `?`
    /// taken literally, and at most 80 characters.
    static func namePattern(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let escaped = String(trimmed.prefix(80)).replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?")
        return "*\(escaped)*"
    }

    /// The zip a folder (or a package such as an app) travels as.
    static func zipName(_ name: String) -> String { name + ".zip" }
}

/// What the phone reads when something can't be done. English, as the app is.
enum PocketFilesText {
    static let off = "Files is off on your Mac. Turn it on in Zenith → iPhone & Watch → Files."
    static let notFound = "That isn't on your Mac any more."
    static let notFolder = "That's not a folder."
    static let unreadable = "Your Mac won't let Zenith read that. Give Zenith Full Disk Access in System Settings."
    static let tooBig = "That's too big to send through Pocket (4 GB at most)."
    static let busy = "Your Mac is still sending another file. Try again in a moment."
    static let couldNotZip = "Your Mac couldn't pack that folder."
    static let badTransfer = "That file didn't arrive in a form your Mac can read."
    static let noFolder = "That folder isn't on your Mac any more, so nothing was saved."
    static let couldNotSave = "Your Mac couldn't save that file."
    static let interrupted = "The transfer stopped halfway. Try again."
    static let badSearch = "Type a name to look for."

    static func sentTitle(_ name: String) -> String { "\(name) sent to iPhone" }
    static func savedTitle(_ name: String) -> String { "\(name) from iPhone" }
    static func savedSubtitle(_ folder: String, home: String) -> String {
        "Saved in " + abbreviated(folder, home: home)
    }

    static func abbreviated(_ path: String, home: String) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// Settings → iPhone & Watch, Files. English, like the rest of Pocket's page.
struct ZenithPocketFilesStrings {
    let section = "Files"
    let footer = "Files travel sealed with your pairing key through your relay's Storage, in pieces the other side deletes as it reads them. The relay never sees what's in them."
    let enable = "Let iPhone browse your files"
    let enableCaption = "Pocket can list any folder, search with Spotlight, preview files and take or send them, both ways."
    let fullDiskAccess = "Without Full Disk Access, macOS asks on this Mac before Zenith opens Desktop, Documents or Downloads, and other apps’ folders stay closed."
    let fullDiskAccessTitle = "Full Disk Access"
    let openFullDiskAccess = "Open Privacy Settings"
    let favorites = "Favorite folders"
    let favoritesCaption = "On top of Pocket’s Files page. Pin more from the phone with a long press."
    let addFolder = "Add Folder…"
    let remove = "Remove"
    let inbox = "Save files from iPhone in"
    let inboxCaption = "When you send to your Mac without picking a folder."
    let choose = "Choose…"
    let show = "Show"
    let showHidden = "Show hidden files"
    let showHiddenCaption = "Files and folders whose names start with a dot, like .env or .ssh."
}

extension ZenithStrings {
    static func pocketFiles(_ language: AppLanguage) -> ZenithPocketFilesStrings { ZenithPocketFilesStrings() }
}

enum PocketFilesSearch {
    static let aliases = ["files", "file", "berkas", "folder", "kirim file", "ambil file", "file mac", "transfer",
                          "dokumen", "unduh dari mac"]
}
