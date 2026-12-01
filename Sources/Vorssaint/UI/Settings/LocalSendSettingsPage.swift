// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import AppKit
import SwiftUI

/// Zenith fork: Settings → LocalSend, a feature page on the Settings kit
/// (docs/SETTINGS-KIT.md): the hero with the master switch, the island's
/// question and the send panel on the stage, this Mac as other devices see
/// it, receiving (always asked; an optional PIN; the folder), sending (Send
/// Files… and the devices nearby), and a new fingerprint under More options.
/// Everything writes `LocalSendDefaults`; `LocalSendService` follows.
struct LocalSendSettingsPage: View {
    @ObservedObject private var service = LocalSendService.shared
    @AppStorage(LocalSendDefaults.enabled) private var enabled = false
    @AppStorage(LocalSendDefaults.alias) private var alias = ""
    @AppStorage(LocalSendDefaults.pin) private var pin = ""
    @AppStorage(LocalSendDefaults.saveFolder) private var saveFolder = ""
    @State private var stageState = 0
    @State private var requiresPIN = false
    @State private var pinDraft = ""
    @FocusState private var aliasFocused: Bool

    private let text = ZenithStrings.localSend(.enUS)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZenithHero(title: text.title, subtitle: text.subtitle, chips: chips,
                           isOn: Binding(get: { enabled }, set: { service.setEnabled($0) }),
                           switchLabel: text.enable, switchHint: text.enableHint, animation: .localSend)
                    .zenithSectionAnchor(.zenithLocalSend, cornerRadius: ZenithKitSurface.heroRadius + 6, inset: 6)
                if enabled { problem }
                ZenithStage(caption: text.stageCaption, states: [text.stageReceive, text.stageSend],
                            selection: $stageState) {
                    LocalSendStageArt(sending: stageState == 1)
                }
                Group {
                    thisMac
                    receiving
                    sending
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.5)
                ZenithFootnote(text.footnote)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear {
            requiresPIN = !pin.isEmpty
            pinDraft = pin
            service.refreshFingerprint()
        }
    }

    // MARK: Hero

    private var chips: [ZenithChip] {
        var chips: [ZenithChip] = []
        if enabled, service.status == .ready {
            chips.append(ZenithChip(service.encrypted ? text.chipEncrypted : text.chipPlain))
            chips.append(ZenithChip(text.nearbyCount(service.devices.count)))
        }
        if !pin.isEmpty { chips.append(ZenithChip(text.chipPIN)) }
        return chips
    }

    @ViewBuilder
    private var problem: some View {
        switch service.status {
        case .portInUse:
            ZenithCallout(.warning, text.statusPortInUse) {
                Button(text.tryAgain) { service.restart() }
            }
        case .failed(let error):
            ZenithCallout(.error, LocalSendFormat.fill(text.statusFailed, ["error": error])) {
                Button(text.tryAgain) { service.restart() }
            }
        case .off, .starting, .ready:
            EmptyView()
        }
    }

    private var statusText: String {
        switch service.status {
        case .ready: return text.statusReady
        case .starting: return text.statusStarting
        case .portInUse: return text.statusBusy
        case .failed: return text.statusStopped
        case .off: return text.statusOff
        }
    }

    // MARK: This Mac

    private var thisMac: some View {
        ZenithSection(text.thisMacSection, anchor: .zenithLocalSendThisMac) {
            ZenithRow(text.deviceName, info: text.deviceNameInfo) {
                TextField(LocalSendService.computerName, text: $alias)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .focused($aliasFocused)
                    .onSubmit { service.preferencesChanged() }
                    .onChange(of: aliasFocused) { _, focused in if !focused { service.preferencesChanged() } }
            }
            ZenithRow(text.status, info: text.firstTime) {
                statusValue
            }
            ZenithRow(text.fingerprint, info: text.fingerprintInfo) {
                Text(service.fingerprint.isEmpty ? "—" : LocalSendFingerprint.short(service.fingerprint))
                    .font(ZenithType.mono(11.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .help(service.fingerprint)
            }
            ZenithRow(text.encryption, info: service.encrypted || !enabled ? text.encryptionInfoHTTPS : text.encryptionInfoHTTP) {
                Text(service.status == .ready && !service.encrypted ? text.encryptionHTTP : text.encryptionHTTPS)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusValue: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(service.status == .ready ? ZenithStatus.success
                      : service.status == .starting ? ZenithStatus.info : ZenithStatus.warning)
                .frame(width: 7, height: 7)
            Text(statusText)
                .foregroundStyle(.secondary)
        }
        .opacity(service.status == .off ? 0.5 : 1)
    }

    // MARK: Receiving

    private var receiving: some View {
        ZenithSection(text.receivingSection, anchor: .zenithLocalSendReceiving) {
            ZenithRow(text.askBefore, isOn: .constant(true), info: text.askBeforeInfo)
                .disabled(true)
            ZenithRow(text.requirePIN, isOn: Binding(get: { requiresPIN }, set: { on in
                requiresPIN = on
                if !on {
                    pin = ""
                    pinDraft = ""
                    service.preferencesChanged()
                }
            }), info: text.requirePINInfo)
            if requiresPIN {
                ZenithRow(text.pin, warning: pinDraft.isEmpty || LocalSendText.isValidPIN(pinDraft) ? nil : text.pinInvalid) {
                    SecureField(text.pinPlaceholder, text: $pinDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .onChange(of: pinDraft) { _, draft in
                            guard LocalSendText.isValidPIN(draft) else { return }
                            pin = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            service.preferencesChanged()
                        }
                }
            }
            ZenithRow(text.saveTo, info: text.saveToInfo) {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(FileManager.default.displayName(atPath: folder.path))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Menu(text.choose) {
                        Button(text.choose) { chooseFolder() }
                        if !saveFolder.isEmpty {
                            Button(text.useDownloads) {
                                saveFolder = ""
                                service.preferencesChanged()
                            }
                        }
                    } primaryAction: { chooseFolder() }
                        .menuStyle(.borderedButton)
                        .fixedSize()
                }
            }
        }
    }

    private var folder: URL { LocalSendDefaults.saveFolder(downloads: LocalSendService.downloadsFolder) }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = text.choose.replacingOccurrences(of: "…", with: "")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveFolder = url.path
        service.preferencesChanged()
    }

    // MARK: Sending

    private var sending: some View {
        ZenithSection(text.sendingSection, anchor: .zenithLocalSendSending) {
            ZenithRow(text.sendRow, info: text.sendFilesInfo,
                      button: text.sendFiles) { chooseFiles() }
                .disabled(service.status != .ready)
            if service.devices.isEmpty {
                ZenithRow(text.nearby, essential: service.status == .ready ? text.nearbyNone : nil) { EmptyView() }
            } else {
                ForEach(service.devices) { device in
                    ZenithRow(device.alias, info: device.host) {
                        HStack(spacing: 8) {
                            Text([device.deviceModel, text.type(device.type)].compactMap { $0 }.filter { !$0.isEmpty }
                                    .joined(separator: " · "))
                                .foregroundStyle(.secondary)
                            Image(systemName: device.symbol)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                        }
                    }
                }
            }
            ZenithMoreOptions(id: "localSend") {
                ZenithRow(text.lookAgainRow, info: text.lookAgainInfo, button: text.lookAgain) { service.lookAgain() }
                    .disabled(service.status != .ready)
                ZenithRow(text.resetIdentityRow, info: text.resetIdentityInfo, button: text.resetIdentity) {
                    confirmReset()
                }
            }
        }
    }

    /// A new certificate is a new device to everyone who knew this Mac.
    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = text.resetConfirm
        alert.informativeText = text.resetIdentityInfo
        alert.addButton(withTitle: text.resetIdentityRow)
        alert.addButton(withTitle: text.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        service.resetIdentity()
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = text.send
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        service.beginSending(panel.urls)
    }
}

// MARK: - Stage art

/// Made-up files and devices for the stage and the catalog.
enum LocalSendSamples {
    static let files = [
        LocalSendFileInfo(id: "1", fileName: "IMG_2041.jpg", size: 3_240_000, fileType: "image/jpeg"),
        LocalSendFileInfo(id: "2", fileName: "IMG_2042.jpg", size: 4_110_000, fileType: "image/jpeg"),
        LocalSendFileInfo(id: "3", fileName: "Trip notes.pdf", size: 5_050_000, fileType: "application/pdf"),
    ]

    static let devices = [
        LocalSendDevice(fingerprint: "A1", alias: "Pixel 8", deviceModel: "Google", type: .mobile, host: "192.168.1.24",
                        port: 53317, scheme: .https, lastSeen: Date()),
        LocalSendDevice(fingerprint: "B2", alias: "Studio PC", deviceModel: "Windows", type: .desktop,
                        host: "192.168.1.31", port: 53317, scheme: .https, lastSeen: Date()),
    ]
}

/// The stage: the island asking about files coming in, or the send panel
/// with devices nearby. Sample words only; nothing here is live.
struct LocalSendStageArt: View {
    let sending: Bool
    private let text = ZenithStrings.localSend(.enUS)

    var body: some View {
        if sending {
            LocalSendPanelView(model: Self.sampleModel, service: LocalSendService.shared, actions: .none,
                               devices: LocalSendSamples.devices)
                .environment(\.colorScheme, .dark)
                .scaleEffect(0.82)
                .frame(height: 200)
                .allowsHitTesting(false)
        } else {
            request
        }
    }

    private static var sampleModel: LocalSendPanelModel {
        let model = LocalSendPanelModel()
        model.files = LocalSendSamples.files.map {
            LocalSendOutgoingFile(url: URL(fileURLWithPath: "/tmp/" + $0.fileName), info: $0)
        }
        return model
    }

    /// The island's capsule as it asks: the sender's glyph, its words, Decline and Accept.
    private var request: some View {
        let words = LocalSendFormat.request(sender: "Pixel 8", files: LocalSendSamples.files, text: text)
        return HStack(spacing: 10) {
            Image(systemName: LocalSendDeviceType.mobile.symbol(model: "Google"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LocalSendPanelView.tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(words.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                Text(words.subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(text.decline)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(.white.opacity(0.1)))
            Text(text.accept)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.black.opacity(0.88))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(.white.opacity(0.9)))
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(width: 470, height: 54)
        .background(Capsule().fill(.black))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .accessibilityElement(children: .combine)
    }
}
