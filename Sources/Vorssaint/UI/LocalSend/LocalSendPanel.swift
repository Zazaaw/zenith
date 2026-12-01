// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import Carbon.HIToolbox
import SwiftUI

// Zenith fork: LocalSend's send panel, a dark card just under the island on
// the screen with the pointer, as the island's own surfaces look. Files
// dropped on the island's LocalSend zone or picked on the Settings page
// come here: the devices nearby (found only while the panel is open), then
// waiting for the other side to accept, a PIN when it asks for one, and the
// bytes going out. The island says how it ended. With the island off the
// same card asks about files coming in, and says how a send ended.

final class LocalSendPanelModel: ObservableObject {
    enum Phase: Equatable {
        case choosing
        case job(LocalSendDevice)
        case incoming(LocalSendIncoming)
        /// How a send ended, when the island can't say it.
        case message(title: String, detail: String, success: Bool)
    }

    @Published var phase = Phase.choosing
    @Published var files: [LocalSendOutgoingFile] = []
    @Published var collecting = false
    @Published var state: LocalSendSendJob.State?
    @Published var pin = ""
}

final class LocalSendPanelController {
    static let shared = LocalSendPanelController()

    let model = LocalSendPanelModel()
    private var panel: LocalSendPanelWindow?
    private var job: LocalSendSendJob?
    private var monitors: [Any] = []
    private var closeWork: DispatchWorkItem?
    private var size = CGSize(width: LocalSendPanelView.width, height: 160)

    private init() {}

    private var text: ZenithLocalSendStrings { ZenithStrings.localSend(L10n.shared.language) }
    private var service: LocalSendService { .shared }

    // MARK: Showing

    /// The files to send; their folders are walked off the main thread.
    func showSend(_ urls: [URL]) {
        guard job == nil || job?.state.isFinal == true else {
            present()
            return
        }
        job = nil
        model.phase = .choosing
        model.state = nil
        model.pin = ""
        model.files = []
        model.collecting = true
        present()
        service.startScanning()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let files = LocalSendOutgoingFile.collect(urls)
            DispatchQueue.main.async {
                guard let self, self.model.phase == .choosing else { return }
                self.model.files = files
                self.model.collecting = false
            }
        }
    }

    /// A transfer coming in while the island can't ask about it.
    func showIncoming(_ incoming: LocalSendIncoming) {
        if case .job = model.phase, job?.state.isFinal == false { return service.answer(incoming.id, accept: false) }
        model.phase = .incoming(incoming)
        present()
        panel?.makeKey()
    }

    func incomingAnswered(_ id: String) {
        guard case .incoming(let shown) = model.phase, shown.id == id else { return }
        close()
    }

    /// LocalSend turned off: a send stops, the panel goes.
    func featureStopped() {
        job?.cancel()
        job = nil
        close()
    }

    private func present() {
        closeWork?.cancel()
        closeWork = nil
        if panel == nil { makePanel() }
        place()
        panel?.orderFrontRegardless()
    }

    private func makePanel() {
        let view = LocalSendPanelView(model: model, service: service, actions: LocalSendPanelActions(
            choose: { [weak self] device in self?.choose(device) },
            submitPIN: { [weak self] in self?.submitPIN() },
            cancel: { [weak self] in self?.cancel() },
            accept: { [weak self] id in self?.service.answer(id, accept: true) },
            decline: { [weak self] id in self?.service.answer(id, accept: false) },
            resized: { [weak self] size in self?.resize(size) }))
        let host = LocalSendPanelHost(rootView: view)
        let panel = LocalSendPanelWindow(contentRect: CGRect(origin: .zero, size: size),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.panel = panel
        installMonitors(for: panel)
    }

    /// Under the island, centred on the screen with the pointer, growing downwards.
    private func place() {
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        let origin = CGPoint(x: (screen.frame.midX - size.width / 2).rounded(),
                             y: (visible.maxY - 12 - size.height).rounded())
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    private func resize(_ next: CGSize) {
        let next = CGSize(width: ceil(next.width), height: ceil(next.height))
        guard next.width > 0, next.height > 0, next != size else { return }
        size = next
        guard let panel else { return }
        // The top stays where it is.
        let top = panel.frame.maxY
        panel.setFrame(CGRect(x: panel.frame.midX - size.width / 2, y: top - size.height,
                              width: size.width, height: size.height), display: true)
    }

    func close() {
        closeWork?.cancel()
        closeWork = nil
        service.stopScanning()
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        panel?.orderOut(nil)
        panel = nil
        if job?.state.isFinal != false { job = nil }
    }

    private func installMonitors(for panel: NSPanel) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.window === panel, Int(event.keyCode) == kVK_Escape else { return event }
            self?.cancel()
            return nil
        }) { monitors.append(key) }
        // A click elsewhere closes the panel while it only offers devices;
        // a transfer, or a question, stays until it is answered.
        let outside: () -> Void = { [weak self] in
            guard let self, self.model.phase == .choosing else { return }
            self.close()
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            if event.window !== panel { outside() }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            DispatchQueue.main.async { outside() }
        }) { monitors.append(global) }
    }

    // MARK: Sending

    private func choose(_ device: LocalSendDevice) {
        guard !model.files.isEmpty, model.phase == .choosing,
              let job = service.job(sending: model.files, to: device) else { return ZenithQuiet.beep() }
        service.stopScanning()
        self.job = job
        model.phase = .job(device)
        model.state = .waiting
        job.onChange = { [weak self, weak job] state in
            DispatchQueue.main.async {
                guard let self, let job, self.job === job else { return }
                self.model.state = state
                if case .needsPIN = state {
                    self.model.pin = ""
                    self.panel?.makeKey()
                }
                if state.isFinal { self.finished(state, device: device) }
            }
        }
        job.start()
    }

    private func submitPIN() {
        let pin = model.pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let job, case .needsPIN = model.state, !pin.isEmpty else { return }
        job.start(pin: pin)
    }

    private func cancel() {
        switch model.phase {
        case .incoming(let incoming):
            service.answer(incoming.id, accept: false)
        case .job:
            if let job, !job.state.isFinal { job.cancel() } else { close() }
        case .choosing, .message:
            close()
        }
    }

    private func finished(_ state: LocalSendSendJob.State, device: LocalSendDevice) {
        let files = model.files
        if state == .cancelled { return close() }
        if service.announce(state, files: files, device: device.alias) { return close() }
        // The island is off: the card says it, then goes.
        let message: (String, String, Bool)
        switch state {
        case .done:
            let words = LocalSendFormat.sent(device: device.alias, files: files.count,
                                             firstName: LocalSendFormat.displayName(files.first?.info.fileName ?? ""),
                                             bytes: files.reduce(0) { $0 + $1.info.size }, text: text)
            message = (words.title, words.subtitle, true)
        case .declined:
            message = (LocalSendFormat.fill(text.declined, ["device": device.alias]), text.declinedDetail, false)
        case .busy:
            message = (LocalSendFormat.fill(text.sendFailed, ["device": device.alias]), text.failedBusy, false)
        case .failed(let failure):
            message = (LocalSendFormat.fill(text.sendFailed, ["device": device.alias]), text.failure(failure), false)
        default:
            return close()
        }
        model.phase = .message(title: message.0, detail: message.1, success: message.2)
        let work = DispatchWorkItem { [weak self] in self?.close() }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }
}

