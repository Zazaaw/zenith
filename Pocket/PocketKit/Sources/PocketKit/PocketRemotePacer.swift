// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Keeps one side's Remote presses over the relay under the Mac's limit:
/// ten commands in any minute, every device together, after which the Mac
/// refuses the rest of that minute. A Watch hears no refusal, so it counts
/// its own presses and stops a little short, leaving room for the refresh
/// it asks for on opening and a press from the iPhone. Light presses
/// (`PocketRemoteAction.isLight`: the crown's volume, media, slides) have
/// the Mac's roomier limit, so they're paced apart under `lightLimit`.
public struct PocketRemotePacer: Hashable, Sendable {
    public static let limit = 8
    /// Under the Mac's `pocketLightPressesPerMinute`, with room for the iPhone.
    public static let lightLimit = pocketLightPressesPerMinute - 30
    public static let window: TimeInterval = 60

    public let limit: Int
    public private(set) var sent: [Date] = []

    public init(limit: Int = PocketRemotePacer.limit) {
        self.limit = limit
    }

    /// Counts a press at `now` when it fits; false when it would pass the limit.
    public mutating func allow(at now: Date) -> Bool {
        sent.removeAll { now.timeIntervalSince($0) >= Self.window || $0 > now }
        guard sent.count < limit else { return false }
        sent.append(now)
        return true
    }

    /// Whole seconds until the next press fits; 0 when one fits now.
    public func wait(at now: Date) -> Int {
        let live = sent.filter { now.timeIntervalSince($0) < Self.window && $0 <= now }
        guard live.count >= limit, let oldest = live.min() else { return 0 }
        return max(1, Int((Self.window - now.timeIntervalSince(oldest)).rounded(.up)))
    }
}
