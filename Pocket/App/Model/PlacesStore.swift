// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import CoreLocation
import Observation
import PocketKit
import UIKit

/// The places and their reminders, on this iPhone only. iOS watches the
/// circles itself and wakes Pocket when one is crossed, closed or not.
@MainActor
@Observable
final class PlacesStore: NSObject {
    static let shared = PlacesStore()

    private(set) var places: PocketPlaces
    private(set) var permission: CLAuthorizationStatus = .notDetermined
    /// Where this iPhone is, asked for only while a place is being pinned.
    private(set) var here: CLLocationCoordinate2D?
    var allowed: Bool { PocketDemo.isOn || permission == .authorizedAlways || permission == .notDetermined }

    @ObservationIgnored private var manager: CLLocationManager?
    private static var file: URL { URL.applicationSupportDirectory.appending(path: "places.json") }

    private override init() {
        places = PocketDemo.isOn ? PocketDemo.places : (try? JSONDecoder().decode(PocketPlaces.self, from: Data(contentsOf: Self.file))) ?? PocketPlaces()
        super.init()
    }

    /// At every launch, also when iOS started Pocket for a crossing: without a
    /// manager listening, the crossing would be lost.
    func start() {
        guard !PocketDemo.isOn, !places.places.isEmpty else { return }
        ready()
        watch()
    }

    private func ready() {
        guard manager == nil, !PocketDemo.isOn else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        self.manager = manager
        permission = manager.authorizationStatus
    }

    func change(_ edit: (inout PocketPlaces) -> Void) {
        edit(&places)
        save()
        guard !PocketDemo.isOn else { return }
        if !places.places.isEmpty { ready() }
        watch()
        // iOS asks for "Always" only after "While Using" was allowed.
        if places.rules.contains(where: { $0.on && $0.place != nil }), permission == .authorizedWhenInUse { manager?.requestAlwaysAuthorization() }
    }

    private func save() {
        guard !PocketDemo.isOn, let data = try? JSONEncoder().encode(places) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Only the places a reminder needs are watched, plus none twice.
    private func watch() {
        guard let manager, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let wanted = Set(places.rules.filter(\.on).compactMap(\.place))
        for region in manager.monitoredRegions where !wanted.contains(region.identifier) { manager.stopMonitoring(for: region) }
        for place in places.places where wanted.contains(place.id) {
            let region = CLCircularRegion(center: .init(latitude: place.latitude, longitude: place.longitude), radius: min(place.radius, manager.maximumRegionMonitoringDistance), identifier: place.id)
            if let known = manager.monitoredRegions.first(where: { $0.identifier == place.id }) as? CLCircularRegion, known.center.latitude == place.latitude, known.center.longitude == place.longitude { continue }
            manager.startMonitoring(for: region)
        }
    }

    /// Finds this iPhone, for the pin.
    func find() {
        guard !PocketDemo.isOn else { return }
        ready()
        if permission == .notDetermined { manager?.requestWhenInUseAuthorization() } else { manager?.requestLocation() }
    }

    // MARK: Crossing

    private func crossed(_ id: String, leaving: Bool) {
        let due = places.crossed(id, leaving: leaving, at: Date())
        save()
        guard !due.isEmpty, let place = places.place(id) else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "place")
        Task {
            for rule in due {
                var body = place.name
                if rule.rain {
                    guard let words = await Self.rain(at: place) else { continue }
                    body = words
                }
                await PocketNotices.shared.say("places", id: rule.id, title: rule.text, body: body, route: .places, link: rule.link, rule: rule.once ? rule.id : nil)
            }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private static func rain(at place: PocketPlace) async -> String? {
        guard let url = PocketPlacesPresentation.rainAddress(latitude: place.latitude, longitude: place.longitude) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Pocket", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return PocketPlacesPresentation.rain(data, now: Date())
    }
}

/// iOS calls these on the thread that made the manager, which is the main one.
extension PlacesStore: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        MainActor.assumeIsolated { crossed(id, leaving: false) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        MainActor.assumeIsolated { crossed(id, leaving: true) }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            let before = permission
            permission = status
            if before == .notDetermined, status == .authorizedWhenInUse || status == .authorizedAlways { self.manager?.requestLocation() }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last?.coordinate else { return }
        MainActor.assumeIsolated { here = last }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
