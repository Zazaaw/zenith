// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import MapKit
import PocketKit
import SwiftUI

/// Places: a tilted map of the few places that matter, a day to try on it,
/// and what it says at each.
struct PlacesView: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    typealias Words = PocketPlacesPresentation
    enum Sheet: Identifiable {
        case rule(PocketPlaceRule?), pin(PocketPlace.Kind, turnOn: String?), place(PocketPlace)
        var id: String { switch self { case .rule(let r): "rule" + (r?.id ?? ""); case .pin(let k, _): "pin" + k.rawValue; case .place(let p): "place" + p.id } }
    }

    @State private var store = PlacesStore.shared
    @State private var sheet: Sheet?
    @State private var at = 0.0
    @State private var playing: Task<Void, Never>?
    @State private var note: PocketPlacesNote?

    private var places: PocketPlaces { store.places }

    var body: some View {
        let words = Words.hero(places, allowed: store.allowed), day = places.day()
        QuietPage(title: "Places", bold: words.bold, rest: words.rest) {
            if store.allowed { QuietButton(title: places.places.isEmpty ? "Pin your first place" : "Add a reminder", symbol: places.places.isEmpty ? "mappin" : "plus", primary: true) { sheet = places.places.isEmpty ? .pin(.home, turnOn: "ac") : .rule(nil) } }
            else { QuietButton(title: "Open Settings", symbol: "gearshape", primary: true) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } }
        } content: {
            city(day).padding(.top, 28).blurFade(index: 2)
            if !day.moments.isEmpty { trial(day).padding(.top, 18).blurFade(index: 3) }
            QuietHeading("What it remembers")
            VStack(spacing: 18) { ForEach(places.rules) { row($0) } }.blurFade(index: 4)
            if !places.places.isEmpty {
                QuietHeading("Where")
                VStack(spacing: 18) { ForEach(places.places) { spot($0) } }
                QuietButton(title: "Pin another place", symbol: "mappin") { sheet = .pin(.other, turnOn: nil) }.padding(.top, 24)
            }
        }
        .animation(Motion.respecting(reduceMotion, Motion.spring), value: places.rules)
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .rule(let rule): PlaceRuleSheet(places: places, rule: rule, keep: { rule in store.change { $0.keep(rule) }; model.show("Saved", ok: true) },
                                                     remove: { id in store.change { $0.rules.removeAll { $0.id == id } } }, pin: { pinned($0) })
                case .pin(let kind, let rule): PlacePinSheet(place: nil, kind: kind) { place in pinned(place); if let rule { store.change { turn(rule, on: true, in: &$0) } } }
                case .place(let place): PlacePinSheet(place: place, kind: place.kind, save: pinned) { store.change { $0.unpin(place.id) } }
                }
            }
            .environment(model)
        }
        .onDisappear { playing?.cancel() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PocketShots.places)) { ask in
            switch ask.object as? String {
            case "add": sheet = .rule(nil)
            case "pin": sheet = .pin(.other, turnOn: nil)
            case "note": move(to: 0.3, day)
            case "none": note = nil; at = 0; store.change { $0 = PocketPlaces() }
            case "full": store.change { $0 = PocketDemo.places }
            default: sheet = nil
            }
        }
        #endif
    }

    // MARK: What happens

    private func pinned(_ place: PocketPlace) {
        store.change { $0.pin(place) }
        Haptics.success()
        model.show("\(place.name) is on the map", ok: true)
    }

    private func turn(_ id: String, on: Bool, in places: inout PocketPlaces) {
        guard let index = places.rules.firstIndex(where: { $0.id == id }) else { return }
        places.rules[index].on = on
    }

    private func move(to next: Double, _ day: PocketPlaces.Day) {
        let before = at
        at = next
        guard next > before, let hit = day.moments.last(where: { $0.at > before && $0.at <= next }), let place = places.place(hit.rule.place) else {
            if next < before { withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { note = nil } }
            return
        }
        Haptics.soft()
        withAnimation(Motion.respecting(reduceMotion, Motion.spring)) { note = .init(rule: hit.rule, place: place.name, minute: hit.minute) }
    }

    private func play(_ day: PocketPlaces.Day) {
        if playing != nil { stop(); return }
        if at >= day.end - 0.05 { at = 0; note = nil }
        playing = Task {
            // Slow by a stop, where the reminders are; quicker on the way.
            while !Task.isCancelled, at < day.end {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled else { return }
                let part = at.truncatingRemainder(dividingBy: 1)
                move(to: min(day.end, at + (part < 0.24 || part > 0.88 ? 0.0032 : 0.009)), day)
            }
            playing = nil
        }
    }
    private func stop() { playing?.cancel(); playing = nil }

    // MARK: The map

    private func city(_ day: PocketPlaces.Day) -> some View {
        PlacesMap(places: places.places, day: day, at: at) { sheet = .place($0) }
            .frame(height: 316)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay(alignment: .top) {
                if let note {
                    HStack(spacing: 12) {
                        QuietSign(symbol: note.rule.symbol)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.rule.text).font(K.sans(15, bold: true)).lineLimit(2)
                            Text(note.minute.map { "\(note.place), \(Words.hour($0))" } ?? note.place).font(K.sans(13)).foregroundStyle(K.muted)
                        }
                        Spacer(minLength: 4)
                        QuietButton(title: note.rule.done, primary: true, height: 44) { withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { self.note = nil } }
                    }
                    .padding(10).background(K.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous)).padding(10)
                    .id(note.rule.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }
            }
    }

    private func trial(_ day: PocketPlaces.Day) -> some View {
        HStack(spacing: 14) {
            Button { play(day) } label: { RoundSymbol(symbol: playing == nil ? "play.fill" : "pause.fill") }.pressable().accessibilityLabel(playing == nil ? "Play the day" : "Pause")
            VStack(spacing: 6) {
                HStack { Text("Try a day").font(K.sans(15)); Spacer(); Text(day.label(at)).font(K.sans(15, bold: true)).monospacedDigit().contentTransition(.opacity) }
                QuietSlider(value: Binding(get: { at / day.end }, set: { stop(); move(to: $0 * day.end, day) }), label: "Time of day", said: day.label(at))
            }
        }
    }

    // MARK: The rows

    private func row(_ rule: PocketPlaceRule) -> some View {
        HStack(spacing: 12) {
            Button { sheet = rule.place == nil ? .pin(rule.kind, turnOn: rule.id) : .rule(rule) } label: {
                HStack(spacing: 12) {
                    QuietSign(symbol: rule.symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.text).font(K.sans(16, bold: true)).multilineTextAlignment(.leading)
                        Text(Words.when(rule, in: places)).font(K.sans(14)).foregroundStyle(K.muted)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            Toggle(rule.text, isOn: Binding(get: { rule.on }, set: { on in
                Haptics.select()
                if on, rule.place == nil { sheet = .pin(rule.kind, turnOn: rule.id) } else { store.change { turn(rule.id, on: on, in: &$0) } }
            })).labelsHidden().tint(K.leafDeep)
        }
    }

    private func spot(_ place: PocketPlace) -> some View {
        Button { sheet = .place(place) } label: {
            HStack(spacing: 12) {
                QuietSign(symbol: place.kind.symbol)
                Text(place.name).font(K.sans(16, bold: true))
                Spacer()
                if let minute = places.usual(place.id, leaving: false) { Text("Usually \(Words.hour(minute))").font(K.sans(14)).foregroundStyle(K.muted) }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(K.faint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct PocketPlacesNote: Equatable { var rule: PocketPlaceRule; var place: String; var minute: Int? }

/// The map, tilted, with buildings where Apple has them. It leans in while a day plays.
private struct PlacesMap: View {
    let places: [PocketPlace]
    let day: PocketPlaces.Day
    let at: Double
    let open: (PocketPlace) -> Void
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom, .rotate, .pitch]) {
            ForEach(places) { place in
                MapCircle(center: place.coordinate, radius: max(place.radius, reach * 0.05)).foregroundStyle(K.leafDeep.opacity(0.18)).stroke(K.leafDeep.opacity(0.7), lineWidth: 1)
            }
            if day.stops.count > 1 {
                MapPolyline(coordinates: day.line.map { .init(latitude: $0.latitude, longitude: $0.longitude) }).stroke(Self.way, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.1, 11]))
            }
            ForEach(places) { place in
                Annotation("", coordinate: place.coordinate, anchor: .bottom) { PlacePin(symbol: place.kind.symbol, name: place.name).onTapGesture { open(place) } }.annotationTitles(.hidden)
            }
            if day.stops.count > 0, let spot = day.position(at) {
                Annotation("", coordinate: .init(latitude: spot.latitude, longitude: spot.longitude), anchor: .center) {
                    Circle().fill(Self.way).frame(width: 15, height: 15).padding(4).background(.white, in: Circle()).shadow(color: .black.opacity(0.25), radius: 3, y: 1).accessibilityHidden(true)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .onAppear { frame() }
        .onChange(of: places) { withAnimation(.easeInOut(duration: 0.8)) { frame() } }
        .onChange(of: at) { follow() }
    }

    private static let way = Color(red: 0.12, green: 0.34, blue: 0.80)
    private var middle: CLLocationCoordinate2D {
        let lat = places.map(\.latitude), lon = places.map(\.longitude)
        return .init(latitude: ((lat.min() ?? 0) + (lat.max() ?? 0)) / 2, longitude: ((lon.min() ?? 0) + (lon.max() ?? 0)) / 2)
    }
    /// Metres from one end of the places to the other.
    private var reach: Double {
        let lat = places.map(\.latitude), lon = places.map(\.longitude)
        guard let a = lat.min(), let b = lat.max(), let c = lon.min(), let d = lon.max() else { return 600 }
        return max(600, CLLocation(latitude: a, longitude: c).distance(from: CLLocation(latitude: b, longitude: d)))
    }
    private func frame() {
        guard !places.isEmpty else { camera = .automatic; return }
        camera = .camera(MapCamera(centerCoordinate: middle, distance: reach * 3.1, heading: 0, pitch: 52))
    }
    private func follow() {
        guard let spot = day.position(at), day.stops.count > 1 else { return }
        // In by the first tenth of the day, out again over the last.
        let edge = min(1, min(at, day.end - at) / 0.35), near = max(0, edge * edge * (3 - 2 * edge)), wide = reach * 3.1, close = max(1200, reach * 1.7)
        let center = CLLocationCoordinate2D(latitude: middle.latitude + (spot.latitude - middle.latitude) * near, longitude: middle.longitude + (spot.longitude - middle.longitude) * near)
        camera = .camera(MapCamera(centerCoordinate: center, distance: wide + (close - wide) * near, heading: 0, pitch: 52 + 8 * near))
    }
}

/// A place on the map: its sign in a green dot, its name under it.
struct PlacePin: View {
    let symbol: String
    let name: String
    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).frame(width: 42, height: 42).background(K.leafDeep, in: Circle()).shadow(color: .black.opacity(0.22), radius: 6, y: 4)
            if !name.isEmpty { Text(name).font(K.sans(13, bold: true)).foregroundStyle(K.fg).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 24).background(K.card, in: Capsule()) }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

extension PocketPlace {
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}
extension PocketPlace.Kind {
    var symbol: String { switch self { case .home: "house.fill"; case .office: "building.2.fill"; case .laundry: "washer.fill"; case .shop: "basket.fill"; case .other: "mappin" } }
}
extension PocketPlaceRule {
    var symbol: String { switch id { case "ac": "fan.fill"; case "clock": "checkmark.square.fill"; case "rain": "cloud.rain.fill"; case "laundry": "washer.fill"; default: link == nil ? "bell.fill" : "link" } }
}
// Dibuat oleh Faiz Hazim Hawari · skill-ui-ux
