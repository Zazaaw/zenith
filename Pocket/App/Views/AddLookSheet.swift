// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PocketKit
import SwiftUI
import UniformTypeIdentifiers

/// Adding a Lightroom look: one of the presets Zenith found on the Mac, or a
/// .xmp / .dng opened on the phone. Before it's added, the view through it
/// beside the view without, and honestly what the camera does of it.
struct AddLookSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var candidate: PocketCameraLook?
    @State private var importing = false
    @State private var before: UIImage?
    @State private var after: UIImage?
    private var camera: CameraModel { CameraModel.shared }

    private static let types: [UTType] = ["xmp", "dng", "cube"].map { UTType(filenameExtension: $0) }.compactMap { $0 }

    var body: some View {
        let camera = camera
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("ADD A LOOK").font(K.sans(11, bold: true)).tracking(1.2).foregroundStyle(.white.opacity(0.45))
                headline
                if let candidate {
                    comparison
                    matches(candidate)
                }
                fromMac(camera)
                HStack(spacing: 10) {
                    Button { importing = true } label: {
                        Label("Open a file", systemImage: "doc").font(K.sans(14, bold: true)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(.white.opacity(0.1), in: Capsule())
                    }
                    Button {
                        guard let candidate else { return }
                        camera.add(candidate)
                        Haptics.success()
                        dismiss()
                    } label: {
                        Text(candidate.map { camera.isAdded($0) ? "Use again" : "Add look" } ?? "Add look")
                            .font(K.sans(14, bold: true)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(.white, in: Capsule())
                    }
                    .disabled(candidate?.hasAdjustments != true)
                    .opacity(candidate?.hasAdjustments == true ? 1 : 0.4)
                }
                Text(".xmp · .dng from Lightroom, profile included · .cube LUT")
                    .font(K.mono(10.5)).foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity)
            }
            .padding(22)
        }
        .background(Color(white: 0.07).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            if camera.macLooks == nil { await camera.askMac(model) }
        }
        .task(id: candidate) { await preview() }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
            guard case .success(let url) = result else { return }
            if let look = camera.read(file: url) {
                candidate = look
            } else {
                model.show("That file has no Lightroom preset or LUT in it.", ok: false)
            }
        }
    }

    @ViewBuilder
    private var headline: some View {
        Group {
            if let candidate, !candidate.hasAdjustments {
                Text("\(Text(candidate.name).foregroundStyle(.white)) is empty.")
            } else if let candidate {
                Text("\(Text(candidate.name).foregroundStyle(.white)) reads like Lightroom, near enough.")
            } else {
                Text("\(Text("Your Lightroom looks,").foregroundStyle(.white)) on the camera.")
            }
        }
        .font(K.sans(28, bold: true)).tracking(-0.8).foregroundStyle(.white.opacity(0.55))
        .fixedSize(horizontal: false, vertical: true)
        if let candidate, !candidate.hasAdjustments {
            Text("Every setting in this preset is at zero. It may have been saved without its adjustments; save it again from Lightroom.")
                .font(K.sans(14)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var comparison: some View {
        HStack(spacing: 0) {
            half(before, "BEFORE")
            half(after, "AFTER")
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func half(_ image: UIImage?, _ label: String) -> some View {
        ZStack(alignment: .topLeading) {
            Color.white.opacity(0.06)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }
            Text(label).font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(.white.opacity(0.85))
                .padding(8)
        }
        .frame(maxWidth: .infinity)
    }

    private func matches(_ look: PocketCameraLook) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(look.matches, id: \.title) { match in
                HStack(spacing: 10) {
                    Image(systemName: Self.symbol(match.level)).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Self.colour(match.level))
                    Text(match.title).font(K.sans(14)).foregroundStyle(.white)
                    Spacer()
                    Text(match.level.rawValue).font(K.mono(10.5)).foregroundStyle(Self.colour(match.level).opacity(0.9))
                }
            }
            if look.matches.isEmpty {
                Text("Nothing to bring over.").font(K.sans(14)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(16)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }

    private static func symbol(_ level: PocketCameraLook.Match.Level) -> String {
        switch level {
        case .close: "checkmark.circle.fill"
        case .rough: "circle.lefthalf.filled"
        case .skipped: "xmark.circle.fill"
        }
    }

    private static func colour(_ level: PocketCameraLook.Match.Level) -> Color {
        switch level {
        case .close: K.emerald
        case .rough: K.amber
        case .skipped: K.red
        }
    }

    @ViewBuilder
    private func fromMac(_ camera: CameraModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FROM THE MAC").font(K.sans(11, bold: true)).tracking(1.2).foregroundStyle(.white.opacity(0.45))
                Spacer()
                if camera.askingMac { ProgressView().controlSize(.small).tint(.white) }
            }
            if let looks = camera.macLooks {
                if looks.isEmpty, !camera.askingMac {
                    Text("No presets found in Camera Raw's Settings folder on the Mac, or the Mac isn't reachable.")
                        .font(K.sans(13)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(looks) { look in
                    Button { candidate = look; Haptics.select() } label: {
                        HStack(spacing: 10) {
                            Text("LR").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 3)
                                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                            Text(look.name).font(K.sans(15, bold: true)).foregroundStyle(.white)
                            Spacer()
                            if !look.hasAdjustments {
                                Text("empty").font(K.mono(10.5)).foregroundStyle(K.amber)
                            } else if camera.isAdded(look) {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(K.emerald)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(.white.opacity(candidate?.id == look.id ? 0.14 : 0.05),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
    }

    private func preview() async {
        guard let frame = camera.engine.frame else { return }
        let look = candidate ?? .natural
        let pictures = await Task.detached(priority: .userInitiated) {
            (Darkroom.shared.thumbnail(frame, look: .natural, side: 360), Darkroom.shared.thumbnail(frame, look: look, side: 360))
        }.value
        before = pictures.0
        after = pictures.1
    }
}

/// The camera's own settings: Photos, RAW, and the Lightroom looks added.
struct CameraSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var camera: CameraModel { CameraModel.shared }

    var body: some View {
        let camera = camera
        NavigationStack {
            Form {
                Section {
                    Toggle("Keep a copy in Photos", isOn: Binding(get: { camera.keepInPhotos }, set: { camera.setKeepInPhotos($0) }))
                        .tint(K.emerald)
                    if camera.rawAvailable {
                        Toggle("RAW", isOn: Binding(get: { camera.raw }, set: { camera.setRaw($0) })).tint(K.emerald)
                    }
                } footer: {
                    Text("Every shot lands on the Mac in Pictures › Pocket Camera. With RAW on, Apple ProRAW goes along as a .dng to edit in Lightroom.")
                }
                Section {
                    if camera.importedLooks.isEmpty {
                        Text("None yet. Add one from the look strip.").foregroundStyle(.secondary)
                    }
                    ForEach(camera.importedLooks) { look in
                        Text(look.name)
                    }
                    .onDelete { offsets in
                        let gone = offsets.map { camera.importedLooks[$0] }
                        for look in gone { camera.remove(look) }
                    }
                } header: {
                    Text("Lightroom looks")
                }
            }
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .environment(\.colorScheme, .dark)
    }
}
