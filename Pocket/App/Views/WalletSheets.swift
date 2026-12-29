// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import PhotosUI
import PocketKit
import SwiftUI
import VisionKit

/// Adding cards: scanned with the camera, picked from Photos (several at
/// once), or drawn when there's no plastic. Each is straightened and read on
/// this iPhone, then checked before it goes in.
struct AddCardSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onAdded: ([PocketWalletCard]) -> Void

    /// A picture on its way in.
    private struct Draft { var card: PocketWalletCard; var front: CGImage?; var back: CGImage? }
    private enum Incoming { case photo(Data), scan(CGImage) }

    @State private var picked: [PhotosPickerItem] = []
    @State private var choosing = false
    @State private var scanning = false
    @State private var queue: [Incoming] = []
    @State private var total = 0
    @State private var photo: UIImage?
    @State private var corners: [CGPoint] = []
    @State private var draft: Draft?
    @State private var straight = false
    @State private var added: [PocketWalletCard] = []
    @State private var saving = false
    @State private var reading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: "Add a card") { finish() }
                if draft != nil || reading { review } else { choices }
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .scrollDismissesKeyboard(.interactively)
        .interactiveDismissDisabled(draft != nil || reading)
        .presentationDetents(draft == nil && !reading ? [.medium, .large] : [.large]).presentationCornerRadius(32)
        .photosPicker(isPresented: $choosing, selection: $picked, maxSelectionCount: 20, matching: .images)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            reading = true
            Task {
                var next: [Incoming] = []
                for item in items { if let data = try? await item.loadTransferable(type: Data.self) { next.append(.photo(data)) } }
                start(next)
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { pages in scanning = false; if !pages.isEmpty { start(pages.map(Incoming.scan)) } }.ignoresSafeArea()
        }
    }

    // MARK: Where from

    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Front and back can be added together.").font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.bottom, 6)
            if VNDocumentCameraViewController.isSupported { choice("camera.viewfinder", "Scan it", "finds the edges by itself") { scanning = true } }
            choice("photo.on.rectangle.angled", "Choose photos", "up to 20 at once") { choosing = true }
            choice("wand.and.rays", "Draw one", "for an e-wallet or a card on your phone") {
                draft = Draft(card: PocketWalletCard(kind: .money, name: "E-wallet", label: .phone, drawn: 0)); total = 1; straight = true
            }
            Text("Nothing leaves this iPhone. Don't keep a PIN or the three digits on the back.")
                .font(K.sans(13)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 8)
        }
    }

    private func choice(_ symbol: String, _ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium)).frame(width: 46, height: 46).background(K.track, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(K.sans(16, bold: true))
                    Text(detail).font(K.sans(13)).foregroundStyle(K.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(K.faint)
            }
            .padding(14).surface(radius: 20).contentShape(Rectangle())
        }
        .pressable()
    }

    // MARK: Reading and checking

    private var review: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(!straight ? "Finding the card." : total > 1 ? "Card \(total - queue.count) of \(total). Check what it read." : "Check what it read.")
                .font(K.sans(15)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.bottom, 14).contentTransition(.opacity)
            stage
            if straight, draft != nil {
                VStack(alignment: .leading, spacing: 0) {
                    if let last = added.last, !last.hasBack, last.drawn == nil, draft?.front != nil {
                        Button { useAsBack(of: last) } label: {
                            Label("It's the back of \(last.name)", systemImage: "arrow.left.arrow.right").font(K.sans(14, bold: true)).lineLimit(1)
                                .frame(maxWidth: .infinity).frame(height: 46).background(K.track, in: Capsule())
                        }
                        .pressable().padding(.top, 14)
                    }
                    CardForm(card: Binding(get: { draft?.card ?? PocketWalletCard(kind: .other, name: "", label: .other) }, set: { draft?.card = $0 }))
                    Button(action: add) { Text(saving ? "Adding" : "Add to Wallet").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                        .pressable().disabled(saving || draft?.card.name.trimmingCharacters(in: .whitespaces).isEmpty != false).padding(.top, 22)
                    if !queue.isEmpty || total > 1 {
                        Button("Skip this one") { next() }.font(K.sans(14, bold: true)).foregroundStyle(K.muted).frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
                .transition(.opacity.combined(with: .offset(y: 16)))
            }
        }
    }

    /// The photo with the card's outline drawn on it, then the card itself, straightened.
    private var stage: some View {
        ZStack {
            if let photo {
                Color.clear.overlay {
                    Image(uiImage: photo).resizable().scaledToFit()
                        .overlay { Outline(corners: corners).trim(from: 0, to: corners.isEmpty ? 0 : 1).stroke(Color(red: 0.204, green: 0.827, blue: 0.6), style: StrokeStyle(lineWidth: 3, lineJoin: .round)) }
                }
                .blur(radius: straight ? 16 : 0).opacity(straight ? 0.4 : 1)
            }
            if reading, corners.isEmpty { ProgressView().controlSize(.large).tint(photo == nil ? K.muted : .white) }
            if let draft, straight {
                Group {
                    if draft.card.drawn != nil {
                        WalletCardView(card: draft.card, front: nil, back: nil).aspectRatio(1.586, contentMode: .fit)
                    } else if let front = draft.front {
                        WalletCardView(card: draft.card, front: UIImage(cgImage: front), back: nil)
                            .aspectRatio(CGFloat(front.width) / CGFloat(front.height), contentMode: .fit)
                    }
                }
                .padding(18).transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity).frame(height: 270)
        .background(K.track, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if straight, draft?.front != nil {
                Button(action: turn) { RoundSymbol(symbol: "rotate.right") }.pressable().padding(10).accessibilityLabel("Turn the picture")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func start(_ items: [Incoming]) {
        guard !items.isEmpty else { reading = false; return }
        queue = items; total = items.count
        next()
    }

    private func next() {
        guard !queue.isEmpty else { return finish() }
        let item = queue.removeFirst()
        withAnimation(Motion.quick) { draft = nil; straight = false; corners = []; reading = true; photo = nil }
        Task {
            let result: CardScan.Result?
            switch item {
            case .photo(let data):
                photo = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 1000, height: 1000 * 4 / 3))
                result = await CardScan.read(data)
            case .scan(let image):
                photo = UIImage(cgImage: image)
                result = await CardScan.read(image)
            }
            guard let result else {
                model.show("That picture can't be opened.", ok: false)
                return next()
            }
            withAnimation(Motion.respecting(reduceMotion, .timingCurve(0.16, 1, 0.3, 1, duration: 0.7))) { corners = result.corners }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 100 : 650))
            Haptics.soft()
            withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { draft = Draft(card: result.guess, front: result.image); straight = true; reading = false }
        }
    }

    private func turn() {
        guard let front = draft?.front, let turned = CardScan.turned(front, by: 1) else { return }
        Haptics.tap()
        withAnimation(Motion.spring) { draft?.front = turned; draft?.card.tall = turned.height > turned.width }
    }

    private func add() {
        guard let draft, !saving else { return }
        saving = true
        Task {
            var card = draft.card
            card.name = card.name.trimmingCharacters(in: .whitespaces)
            let ok = await WalletStore.shared.save(card, front: draft.front, back: nil)
            saving = false
            guard ok else { return model.show("It couldn't be saved. Check that this iPhone has a passcode.", ok: false) }
            added.append(card)
            Haptics.success()
            next()
        }
    }

    private func useAsBack(of card: PocketWalletCard) {
        guard let image = draft?.front, !saving else { return }
        saving = true
        Task {
            var front = card
            // The e-money number is often only on the back.
            if front.number.isEmpty, let read = draft?.card, !read.number.isEmpty, read.label == .card { front.number = read.number; front.label = .card }
            front.hasBack = true
            let ok = await WalletStore.shared.save(front, front: nil, back: image)
            saving = false
            guard ok else { return model.show("It couldn't be saved.", ok: false) }
            added[added.count - 1] = front
            Haptics.success()
            next()
        }
    }

    private func finish() {
        let done = added
        dismiss()
        onAdded(done)
    }
}

