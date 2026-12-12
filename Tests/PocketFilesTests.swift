// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import UniformTypeIdentifiers

/// Zenith fork: Pocket Files on the Mac side. The preferences and their
/// defaults, which paths are accepted, how a folder is sorted and paged,
/// which recent files are personal, the Spotlight pattern and the words.
enum PocketFilesTests {
    static func run(_ suite: TestSuite) {
        preferences(suite)
        paths(suite)
        listing(suite)
        searching(suite)
        words(suite)
    }

    private static func preferences(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.pocket-files"
        guard let defaults = UserDefaults(suiteName: domain) else { return suite.expect(false, "test defaults") }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        let home = "/Users/faiz"
        suite.expect(!PocketFilesSettings.isEnabled(in: defaults) && !PocketFilesSettings.showsHidden(in: defaults),
                     "off until turned on, hidden files hidden")
        suite.expect(PocketFilesSettings.favorites(home: home, in: defaults)
                        == ["/Users/faiz/Desktop", "/Users/faiz/Documents", "/Users/faiz/Downloads"],
                     "Desktop, Documents and Downloads are the first favorites")
        suite.expect(PocketFilesSettings.inbox(home: home, in: defaults) == "/Users/faiz/Downloads/Pocket",
                     "files from the phone land in Downloads/Pocket, beside Send to Mac's")
        PocketFilesSettings.setFavorite("/Users/faiz/Code/", on: true, home: home, in: defaults)
        PocketFilesSettings.setFavorite("/Users/faiz/Desktop", on: false, home: home, in: defaults)
        PocketFilesSettings.setFavorite("/Users/faiz/Code", on: true, home: home, in: defaults)
        suite.expect(PocketFilesSettings.favorites(home: home, in: defaults)
                        == ["/Users/faiz/Documents", "/Users/faiz/Downloads", "/Users/faiz/Code"],
                     "pinning adds once at the end, unpinning removes")
        PocketFilesSettings.setFavorite("relative/path", on: true, home: home, in: defaults)
        suite.expect(PocketFilesSettings.favorites(home: home, in: defaults).count == 3, "a relative path is never pinned")
        defaults.set("/Volumes/Data/Inbox", forKey: PocketFilesDefaults.inbox)
        suite.expect(PocketFilesSettings.inbox(home: home, in: defaults) == "/Volumes/Data/Inbox", "a chosen inbox is kept")
        suite.expect(PocketFilesDefaults.backupKeys.isSubset(of: SettingsBackupSupport.exportKeys()),
                     "every preference goes into the settings backup")
    }

    private static func paths(_ suite: TestSuite) {
        suite.expect(PocketFilesRules.normalized("/Users/faiz/../faiz/./Desktop/") == "/Users/faiz/Desktop"
                        && PocketFilesRules.normalized("Desktop") == nil && PocketFilesRules.normalized("~/Desktop") == nil
                        && PocketFilesRules.normalized("") == nil && PocketFilesRules.normalized("/a\0b") == nil,
                     "only absolute paths, standardized")
        suite.expect(PocketFilesRules.parent(of: "/Users/faiz") == "/Users" && PocketFilesRules.parent(of: "/Users") == "/"
                        && PocketFilesRules.parent(of: "/") == nil,
                     "a folder's parent, up to the disk")
        suite.expect(PocketFilesRules.displayName("/", volume: "Data") == "Data"
                        && PocketFilesRules.displayName("/Users/faiz/Desktop") == "Desktop", "folders read by their names")
        suite.expect(PocketFilesText.abbreviated("/Users/faiz/Downloads/Pocket", home: "/Users/faiz") == "~/Downloads/Pocket"
                        && PocketFilesText.abbreviated("/Users/faizal", home: "/Users/faiz") == "/Users/faizal"
                        && PocketFilesText.abbreviated("/Users/faiz", home: "/Users/faiz") == "~",
                     "paths under home read with ~")
    }

    private static func listing(_ suite: TestSuite) {
        let entries = [PocketFileEntry(path: "/a/file10.txt", name: "file10.txt", folder: false),
                       PocketFileEntry(path: "/a/Zeta", name: "Zeta", folder: true),
                       PocketFileEntry(path: "/a/file9.txt", name: "file9.txt", folder: false),
                       PocketFileEntry(path: "/a/alpha", name: "alpha", folder: true)]
        suite.expect(PocketFilesRules.sorted(entries).map(\.name) == ["alpha", "Zeta", "file9.txt", "file10.txt"],
                     "folders first, then names as Finder sorts them")
        let many = (0..<450).map { PocketFileEntry(path: "/f/\($0)", name: "\($0)", folder: false) }
        suite.expect(PocketFilesRules.page(many, 0).count == 200 && PocketFilesRules.page(many, 2).count == 50
                        && PocketFilesRules.page(many, 3).isEmpty && PocketFilesRules.page(many, -1).count == 200,
                     "a folder is paged 200 at a time")
        suite.expect(PocketFilesRules.previewable(.jpeg) && PocketFilesRules.previewable(.pdf)
                        && PocketFilesRules.previewable(.mpeg4Movie) && !PocketFilesRules.previewable(.plainText)
                        && !PocketFilesRules.previewable(nil),
                     "previews for pictures, films and documents")
        suite.expect(PocketFilesRules.zipName("Project") == "Project.zip", "a folder travels zipped")
    }

    private static func searching(_ suite: TestSuite) {
        let home = "/Users/faiz"
        suite.expect(PocketFilesRules.isPersonal("/Users/faiz/Desktop/a.pdf", home: home)
                        && !PocketFilesRules.isPersonal("/Users/faiz/Library/Caches/x.db", home: home)
                        && !PocketFilesRules.isPersonal("/Users/faiz/.ssh/config", home: home)
                        && !PocketFilesRules.isPersonal("/Users/faiz/code/.git/HEAD", home: home),
                     "recents leave out Library and hidden folders")
        suite.expect(PocketFilesRules.namePattern("  report ") == "*report*" && PocketFilesRules.namePattern("a*b?") == "*a\\*b\\?*"
                        && PocketFilesRules.namePattern("   ") == nil
                        && (PocketFilesRules.namePattern(String(repeating: "x", count: 300))?.count ?? 0) == 82,
                     "a search is a literal name pattern, kept short")
    }

    private static func words(_ suite: TestSuite) {
        let lines = [PocketFilesText.off, PocketFilesText.notFound, PocketFilesText.unreadable, PocketFilesText.tooBig,
                     PocketFilesText.interrupted, PocketFilesText.couldNotSave]
        suite.expect(lines.allSatisfy { !$0.isEmpty && $0.hasSuffix(".") }, "every line the phone shows is a sentence")
        suite.expect(PocketFilesText.savedTitle("a.pdf") == "a.pdf from iPhone"
                        && PocketFilesText.savedSubtitle("/Users/f/Downloads/Pocket", home: "/Users/f") == "Saved in ~/Downloads/Pocket",
                     "the island says what came in and where")
        suite.expect(SettingsSectionAnchor.zenithPocketFiles.page == .pocket, "the section lands on iPhone & Watch")
        suite.expect(PocketFilesSearch.aliases.contains("berkas") && PocketFilesSearch.aliases.contains("files"),
                     "search finds it in English and Indonesian")
    }
}
