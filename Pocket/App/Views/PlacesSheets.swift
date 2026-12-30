// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import MapKit
import PocketKit
import SwiftUI

/// Pick a place, then say what it should remind you of.
struct PlaceRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    let places: PocketPlaces
    let rule: PocketPlaceRule?
    let keep: (PocketPlaceRule) -> Void
    let remove: (String) -> Void
    let pin: (PocketPlace) -> Void

    @State private var place: String?
    @State private var when = PocketPlaceRule.Crossing.arrive
    @State private var text = ""
    @State private var link = ""
    @State private var once = false
    /// Pinned from here a moment ago.
    @State private var fresh: [PocketPlace] = []
    @State private var pinning = false

    private var all: [PocketPlace] { places.places + fresh.filter { new in !places.places.contains { $0.id == new.id } } }
    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: rule == nil ? "Remember something" : "Change this") { dismiss() }
                Text("Pick a place, then say what it should remind you of.").font(K.sans(15)).foregroundStyle(K.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                QuietFlow(spacing: 8) {
                    ForEach(all) { item in QuietChip(title: item.name, on: place == item.id) { place = item.id } }
                    QuietChip(title: "Somewhere new", symbol: "plus", on: false) { pinning = true }
                }
                .padding(.top, 16)
                QuietFlow(spacing: 8) {
                    QuietChip(title: "When I get there", on: when != .leave) { when = .arrive }
                    QuietChip(title: "When I leave", on: when == .leave) { when = .leave }
                }
                .padding(.top, 10)
                QuietField(label: "Remind me to", prompt: "Read the electricity meter", text: $text).padding(.top, 20)
                QuietField(label: "Page to open, if any", prompt: "forms.example.com", text: $link, keyboard: .URL).textInputAutocapitalization(.never).autocorrectionDisabled().padding(.top, 14)
                if !link.isEmpty, PocketPlacesPresentation.link(link) == nil { Text("That doesn't look like a link yet.").font(K.sans(13)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 6) }
                Toggle(isOn: $once) { Text("Just once").font(K.sans(15, bold: true)) }.tint(K.leafDeep).padding(.horizontal, 4).padding(.top, 18)
                Button(action: save) { Text("Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable()
                    .disabled(clean.isEmpty || place == nil).padding(.top, 20)
                if let rule, !PocketPlaces.starters.contains(where: { $0.id == rule.id }) {
                    Button { remove(rule.id); dismiss() } label: { Text("Delete").font(K.sans(15, bold: true)).foregroundStyle(K.muted).frame(maxWidth: .infinity).frame(height: 48).contentShape(Rectangle()) }.pressable().padding(.top, 4)
                }
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.height(560), .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .sheet(isPresented: $pinning) { PlacePinSheet(place: nil, kind: .other) { new in fresh.append(new); pin(new); place = new.id } }
        .onAppear {
            guard let rule else { place = places.places.first?.id; return }
            place = rule.place; when = rule.when; text = rule.text; link = rule.link ?? ""; once = rule.once
        }
    }

    private func save() {
        var next = rule ?? PocketPlaceRule(when: when, text: clean)
        next.place = place; next.kind = all.first { $0.id == place }?.kind ?? .other
        next.when = when == .leave ? .leave : next.when == .pass ? .pass : .arrive
        next.text = clean; next.link = PocketPlacesPresentation.link(link); next.once = once; next.on = true
        keep(next)
        Haptics.success()
        dismiss()
    }
}

/// Drag the map until the pin stands on it, or start from where you are.
struct PlacePinSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let place: PocketPlace?
    let kind: PocketPlace.Kind
    let save: (PocketPlace) -> Void
    var remove: (() -> Void)?

    @State private var store = PlacesStore.shared
    @State private var name = ""
    @State private var picked = PocketPlace.Kind.other
    @State private var camera: MapCameraPosition = .automatic
    @State private var center: CLLocationCoordinate2D?
    @State private var span = 40.0
    @State private var moving = false
    @State private var query = ""
    @State private var found: [MKMapItem] = []
    @State private var missed = false

    init(place: PocketPlace?, kind: PocketPlace.Kind, save: @escaping (PocketPlace) -> Void, remove: (() -> Void)? = nil) {
        self.place = place; self.kind = kind; self.save = save; self.remove = remove
    }

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Zoomed out over half a city, a pin says nothing.
    private var close: Bool { center != nil && span < 0.03 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(title: place != nil ? "Move the pin" : kind == .other ? "Pin a place" : "Where is the \(kind.name.lowercased())?") { dismiss() }
                map
                HStack(spacing: 10) {
                    QuietButton(title: "Where I am", symbol: "location.fill", height: 44) { store.find(); if let here = store.here { go(here) } }
                    Spacer(minLength: 0)
                    Text(close ? "Within \(Int(place?.radius ?? 150)) m" : "Zoom in closer").font(K.sans(14)).foregroundStyle(K.muted).contentTransition(.opacity)
                }
                .padding(.top, 12)
                QuietField(label: "Find a street or a name", prompt: "Jalan Braga", text: $query).submitLabel(.search).onSubmit { Task { await search() } }.padding(.top, 18)
                if missed { Text("Nothing found by that name.").font(K.sans(13)).foregroundStyle(K.muted).padding(.horizontal, 4).padding(.top, 6) }
                ForEach(found, id: \.self) { item in
                    Button { go(item.location.coordinate); if clean.isEmpty { name = item.name ?? "" }; found = []; query = "" } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name ?? "Here").font(K.sans(15, bold: true)).lineLimit(1)
                            if let address = item.address?.shortAddress { Text(address).font(K.sans(13)).foregroundStyle(K.muted).lineLimit(1) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(.horizontal, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
                QuietField(label: "Call it", prompt: "Kos", text: $name).padding(.top, 14)
                QuietFlow(spacing: 8) { ForEach(PocketPlace.Kind.allCases, id: \.self) { item in QuietChip(title: item == .other ? "Other" : item.name, symbol: item.symbol, on: picked == item) { if clean.isEmpty || clean == picked.name { name = item.name }; picked = item } } }.padding(.top, 12)
                Button(action: keep) { Text(place == nil ? "Pin it here" : "Save").font(K.sans(15, bold: true)).modifier(WideCapsule(primary: true)) }.pressable()
                    .disabled(!close || clean.isEmpty).padding(.top, 20)
                if let remove {
                    Button { remove(); dismiss() } label: { Text("Take it off the map").font(K.sans(15, bold: true)).foregroundStyle(K.muted).frame(maxWidth: .infinity).frame(height: 48).contentShape(Rectangle()) }.pressable().padding(.top, 4)
                }
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        .background(K.bg.ignoresSafeArea()).foregroundStyle(K.fg)
        .presentationDetents([.large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .onAppear {
            name = place?.name ?? kind.name; picked = kind
            if let place { go(place.coordinate, quiet: true) } else if let near = store.places.places.last { go(near.coordinate, quiet: true) } else { store.find() }
        }
        .onChange(of: store.here?.latitude) { if let here = store.here, place == nil { go(here) } }
    }

    private var map: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) { UserAnnotation() }
            .mapStyle(.standard(emphasis: .muted)).mapControlVisibility(.hidden)
            .onMapCameraChange(frequency: .continuous) { change in
                center = change.region.center; span = change.region.span.latitudeDelta
                if !moving { withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { moving = true } }
            }
            .onMapCameraChange(frequency: .onEnd) { _ in withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { moving = false }; Haptics.soft() }
            .frame(height: 270)
            // The pin lifts while the map slides under it and lands when it stops.
            .overlay {
                ZStack {
                    Ellipse().fill(.black.opacity(moving ? 0.14 : 0.26)).frame(width: moving ? 18 : 12, height: moving ? 7 : 5).blur(radius: 1)
                    PlacePin(symbol: picked.symbol, name: "").offset(y: moving ? -38 : -23)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityLabel("Map. The pin is in the middle.")
    }

    private func go(_ spot: CLLocationCoordinate2D, quiet: Bool = false) {
        let next = MapCameraPosition.region(.init(center: spot, latitudinalMeters: 700, longitudinalMeters: 700))
        if quiet || reduceMotion { camera = next } else { withAnimation(.easeInOut(duration: 0.7)) { camera = next } }
    }

    private func search() async {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = words
        if let center { request.region = .init(center: center, latitudinalMeters: 40_000, longitudinalMeters: 40_000) }
        found = Array((try? await MKLocalSearch(request: request).start())?.mapItems.prefix(4) ?? [])
        missed = found.isEmpty
    }

    private func keep() {
        guard let center else { return }
        var next = place ?? PocketPlace(name: clean, latitude: 0, longitude: 0)
        next.name = clean; next.kind = picked; next.latitude = center.latitude; next.longitude = center.longitude
        save(next)
        dismiss()
    }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