/// The card's outline over its photo.
private struct Outline: Shape {
    let corners: [CGPoint]
    func path(in rect: CGRect) -> Path {
        Path { path in
            guard corners.count == 4 else { return }
            path.addLines(corners.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
            path.closeSubpath()
        }
    }
}

struct SheetHead: View {
    let title: String
    let close: () -> Void
    var body: some View {
        HStack {
            Text(title).font(K.sans(21, bold: true)).tracking(-0.5).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: close) { RoundSymbol(symbol: "xmark") }.pressable().accessibilityLabel("Close")
        }
        .padding(.leading, 4).padding(.bottom, 4)
    }
}

/// What is known about a card, all of it changeable.
struct CardForm: View {
    @Binding var card: PocketWalletCard
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            label("What is it?")
            chips(PocketWalletCard.Kind.allCases, card.kind, \.title) { kind in
                card.kind = kind
                if kind == .money, ![.account, .phone, .card].contains(card.label) { card.label = .account }
            }
            if card.drawn != nil {
                label("Metal")
                chips(Array(MetalCard.metals.indices), card.drawn ?? 0, { MetalCard.metals[$0].name }) { card.drawn = $0 }
            }
            label("Name")
            field("KTP, BCA, Employee card", $card.name, "name")
            label(card.drawn != nil ? "What it's for" : "A few words about it")
            field(card.drawn != nil ? "Dana, GoPay and ShopeePay" : "Debit card", $card.detail, "detail")
            label("Which number?")
            ScrollViewReader { reader in
                ScrollView(.horizontal) { chips(PocketWalletCard.Label.allCases, card.label, \.title, wraps: false) { card.label = $0 } }
                    .scrollIndicators(.hidden).scrollClipDisabled()
                    // The one that's on may sit past the edge.
                    .onAppear { reader.scrollTo(card.label, anchor: .center) }
            }
            if card.label == .account {
                Text("The number people send money to, not the long one on the card.").font(K.sans(13)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 8)
            }
            field(card.label.title, $card.number, "number", digits: true).padding(.top, 10)
            label("Name on it")
            field("As it's written on the card", $card.holder, "holder")
            label("Runs out")
            expiry
        }
        .animation(Motion.spring, value: card.kind)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }

    private var expiry: some View {
        let on = Binding(get: { card.expires != nil }, set: { card.expires = $0 ? Self.text(Date().addingTimeInterval(365 * 86_400)) : nil })
        return HStack {
            if card.expires != nil {
                DatePicker("Runs out", selection: Binding(get: { Self.date(card.expires) }, set: { card.expires = Self.text($0) }), displayedComponents: .date).labelsHidden()
            } else {
                Text("No date").font(K.sans(15)).foregroundStyle(K.muted)
            }
            Spacer()
            Toggle("Has a date", isOn: on).labelsHidden().tint(K.emerald)
        }
        .padding(.horizontal, 14).frame(minHeight: 50).surface(radius: 16)
    }

    private static func date(_ text: String?) -> Date {
        let part = (text ?? "").split(separator: "-").compactMap { Int($0) }, calendar = Calendar(identifier: .gregorian)
        guard part.count >= 2 else { return Date() }
        // Only a month: the last day of it.
        return calendar.date(from: part.count > 2 ? DateComponents(year: part[0], month: part[1], day: part[2]) : DateComponents(year: part[0], month: part[1] + 1, day: 0)) ?? Date()
    }

    private static func text(_ date: Date) -> String {
        let part = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", part.year ?? 2030, part.month ?? 1, part.day ?? 1)
    }

    private func label(_ text: String) -> some View { Text(text).font(K.sans(13, bold: true)).padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 8) }

    private func field(_ hint: String, _ text: Binding<String>, _ id: String, digits: Bool = false) -> some View {
        TextField(hint, text: text, prompt: Text(hint).foregroundStyle(K.muted)).font(K.sans(16)).focused($focus, equals: id)
            .keyboardType(digits ? .numberPad : .default).autocorrectionDisabled().submitLabel(.done)
            .padding(.horizontal, 14).frame(height: 50).surface(radius: 16)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focus == id ? K.fg : .clear, lineWidth: 1.5))
            .animation(Motion.quick, value: focus)
    }

    private func chips<Item: Hashable>(_ items: [Item], _ current: Item, _ title: @escaping (Item) -> String, wraps: Bool = true, _ pick: @escaping (Item) -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.self) { item in
                PickChip(title: title(item), on: item == current) { pick(item) }
            }
        }
    }
}

