// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreGraphics
import Foundation
import PocketKit

/// Throw: the hold that opens both notches, letting go, and the throw
/// itself, which sends the card's content as Send to Mac does.
extension PocketModel {
    var throwStage: ThrowStage { Self.stage }
    private static let stage = ThrowStage()

    /// A finger came down on the card. False (and a toast) when the Mac
    /// can't hear it, so nothing opens.
    @discardableResult
    func beginThrowHold(from frame: CGRect, finger: CGPoint? = nil) -> Bool {
        guard throwStage.payload != nil, !throwStage.isActive else { return false }
        guard PocketDemo.isOn || canControl() else {
            show(controlProblem() ?? PocketPresentation.unreachable, ok: false)
            return false
        }
        throwStage.hold(from: frame, finger: finger)
        sendQuietly(.throwHold(true))
        return true
    }

    /// The finger came off: charged enough, the card is thrown; sooner, it stays.
    func releaseThrowHold() {
        guard throwStage.isHolding else { return }
        if throwStage.isArmed(ThrowStage.now) {
            throwCard(from: throwStage.cardFrame)
        } else {
            cancelThrowHold()
        }
    }

    /// Let go before it charged (or the page went away): both holes close, the card stays.
    func cancelThrowHold() {
        guard throwStage.isHolding else { return }
        throwStage.letGo()
        sendQuietly(.throwHold(false))
    }

    /// Thrown: the card goes into the hole and its content goes
    /// to the Mac, where it comes out of the notch.
    func throwCard(from frame: CGRect) {
        guard throwStage.isHolding, let payload = throwStage.payload else { return }
        throwStage.fly(from: frame)
        switch payload {
        case .text(let text): sendText(text)
        case .link(let url): openOnMac(url)
        case .photo(_, let jpeg, let name): drop(jpeg, name: name, kind: .photo)
        case .file(let name, let data): drop(data, name: name, kind: .file)
        }
    }
}
