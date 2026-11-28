// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import OpenDirectory

// Zenith fork: how App Lock's shield checks it's you, as a Mac app of
// Apple's own does it, with no system prompt in the way:
// - Touch ID (or an Apple Watch) right on the shield: LocalAuthentication's
//   embedded view shows the fingerprint, and touching the sensor unlocks.
// - The Mac password typed on the shield, checked by Open Directory against
//   this user's account. It is held only while it is checked and never kept.
// - macOS's own prompt only when neither can be used here (no Touch ID and
//   the account can't be checked directly).

/// One round of Touch ID on the shield: a context and its embedded view.
/// A new round needs a new pair (a context evaluates once).
@MainActor
final class AppLockTouchIDRound {
    let view: NSView
    private let context: LAContext
    private var finished = false

    /// Touch ID, or Touch ID or a paired Watch where macOS has it.
    private static var policy: LAPolicy {
        if #available(macOS 15.0, *) { return .deviceOwnerAuthenticationWithBiometricsOrCompanion }
        return .deviceOwnerAuthenticationWithBiometrics
    }

    /// Whether this Mac can use Touch ID (or a Watch) now.
    static var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(policy, error: &error)
    }

    init() {
        context = LAContext()
        view = LAAuthenticationView(context: context, controlSize: .mini)
    }

    /// Starts waiting for a finger; `completion` runs once, on the main thread.
    func start(reason: String, completion: @escaping @MainActor (AppLockTouchID.Next) -> Void) {
        context.evaluatePolicy(Self.policy, localizedReason: reason) { passed, error in
            let code = (error as? LAError)?.code.rawValue ?? (error as NSError?)?.code
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !self.finished else { return }
                    self.finished = true
                    completion(AppLockTouchID.next(passed: passed, code: code))
                }
            }
        }
    }

    /// Ends the round without an answer (unlocked another way, or the shield went).
    func stop() {
        finished = true
        context.invalidate()
    }
}

/// The Mac password, checked against this user's account by Open Directory
/// off the main thread. Nothing is stored or logged.
enum AppLockPassword {
    enum Result: Equatable {
        case passed, wrong
        /// The account can't be checked here (a directory that isn't
        /// answering): macOS's own prompt takes over.
        case unavailable
    }

    static func check(_ password: String, completion: @escaping @MainActor (Result) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = verify(password)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    private static func verify(_ password: String) -> Result {
        let record: ODRecord
        do {
            let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
            record = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
        } catch {
            return .unavailable
        }
        do {
            try record.verifyPassword(password)
            return .passed
        } catch {
            return .wrong
        }
    }
}

/// macOS's own Touch ID or password prompt, for when the shield can't ask
/// itself. One at a time; answers on the main thread.
final class AppLockPrompt {
    enum Result { case passed, cancelled, failed }

    private var context: LAContext?

    func ask(reason: String, completion: @escaping (Result) -> Void) {
        cancel()
        let context = LAContext()
        self.context = context
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(.failed) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { passed, error in
            let code = (error as? LAError)?.code
            DispatchQueue.main.async {
                if passed { return completion(.passed) }
                switch code {
                case .userCancel, .appCancel, .systemCancel, .userFallback: completion(.cancelled)
                default: completion(.failed)
                }
            }
        }
    }

    /// Takes an open prompt down (the app quit, the person went elsewhere).
    func cancel() {
        context?.invalidate()
        context = nil
    }
}
