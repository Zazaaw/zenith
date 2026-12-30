// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import PocketKit

/// Where the share sheet leaves a page for the app to pick up.
enum LaterInbox {
    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.id.satuvisual.zenith.pocket")?.appending(path: "later", directoryHint: .isDirectory)
    }

    static func leave(_ item: PocketLater) -> Bool {
        guard let folder, let data = try? JSONEncoder().encode(item) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: folder.appending(path: item.id + ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    static func empty() -> [PocketLater] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            defer { try? FileManager.default.removeItem(at: file) }
            return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(PocketLater.self, from: $0) }
        }
        .sorted { $0.saved < $1.saved }
    }
}
