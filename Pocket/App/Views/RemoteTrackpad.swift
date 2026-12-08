// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UIKit

// MARK: - Gestures

/// Turns raw touches into what a Mac trackpad does, for the Trackpad mode
/// and for touches over the shared screen. It sees every finger itself
/// (no gesture recognizers), so taps, drags, scrolls and pinches can't fight
/// over a touch.
///
/// Trackpad style: one finger moves the pointer (faster the faster it
/// goes); a tap clicks; a second tap right after is the double click's
/// second click; tap, then touch again and hold or move, drags with the
/// button down; two fingers tapped together right-click; two fingers
/// moving scroll, with a glide after they leave; two fingers pinching zoom.
///
/// Touch style (over the screen): the finger is the pointer. A tap clicks
/// where it lands, a long press right-clicks there, a one-finger drag drags
/// from where it started; two fingers scroll or pinch as above.
@MainActor
final class TouchPad {
    enum Style { case trackpad, touch }

    struct Settings: Equatable {
        var speed = RemotePrefs.defaultSpeed
        var natural = true
        var tapToClick = true
    }

    var style: Style = .trackpad
    var settings = Settings()
    /// A pinch zooms in the Mac's app (`.magnify`); false calls `onZoom`.
    var pinchMagnifies = true
    /// The click buttons along the bottom edge, in the surface's points.
    var zones: [PocketMouseButton: CGRect] = [:]
    /// A location as 0…1 of the shared display; nil off the picture.
    var normalize: ((CGPoint) -> CGPoint?)?
    /// A pinch over the picture: the scale since the last step, the point
    /// between the fingers, and how far that point moved.
    var onZoom: ((CGFloat, CGPoint, CGPoint) -> Void)?
    /// The click buttons held down, to light them.
    var onPressed: ((Set<PocketMouseButton>) -> Void)?
    /// A finger landed (the hint fades).
    var onTouch: (() -> Void)?

    // Distances in points, times in seconds.
    static let slop: CGFloat = 7
    static let touchSlop: CGFloat = 12
    static let tapLength = 0.28
    static let secondTapWithin = 0.34
    static let secondTapReach: CGFloat = 48
    static let holdToDrag = 0.22
    static let longPress = 0.5
    static let twoTapLength = 0.35
    /// Two fingers moving this far together scroll; spreading this far pinches.
    static let scrollStart: CGFloat = 8
    static let pinchStart: CGFloat = 22
    /// Scrolling moves the Mac's content a little more than the fingers.
    static let scrollScale = 1.6

    let session: RemoteSession

    private struct Finger {
        var start: CGPoint
        var last: CGPoint
        var startTime: TimeInterval
        var lastTime: TimeInterval
    }

    private struct Two {
        enum Kind { case undecided, scroll, pinch }
        var kind = Kind.undecided
        var startCentroid: CGPoint
        var startDistance: CGFloat
        var lastCentroid: CGPoint
        var lastDistance: CGFloat
        var startTime: TimeInterval
        var moved = false
        /// What was scrolled lately, for the glide's speed.
        var samples: [(time: TimeInterval, dx: Double, dy: Double)] = []
    }

    private enum Gesture {
        case idle
        /// One finger: `moved` once past the slop, `second` when it is a
        /// double tap's second touch.
        case one(moved: Bool, second: Bool)
        /// The left button is down while a finger moves.
        case dragging
        case two(Two)
        /// Waiting for every finger to leave before anything new.
        case lifting
    }

    private var fingers: [ObjectIdentifier: Finger] = [:]
    private var zoneFingers: [ObjectIdentifier: PocketMouseButton] = [:]
    private var gesture = Gesture.idle
    private var lastTap: (point: CGPoint, time: TimeInterval)?
    private var touchSerial = 0
    private var holdTimer: Task<Void, Never>?
    /// The finger's speed, smoothed, in points a second.
    private var speed: Double = 0

    init(session: RemoteSession) {
        self.session = session
    }

    private var tapClicks: Bool { style == .touch || settings.tapToClick }

    // MARK: Touches

