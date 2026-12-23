// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: what the Mac offers Pocket Camera. Lightroom (Classic and
/// the desktop app) and Camera Raw keep their presets as .xmp files in Camera
/// Raw's Settings folder; the phone gets those as they are (it reads them
/// itself). Shots from the phone go to Pictures › Pocket Camera.
enum PocketCameraPresets {
    static func presetFolder(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Adobe/CameraRaw/Settings", isDirectory: true)
    }

    static func shotsFolder(home: String = NSHomeDirectory()) -> String {
        (home as NSString).appendingPathComponent("Pictures/Pocket Camera")
    }

    /// The .xmp presets under `folder` (any depth), by name, the too-large
    /// left out, at most `PocketLookShelf.maxPresets`.
    static func presets(in folder: URL) -> [PocketLookFile] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [(URL, Int)] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "xmp" {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, let size = values?.fileSize, size <= PocketLookShelf.maxPresetBytes else { continue }
            found.append((url, size))
        }
        return found
            .sorted { $0.0.lastPathComponent.localizedStandardCompare($1.0.lastPathComponent) == .orderedAscending }
            .prefix(PocketLookShelf.maxPresets)
            .compactMap { url, _ in (try? Data(contentsOf: url)).map { PocketLookFile(name: url.lastPathComponent, data: $0) } }
    }

    /// Everything for the phone; makes the shots folder if it isn't there.
    static func shelf(home: String = NSHomeDirectory()) -> PocketLookShelf {
        let shots = shotsFolder(home: home)
        try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        return PocketLookShelf(presets: presets(in: presetFolder(home: home)), shots: shots)
    }
}