private struct PickChip: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button { Haptics.select(); action() } label: {
            Text(title).font(K.sans(13, bold: true)).foregroundStyle(on ? K.inverse : K.fg).lineLimit(1).fixedSize()
                .padding(.horizontal, 15).frame(height: 38).background(on ? K.fg : K.track, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .pressable(haptic: false)
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(Motion.quick, value: on)
    }
}

/// Changing a card, its back, or taking it out.
struct EditCardSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var card: PocketWalletCard
    let removed: () -> Void
    @State private var side = WalletStore.Side.back
    @State private var choosing = false
    @State private var picked: PhotosPickerItem?
    @State private var asking = false
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: "Edit card") { dismiss() }
                CardForm(card: $card)
                HStack(spacing: 8) {
                    if card.drawn == nil { picture("New front", .front) }
                    if card.drawn == nil { picture(card.hasBack ? "New back" : "Add its back", .back) }
                }
                .padding(.top, 20)
                Button(action: save) { Text(busy ? "One moment" : "Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                    .pressable().disabled(busy || card.name.trimmingCharacters(in: .whitespaces).isEmpty).padding(.top, 14)
                Button("Remove from Wallet") { asking = true }.font(K.sans(14, bold: true)).foregroundStyle(K.red).frame(maxWidth: .infinity, minHeight: 52)
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .scrollDismissesKeyboard(.interactively).presentationCornerRadius(32)
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil; busy = true
            Task {
                defer { busy = false }
                guard let data = try? await item.loadTransferable(type: Data.self), let result = await CardScan.read(data) else {
                    return model.show("That picture can't be opened.", ok: false)
                }
                var next = card
                if side == .back { next.hasBack = true } else { next.tall = result.image.height > result.image.width }
                guard await WalletStore.shared.save(next, front: side == .front ? result.image : nil, back: side == .back ? result.image : nil) else {
                    return model.show("It couldn't be saved.", ok: false)
                }
                card = next
                Haptics.success()
            }
        }
        .confirmationDialog("Remove \(card.name) from the Wallet?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { removed(); dismiss(); if !WalletStore.shared.remove(card) { model.show("It couldn't be removed.", ok: false) } }
        } message: { Text("Its picture and numbers are deleted from this iPhone.") }
    }

    private func picture(_ title: String, _ which: WalletStore.Side) -> some View {
        Button { side = which; choosing = true } label: {
            Text(title).font(K.sans(14, bold: true)).frame(maxWidth: .infinity).frame(height: 46).background(K.track, in: Capsule())
        }
        .pressable().disabled(busy)
    }

    private func save() {
        busy = true
        Task {
            let ok = await WalletStore.shared.save(card, front: nil, back: nil)
            busy = false
            if ok { Haptics.success(); dismiss() } else { model.show("It couldn't be saved.", ok: false) }
        }
    }
}