    func began(_ id: ObjectIdentifier, at point: CGPoint, time: TimeInterval) {
        if style == .trackpad, let button = zones.first(where: { $0.value.contains(point) })?.key {
            zoneFingers[id] = button
            session.input(.button(button, down: true))
            Haptics.tap()
            onPressed?(Set(zoneFingers.values))
            return
        }
        session.stopGlide()
        onTouch?()
        fingers[id] = Finger(start: point, last: point, startTime: time, lastTime: time)
        touchSerial += 1
        switch fingers.count {
        case 1:
            let second = tapClicks && lastTap.map {
                time - $0.time < Self.secondTapWithin && distance(point, $0.point) < Self.secondTapReach
            } ?? false
            gesture = .one(moved: false, second: second)
            speed = 0
            armHold(second: second, at: point)
        case 2:
            switch gesture {
            case .one(let moved, _) where !moved || style == .trackpad:
                holdTimer?.cancel()
                let points = fingers.values.map(\.last)
                let centroid = mid(points[0], points[1]), spread = max(1, distance(points[0], points[1]))
                gesture = .two(Two(startCentroid: centroid, startDistance: spread, lastCentroid: centroid,
                                   lastDistance: spread, startTime: time))
            default:
                break // A drag carries on with its first finger.
            }
        default:
            if case .two(let two) = gesture, two.kind == .scroll { session.scroll(dx: 0, dy: 0, phase: .ended) }
            if case .dragging = gesture { session.input(.button(.left, down: false)) }
            holdTimer?.cancel()
            gesture = .lifting
        }
    }

    func moved(_ id: ObjectIdentifier, to point: CGPoint, time: TimeInterval) {
        guard var finger = fingers[id] else { return }
        let delta = CGPoint(x: point.x - finger.last.x, y: point.y - finger.last.y)
        let dt = max(time - finger.lastTime, 1.0 / 240)
        finger.last = point
        finger.lastTime = time
        fingers[id] = finger
        switch gesture {
        case .one(let moved, let second):
            let travel = distance(point, finger.start)
            if style == .touch {
                guard travel > Self.touchSlop else { return }
                holdTimer?.cancel()
                guard let start = normalize?(finger.start) else { gesture = .lifting; return }
                session.point(x: start.x, y: start.y)
                session.input(.button(.left, down: true))
                if let now = normalize?(point) { session.point(x: now.x, y: now.y) }
                gesture = .dragging
                return
            }
            if moved {
                pointer(delta, dt: dt)
            } else if travel > Self.slop {
                holdTimer?.cancel()
                if second { beginDrag() } else { gesture = .one(moved: true, second: false) }
                // Everything since the touch landed, so slow moves lose nothing.
                pointer(CGPoint(x: point.x - finger.start.x, y: point.y - finger.start.y), dt: max(time - finger.startTime, dt))
            }
        case .dragging:
            guard fingers.count == 1 else { return }
            if style == .touch {
                if let now = normalize?(point) { session.point(x: now.x, y: now.y) }
            } else {
                pointer(delta, dt: dt)
            }
        case .two(var two):
            guard fingers.count == 2 else { return }
            let points = fingers.values.map(\.last)
            let centroid = mid(points[0], points[1]), spread = max(1, distance(points[0], points[1]))
            if distance(centroid, two.startCentroid) > 10 || abs(spread - two.startDistance) > 12 { two.moved = true }
            switch two.kind {
            case .undecided:
                if abs(spread - two.startDistance) > Self.pinchStart {
                    two.kind = .pinch
                } else if distance(centroid, two.startCentroid) > Self.scrollStart {
                    two.kind = .scroll
                    session.scroll(dx: 0, dy: 0, phase: .began)
                }
            case .scroll:
                let sign: Double = settings.natural ? 1 : -1
                let dx = Double(centroid.x - two.lastCentroid.x) * Self.scrollScale * sign
                let dy = Double(centroid.y - two.lastCentroid.y) * Self.scrollScale * sign
                session.scroll(dx: dx, dy: dy, phase: .changed)
                two.samples.append((time, dx, dy))
                two.samples.removeAll { time - $0.time > 0.1 }
            case .pinch:
                let ratio = spread / two.lastDistance
                if pinchMagnifies {
                    session.magnify(Double(ratio))
                } else {
                    onZoom?(ratio, centroid, CGPoint(x: centroid.x - two.lastCentroid.x, y: centroid.y - two.lastCentroid.y))
                }
            }
            two.lastCentroid = centroid
            two.lastDistance = spread
            gesture = .two(two)
        case .idle, .lifting:
            break
        }
    }