private final class LocalSendPanelWindow: OverlayPanel {
    override var canBecomeKey: Bool { true }
}

/// Takes the first click, as the island does, while another app is active.
private final class LocalSendPanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct LocalSendPanelActions {
    let choose: (LocalSendDevice) -> Void
    let submitPIN: () -> Void
    let cancel: () -> Void
    let accept: (String) -> Void
    let decline: (String) -> Void
    let resized: (CGSize) -> Void

    static let none = LocalSendPanelActions(choose: { _ in }, submitPIN: {}, cancel: {}, accept: { _ in },
                                            decline: { _ in }, resized: { _ in })
}

// MARK: - The card

struct LocalSendPanelView: View {
    static let width: CGFloat = 340

    @ObservedObject var model: LocalSendPanelModel
    @ObservedObject var service: LocalSendService
    let actions: LocalSendPanelActions
    /// The catalog poses devices of its own.
    var devices: [LocalSendDevice]? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private let text = ZenithStrings.localSend(.enUS)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.phase {
            case .choosing: choosing
            case .job(let device): job(device)
            case .incoming(let incoming): incomingView(incoming)
            case let .message(title, detail, success): message(title, detail: detail, success: success)
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .modifier(QRCardChrome(cornerRadius: 20))
        .modifier(QRArrival(shown: shown, reduceMotion: reduceMotion))
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: LocalSendPanelSizeKey.self, value: proxy.size)
        })
        .onPreferenceChange(LocalSendPanelSizeKey.self) { actions.resized($0) }
        .animation(reduceMotion ? nil : IslandMotion.spring(response: 0.32, damping: 0.86), value: model.phase)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: ZenithMotion.fast) : ZenithMorph.animation) { shown = true }
        }
    }

    // MARK: Header

    private func header(_ title: String, detail: String?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle().fill(LocalSendPanelView.tint.opacity(0.18))
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LocalSendPanelView.tint)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ZenithIsland.primary)
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ZenithIsland.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
    }

    static let tint = ZenithIslandPalette.color(hex: 0x60A5FA)

    // MARK: Choosing

    private var listed: [LocalSendDevice] { devices ?? service.devices }

    private var choosing: some View {
        let total = model.files.reduce(Int64(0)) { $0 + $1.info.size }
        return VStack(alignment: .leading, spacing: 12) {
            header(text.panelTitle, detail: model.collecting ? nil
                   : model.files.isEmpty ? text.nothingToSend
                   : LocalSendFormat.summary(files: model.files.count, bytes: total, text: text))
            VStack(spacing: 2) {
                ForEach(listed) { device in
                    LocalSendDeviceRow(device: device, text: text, enabled: !model.files.isEmpty) {
                        actions.choose(device)
                    }
                }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(text.searching)
                            .font(.system(size: 12))
                            .foregroundStyle(ZenithIsland.secondary)
                        if listed.isEmpty {
                            Text(text.searchingHint)
                                .font(.system(size: 11))
                                .foregroundStyle(ZenithIsland.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ZenithIsland.cardFill))
            HStack {
                Spacer()
                Button(text.cancel, action: actions.cancel)
                    .buttonStyle(ZenithIslandOutlineButtonStyle(height: 26))
            }
        }
    }

    // MARK: A send

    private func job(_ device: LocalSendDevice) -> some View {
        let state = model.state ?? .waiting
        return VStack(alignment: .leading, spacing: 12) {
            switch state {
            case .needsPIN(let wrong):
                header(LocalSendFormat.fill(text.pinTitle, ["device": device.alias]),
                       detail: wrong ? text.pinWrong : LocalSendFormat.summary(files: model.files.count,
                                                                              bytes: totalBytes, text: text))
                SecureField(text.pin, text: $model.pin)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(actions.submitPIN)
                HStack(spacing: 8) {
                    Spacer()
                    Button(text.cancel, action: actions.cancel)
                        .buttonStyle(ZenithIslandOutlineButtonStyle(height: 26))
                    Button(text.send, action: actions.submitPIN)
                        .buttonStyle(ZenithIslandPrimaryButtonStyle(height: 26))
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.pin.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            case .sending(let sent, let total):
                header(LocalSendFormat.fill(text.sending, ["device": device.alias]),
                       detail: LocalSendFormat.progress(sent: sent, total: total, text: text))
                LocalSendProgressBar(fraction: total > 0 ? Double(sent) / Double(total) : 0)
                    .accessibilityLabel(LocalSendFormat.fill(text.sending, ["device": device.alias]))
                    .accessibilityValue("\(LocalSendFormat.percent(sent: sent, total: total))%")
                cancelRow
            default:
                header(LocalSendFormat.fill(text.waiting, ["device": device.alias]),
                       detail: LocalSendFormat.summary(files: model.files.count, bytes: totalBytes, text: text))
                HStack(spacing: 8) {
                    LocalSendDeviceGlyph(symbol: device.symbol)
                    Text(device.alias)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(ZenithIsland.primary)
                    Spacer(minLength: 0)
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ZenithIsland.cardFill))
                cancelRow
            }
        }
    }

    private var totalBytes: Int64 { model.files.reduce(0) { $0 + $1.info.size } }

    private var cancelRow: some View {
        HStack {
            Spacer()
            Button(text.cancel, action: actions.cancel)
                .buttonStyle(ZenithIslandOutlineButtonStyle(height: 26))
        }
    }

    // MARK: Coming in

    private func incomingView(_ incoming: LocalSendIncoming) -> some View {
        let words = LocalSendFormat.request(sender: incoming.sender.alias, files: incoming.files, text: text)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LocalSendDeviceGlyph(symbol: incoming.sender.type.symbol(model: incoming.sender.deviceModel), size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(words.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ZenithIsland.primary)
                        .lineLimit(2)
                    Text(words.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ZenithIsland.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer()
                Button(text.decline) { actions.decline(incoming.id) }
                    .buttonStyle(ZenithIslandOutlineButtonStyle(height: 26))
                Button(text.accept) { actions.accept(incoming.id) }
                    .buttonStyle(ZenithIslandPrimaryButtonStyle(height: 26))
            }
        }
    }

    private func message(_ title: String, detail: String, success: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(success ? ZenithStatus.success : ZenithStatus.warning)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ZenithIsland.primary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ZenithIsland.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct LocalSendPanelSizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// A device's type in a soft circle.
struct LocalSendDeviceGlyph: View {
    let symbol: String
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.08))
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .regular))
                .foregroundStyle(ZenithIsland.primary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One device to send to: its glyph, name and kind, lit while hovered.
private struct LocalSendDeviceRow: View {
    let device: LocalSendDevice
    let text: ZenithLocalSendStrings
    let enabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                LocalSendDeviceGlyph(symbol: device.symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.alias)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(ZenithIsland.primary)
                        .lineLimit(1)
                    Text([device.deviceModel, text.type(device.type)].compactMap { $0 }.filter { !$0.isEmpty }
                            .joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(ZenithIsland.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(LocalSendPanelView.tint)
                    .opacity(hovered ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hovered && enabled ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovered = $0 }
        .accessibilityLabel(device.alias)
        .accessibilityHint(text.type(device.type))
    }
}

/// The bytes sent so far, as a thin bar.
struct LocalSendProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(LocalSendPanelView.tint)
                    .frame(width: max(6, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
    }
}
