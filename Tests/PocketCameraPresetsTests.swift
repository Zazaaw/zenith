// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the Lightroom presets the Mac offers Pocket Camera, and
/// where its shots go.
enum PocketCameraPresetsTests {
    static func run(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-camera-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = PocketCameraPresets.presetFolder(home: home.path)
        let nested = settings.appendingPathComponent("Moody", isDirectory: true)
        try? FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try? Data("two".utf8).write(to: settings.appendingPathComponent("forest 2.0.xmp"))
        try? Data("one".utf8).write(to: settings.appendingPathComponent("forest 1.0.xmp"))
        try? Data("deep".utf8).write(to: nested.appendingPathComponent("Dusk.XMP"))
        try? Data("not".utf8).write(to: settings.appendingPathComponent("Index.dat"))
        try? Data(repeating: 1, count: PocketLookShelf.maxPresetBytes + 1).write(to: settings.appendingPathComponent("huge.xmp"))

        let shelf = PocketCameraPresets.shelf(home: home.path)
        suite.expect(shelf.presets.map(\.name) == ["Dusk.XMP", "forest 1.0.xmp", "forest 2.0.xmp"], "xmp files at any depth, by name, too large left out")
        suite.expect(shelf.presets.last?.data == Data("two".utf8), "as they are")
        suite.expect(shelf.shots == home.path + "/Pictures/Pocket Camera", "shots go to Pictures › Pocket Camera")
        var folder: ObjCBool = false
        suite.expect(FileManager.default.fileExists(atPath: shelf.shots, isDirectory: &folder) && folder.boolValue, "the shots folder is made")
        suite.expect(PocketCameraPresets.presets(in: home.appendingPathComponent("nowhere")).isEmpty, "no folder, no presets")
    }
}