    func ended(_ id: ObjectIdentifier, at point: CGPoint, time: TimeInterval, cancelled: Bool = false) {
        if let button = zoneFingers.removeValue(forKey: id) {
            session.input(.button(button, down: false))
            onPressed?(Set(zoneFingers.values))
            return
        }
        guard let finger = fingers.removeValue(forKey: id) else { return }
        holdTimer?.cancel()
        switch gesture {
        case .one(let moved, let second):
            gesture = fingers.isEmpty ? .idle : .lifting
            guard !cancelled, !moved, time - finger.startTime < Self.tapLength, tapClicks else {
                lastTap = nil
                return
            }
            if style == .touch {
                guard let at = normalize?(finger.start) else { return }
                session.point(x: at.x, y: at.y)
            }
            session.input(.click(.left, count: second ? 2 : 1))
            Haptics.tap()
            lastTap = second ? nil : (point, time)
        case .dragging:
            session.input(.button(.left, down: false))
            lastTap = nil
            gesture = fingers.isEmpty ? .idle : .lifting
        case .two(let two):
            lastTap = nil
            gesture = fingers.isEmpty ? .idle : .lifting
            switch two.kind {
            case .undecided:
                guard !cancelled, !two.moved, time - two.startTime < Self.twoTapLength, tapClicks else { return }
                if style == .touch {
                    guard let at = normalize?(two.lastCentroid) else { return }
                    session.point(x: at.x, y: at.y)
                }
                session.input(.click(.right, count: 1))
                Haptics.press()
            case .scroll:
                session.scroll(dx: 0, dy: 0, phase: .ended)
                guard !cancelled, let first = two.samples.first, let last = two.samples.last,
                      time - last.time < 0.05 else { return }
                let span = max(last.time - first.time, 1.0 / 60)
                let dx = two.samples.dropFirst().reduce(0) { $0 + $1.dx }, dy = two.samples.dropFirst().reduce(0) { $0 + $1.dy }
                session.startGlide(vx: dx / span, vy: dy / span)
            case .pinch:
                break
            }
        case .lifting:
            if fingers.isEmpty { gesture = .idle }
        case .idle:
            break
        }
    }

    /// Lets go of everything (the view left the screen).
    func reset() {
        holdTimer?.cancel()
        if case .dragging = gesture { session.input(.button(.left, down: false)) }
        if case .two(let two) = gesture, two.kind == .scroll { session.scroll(dx: 0, dy: 0, phase: .ended) }
        for button in Set(zoneFingers.values) { session.input(.button(button, down: false)) }
        zoneFingers.removeAll()
        fingers.removeAll()
        gesture = .idle
        onPressed?([])
    }

    // MARK: Pieces

    /// Pointer acceleration: slow fingers move the pointer about `speed`
    /// times their travel, fast ones up to three times that.
    private func pointer(_ delta: CGPoint, dt: TimeInterval) {
        let length = Double(hypot(delta.x, delta.y))
        guard length > 0 else { return }
        speed = speed == 0 ? length / dt : speed * 0.55 + (length / dt) * 0.45
        let gain = Self.gain(speed: settings.speed, velocity: speed)
        session.move(dx: Double(delta.x) * gain, dy: Double(delta.y) * gain)
    }

    nonisolated static func gain(speed: Double, velocity: Double) -> Double {
        let t = min(1, max(0, (velocity - 60) / 1200))
        return speed * (1 + 2 * t * t * (3 - 2 * t))
    }

    private func beginDrag() {
        session.input(.button(.left, down: true))
        Haptics.soft()
        lastTap = nil
        gesture = .dragging
    }

    /// A double tap's second touch held still starts a drag (trackpad); a
    /// finger held still right-clicks (touch).
    private func armHold(second: Bool, at point: CGPoint) {
        holdTimer?.cancel()
        let serial = touchSerial
        if style == .trackpad {
            guard second else { return }
            holdTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.holdToDrag))
                guard !Task.isCancelled, let self, self.touchSerial == serial,
                      case .one(false, true) = self.gesture else { return }
                self.beginDrag()
            }
        } else {
            holdTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.longPress))
                guard !Task.isCancelled, let self, self.touchSerial == serial,
                      case .one(false, _) = self.gesture, let at = self.normalize?(point) else { return }
                self.session.point(x: at.x, y: at.y)
                self.session.input(.click(.right, count: 1))
                Haptics.press()
                self.lastTap = nil
                self.gesture = .lifting
            }
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    private func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
}

