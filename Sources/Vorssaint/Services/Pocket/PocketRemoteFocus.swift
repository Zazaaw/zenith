// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import ApplicationServices

/// Zenith fork: which text field of the app in front has the focus, for
/// Pocket Remote's keyboard, which rises when a field is clicked from the
/// phone. Asked of Accessibility on its own queue (each question blocks for
/// at most a quarter second), only while the phone says it watches.
///
/// Chromium and Electron apps answer nothing until asked with
/// AXManualAccessibility; the reader turns that on for such an app while
/// the phone watches, and back off in `release()`.
final class PocketRemoteFocus: @unchecked Sendable { // queue only
    /// A focused text field: password or not, and the insertion point in
    /// global points (top left origin), when the app says.
    struct Found: Equatable {
        var secure: Bool
        var caret: CGRect?
    }

    private static let timeout: Float = 0.25
    private static let manualAttribute = "AXManualAccessibility" as CFString

    private let queue = DispatchQueue(label: "id.satuvisual.zenith.pocket.remote.focus", qos: .userInitiated)
    /// Apps this reader turned AXManualAccessibility on for.
    private var manual: Set<pid_t> = []
    private var chromium: [String: Bool] = [:]

    /// Asks, and answers on the reader's queue.
    func check(_ completion: @escaping @Sendable (Found?) -> Void) {
        queue.async { [self] in completion(focused()) }
    }

    /// The phone stopped watching: apps go back to how they were.
    func release() {
        queue.async { [self] in
            for pid in manual {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, Self.timeout)
                _ = AXUIElementSetAttributeValue(app, Self.manualAttribute, kCFBooleanFalse)
            }
            manual.removeAll()
        }
    }

    // MARK: On the queue

    private func focused() -> Found? {
        guard AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.timeout)
        if !manual.contains(pid), isChromium(front.bundleURL) {
            // Reports an error even where it takes effect; the next question tells.
            _ = AXUIElementSetAttributeValue(app, Self.manualAttribute, kCFBooleanTrue)
            manual.insert(pid)
        }
        guard let element = copyElement(app, kAXFocusedUIElementAttribute), !CFEqual(element, app) else { return nil }
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        let role = copyString(element, kAXRoleAttribute)
        let subrole = copyString(element, kAXSubroleAttribute)
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) != .success { settable = false }
        let selection = copyRange(element, kAXSelectedTextRangeAttribute)
        let enabled = (copyValue(element, kAXEnabledAttribute) as? Bool) ?? true
        guard PocketRemoteFocusRules.isText(role: role, valueSettable: settable.boolValue,
                                            hasSelection: selection != nil, enabled: enabled) else { return nil }
        return Found(secure: PocketRemoteFocusRules.isSecure(role: role, subrole: subrole),
                     caret: caret(of: element, selection: selection))
    }

    /// The insertion point: the bounds of the selection, else of the
    /// character beside it, else a one-line field's own frame.
    private func caret(of element: AXUIElement, selection: CFRange?) -> CGRect? {
        if let selection {
            var tries = [CFRange(location: selection.location, length: selection.length),
                         CFRange(location: selection.location, length: 1)]
            if selection.location > 0 { tries.append(CFRange(location: selection.location - 1, length: 1)) }
            for var range in tries {
                guard let parameter = AXValueCreate(.cfRange, &range),
                      let rect = copyRect(element, kAXBoundsForRangeParameterizedAttribute, parameter),
                      PocketRemoteFocusRules.isCaret(width: rect.width, height: rect.height) else { continue }
                // Past the character before: the caret sits on its right edge.
                if range.location < selection.location { return CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height) }
                return rect
            }
        }
        guard let position = copyPoint(element, kAXPositionAttribute), let size = copySize(element, kAXSizeAttribute),
              PocketRemoteFocusRules.fieldStandsInForCaret(height: size.height) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func isChromium(_ url: URL?) -> Bool {
        guard let url else { return false }
        if let known = chromium[url.path] { return known }
        let frameworks = (try? FileManager.default.contentsOfDirectory(
            atPath: url.appendingPathComponent("Contents/Frameworks").path)) ?? []
        let answer = PocketRemoteFocusRules.isChromium(frameworks: frameworks)
        chromium[url.path] = answer
        return answer
    }

    // MARK: Accessibility reading

    private func copyValue(_ element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef? = nil) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = parameter.map {
            AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, $0, &value)
        } ?? AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return result == .success ? value : nil
    }

    private func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = copyValue(element, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let raw = copyValue(element, attribute), CFGetTypeID(raw) == CFStringGetTypeID() else { return nil }
        return raw as? String
    }

    private func axValue(_ raw: CFTypeRef?) -> AXValue? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        return (raw as! AXValue)
    }

    private func copyRange(_ element: AXUIElement, _ attribute: String) -> CFRange? {
        var range = CFRange()
        guard let value = axValue(copyValue(element, attribute)), AXValueGetValue(value, .cfRange, &range) else { return nil }
        return range
    }

    private func copyRect(_ element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CGRect? {
        var rect = CGRect.zero
        guard let value = axValue(copyValue(element, attribute, parameter)), AXValueGetValue(value, .cgRect, &rect) else { return nil }
        return rect
    }

    private func copyPoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var point = CGPoint.zero
        guard let value = axValue(copyValue(element, attribute)), AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    private func copySize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var size = CGSize.zero
        guard let value = axValue(copyValue(element, attribute)), AXValueGetValue(value, .cgSize, &size) else { return nil }
        return size
    }
}