// MARK: A marked copy

/// A copy of an ID with what it's for written across it, so it's no use for
/// anything else. The marks are part of the picture that is shared.
struct MarkedCopySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let card: PocketWalletCard
    let image: UIImage?

    private static let reasons = ["Kos rental", "Bank account", "New SIM card", "Job"]
    @State private var reason = Self.reasons[0]
    @State private var typed = ""
    @State private var covers = false
    @State private var number: PocketWalletReader.Line?
    @State private var looked = false
    @State private var sharing = false
    @State private var stamps = 0
    @FocusState private var typing: Bool

    private var purpose: String { let own = typed.trimmingCharacters(in: .whitespaces); return own.isEmpty ? reason : own }

    var body: some View {
        let copy = image.map { MarkedCopy.draw($0, mark: PocketWalletPresentation.mark(purpose, on: Date()), cover: covers ? number : nil) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: "Marked copy") { dismiss() }
                Text("The words sit across the picture, so it's no use for anything else.").font(K.sans(15)).foregroundStyle(K.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.bottom, 14)
                if let copy {
                    Image(uiImage: copy).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: WalletSize.corner, style: .continuous))
                        .modifier(Lifted(trigger: reduceMotion ? 0 : stamps, lean: 0, grow: -0.03))
                        .accessibilityLabel("\(card.name), marked for \(purpose)")
                } else {
                    Text("This card has no picture to copy.").font(K.sans(15)).foregroundStyle(K.muted)
                }
                Text("What is it for?").font(K.sans(13, bold: true)).padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 4)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) { ForEach(Self.reasons, id: \.self) { each in PickChip(title: each, on: typed.isEmpty && reason == each) { reason = each; typed = ""; typing = false } } }
                }
                .scrollIndicators(.hidden).scrollClipDisabled()
                TextField("Or type it here", text: $typed, prompt: Text("Or type it here").foregroundStyle(K.muted)).font(K.sans(16)).focused($typing).submitLabel(.done)
                    .padding(.horizontal, 14).frame(height: 50).surface(radius: 16).padding(.top, 8)
                    .onChange(of: typed) { _, text in if text.count > 28 { typed = String(text.prefix(28)) } }
                cover.padding(.top, 14)
                Button { sharing = true } label: { Label("Share the copy", systemImage: "square.and.arrow.up").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }
                    .pressable().disabled(copy == nil).padding(.top, 16)
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .scrollDismissesKeyboard(.interactively).presentationCornerRadius(32)
        .onChange(of: reason) { _, _ in stamps += 1 }
        .task {
            if let picture = image?.cgImage { number = PocketWalletReader.place(of: card.number, in: await CardScan.lines(in: picture)) }
            looked = true
        }
        .sheet(isPresented: $sharing) { if let copy { ShareSheet(items: [copy]).presentationDetents([.medium, .large]) } }
    }

    private var cover: some View {
        Toggle(isOn: $covers.animation(Motion.quick)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.label == .nik ? "Cover the NIK" : "Cover the number").font(K.sans(15, bold: true))
                Text(looked && number == nil ? "It can't be found in this picture" : "When they only need your name and photo").font(K.sans(13)).foregroundStyle(K.muted)
            }
        }
        .tint(K.emerald).disabled(number == nil).padding(.horizontal, 4)
    }
}

