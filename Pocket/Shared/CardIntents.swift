// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import ActivityKit
import AppIntents
import PocketKit

/// The Live Activity's fixed part: which card, and whose turn it follows.
struct PocketCardAttributes: ActivityAttributes {
    typealias ContentState = PocketCard
    let kind: PocketCard.Kind
    var sessionID: String?
}

// The card's buttons. Both targets build them; iOS runs them in the app,
// also while it is closed.

/// "Follow on the lock screen", on the terminal and in the Claude tab.
struct FollowClaudeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Follow Claude on the Lock Screen"
    static let description = IntentDescription("Shows the turn Claude Code is on, with its buttons, on the Lock Screen.")

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        await PocketFollow.shared.followClaude()
        #endif
        return .result()
    }
}

enum CardButton: String {
    case stop, deny, checkAgain, pause, resume, endTimer
}

struct CardButtonIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Answer from the Lock Screen"
    static let isDiscoverable = false

    @Parameter(title: "Button") var button: String
    /// The session or question it is about.
    @Parameter(title: "About") var about: String

    init() {}
    init(_ button: CardButton, about: String = "") {
        self.button = button.rawValue
        self.about = about
    }

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        if let button = CardButton(rawValue: button) { await PocketFollow.shared.press(button, about: about) }
        #endif
        return .result()
    }
}

/// Lets Claude go on: Face ID first on a locked iPhone, since it makes the
/// Mac do something.
struct AllowClaudeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Allow Claude"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Question") var question: String

    init() {}
    init(_ question: String) { self.question = question }

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        await PocketFollow.shared.answer(question, allow: true)
        #endif
        return .result()
    }
}