/// A view that hands its touches to a `TouchPad`, located in `reference`
/// (itself unless set: the screen's rotated stage).
class TouchSurfaceView: UIView {
    let pad: TouchPad
    weak var reference: UIView?

    init(session: RemoteSession) {
        pad = TouchPad(session: session)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { pad.began(ObjectIdentifier(touch), at: touch.location(in: reference ?? self), time: touch.timestamp) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { pad.moved(ObjectIdentifier(touch), to: touch.location(in: reference ?? self), time: touch.timestamp) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { pad.ended(ObjectIdentifier(touch), at: touch.location(in: reference ?? self), time: touch.timestamp) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            pad.ended(ObjectIdentifier(touch), at: touch.location(in: reference ?? self), time: touch.timestamp, cancelled: true)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { pad.reset() }
    }
}

// MARK: - Trackpad mode

/// The Trackpad mode's surface: the whole card takes touches, its bottom
/// strip is the left and right buttons.
final class TrackpadView: TouchSurfaceView {
    static let buttonHeight: CGFloat = 60

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = Self.buttonHeight, y = bounds.height - h, half = bounds.width / 2
        pad.zones = [.left: CGRect(x: 0, y: y, width: half, height: h),
                     .right: CGRect(x: half, y: y, width: bounds.width - half, height: h)]
    }
}

struct TrackpadSurface: UIViewRepresentable {
    let session: RemoteSession
    let settings: TouchPad.Settings
    var onPressed: (Set<PocketMouseButton>) -> Void
    var onTouch: () -> Void

    func makeUIView(context: Context) -> TrackpadView {
        TrackpadView(session: session)
    }

    func updateUIView(_ view: TrackpadView, context: Context) {
        view.pad.style = .trackpad
        view.pad.pinchMagnifies = true
        view.pad.settings = settings
        view.pad.onPressed = onPressed
        view.pad.onTouch = onTouch
    }
}

/// The Trackpad mode: a card the size of what's left of the screen, its
/// left and right buttons along the bottom, and a hint until first touched.
struct TrackpadPanel: View {
    let session: RemoteSession
    @AppStorage(RemotePrefs.speed) private var speed = RemotePrefs.defaultSpeed
    @AppStorage(RemotePrefs.naturalScrolling) private var natural = true
    @AppStorage(RemotePrefs.tapToClick) private var tapToClick = true
    @State private var pressed: Set<PocketMouseButton> = []
    @State private var touched = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack(alignment: .bottom) {
            Color.clear
            VStack(spacing: 8) {
                Image(systemName: "hand.point.up.left").font(.system(size: 22, weight: .medium))
                Text(tapToClick ? "Move with one finger, tap to click.\nTwo fingers scroll, tap them to right-click."
                                : "Move with one finger, click below.\nTwo fingers scroll.")
                    .font(K.sans(13)).multilineTextAlignment(.center)
            }
            .foregroundStyle(K.faint)
            .frame(maxHeight: .infinity)
            .padding(.bottom, TrackpadView.buttonHeight)
            .opacity(touched ? 0 : 1)
            .blur(radius: touched ? 6 : 0)
            .animation(Motion.reveal, value: touched)
            HStack(spacing: 0) {
                clickZone("Left", .left)
                Rectangle().fill(K.border).frame(width: 1)
                clickZone("Right", .right)
            }
            .frame(height: TrackpadView.buttonHeight)
            .overlay(alignment: .top) { Rectangle().fill(K.border).frame(height: 1) }
            TrackpadSurface(session: session,
                            settings: TouchPad.Settings(speed: speed, natural: natural, tapToClick: tapToClick),
                            onPressed: { pressed = $0 },
                            onTouch: { if !touched { touched = true } })
                .accessibilityLabel("Trackpad")
                .accessibilityHint("Moves the pointer on your Mac")
        }
        .clipShape(shape)
        .surface(radius: 26)
    }

    private func clickZone(_ title: String, _ button: PocketMouseButton) -> some View {
        let down = pressed.contains(button)
        return Text(title).font(K.sans(13, bold: true)).foregroundStyle(down ? K.fg : K.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(down ? K.track : K.wash)
            .animation(Motion.quick, value: down)
    }
}