/// Draws the marks, and the bar over the number, into the picture itself.
enum MarkedCopy {
    static func draw(_ image: UIImage, mark: String, cover: PocketWalletReader.Line?) -> UIImage {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            if let cover {
                let bar = CGRect(x: cover.x * size.width, y: cover.y * size.height, width: cover.width * size.width, height: cover.height * size.height)
                    .insetBy(dx: -size.width * 0.012, dy: -size.height * 0.014)
                UIColor(white: 0.08, alpha: 1).setFill()
                UIBezierPath(roundedRect: bar, cornerRadius: 8).fill()
            }
            let wide = max(size.width, size.height), font = UIFont(name: "PlusJakartaSans-ExtraBold", size: wide * 0.036) ?? .boldSystemFont(ofSize: wide * 0.036)
            let line = NSAttributedString(string: Array(repeating: mark, count: 6).joined(separator: "      "),
                                          attributes: [.font: font, .foregroundColor: UIColor(red: 0.55, green: 0.06, blue: 0.1, alpha: 0.5)])
            context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            context.cgContext.rotate(by: -24 * .pi / 180)
            let gap = wide * 0.108, rows = Int((wide * 1.3 / gap).rounded(.up))
            for row in -rows / 2...rows / 2 { line.draw(at: CGPoint(x: -wide * 1.1 - CGFloat(abs(row) % 2) * wide * 0.24, y: CGFloat(row) * gap)) }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// iOS's own document camera: it finds the card, waits until it's sharp and straightens it.
private struct DocumentScanner: UIViewControllerRepresentable {
    let done: ([CGImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let done: ([CGImage]) -> Void
        init(done: @escaping ([CGImage]) -> Void) { self.done = done }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).cgImage })
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) { done([]) }
    }
}

// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
