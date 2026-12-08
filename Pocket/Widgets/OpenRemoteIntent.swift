// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppIntents
import Foundation
import PocketKit

/// Opens Pocket on its Remote tab, from a control or the Lock Screen: the
/// tab's link (`zenith-pocket://remote`), which the app routes as it routes
/// a widget's tap (`PocketModel.Tab(route:)`). Built into the app as well as
/// the widgets, as a control that opens its app wants.
struct OpenRemoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Mac Remote"
    static let description = IntentDescription("Opens Pocket's Remote for your Mac.")

    static var url: URL { URL(string: PocketPairing.urlScheme + "://remote")! }

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(Self.url))
    }
}
