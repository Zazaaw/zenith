// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Observation
import PocketKit
import SwiftUI
import UIKit
import UserNotifications

/// Pocket's notifications, all local (`PocketAlerts` decides what and
/// whether): keeps the choices, hands iOS the ones planned ahead, posts
/// news as the Mac is heard, and answers their buttons.
@MainActor
@Observable
final class PocketNotices: NSObject {
    static let shared = PocketNotices()

    private static let settingsKey = "pocketAlerts"
    private static let toldKey = "pocketAlertsTold"
    private static let plannedPrefix = "plan "
    private static let ask = "claude", plain = "plain", once = "once"
    private static let allow = "allow", deny = "deny", clear = "clear", done = "done"

    var settings: PocketAlertSettings {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
            replan()
        }
    }
    private(set) var permission: UNAuthorizationStatus = .notDetermined
    /// Where a tapped notification leads, until the app has gone there.
    var route: PocketAlert.Route?

    @ObservationIgnored private var latest: (state: PocketMacState, heardAt: Date)?
    @ObservationIgnored private var plannedLast: [PocketAlert]?
    @ObservationIgnored private var planning: Task<Void, Never>?

    private override init() {
        settings = UserDefaults.standard.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(PocketAlertSettings.self, from: $0) } ?? PocketAlertSettings()
        super.init()
    }

    private var center: UNUserNotificationCenter { .current() }

    /// At every launch, before iOS hands over a tap.
    func setUp() {
        center.delegate = self
        let open = UNNotificationAction(identifier: "open", title: "Open Pocket", options: .foreground)
        let clear = UNNotificationAction(identifier: Self.clear, title: "Clear")
        let allow = UNNotificationAction(identifier: Self.allow, title: "Allow", options: .authenticationRequired,
                                         icon: UNNotificationActionIcon(systemImageName: "faceid"))
        let deny = UNNotificationAction(identifier: Self.deny, title: "Deny", options: .destructive,
                                        icon: UNNotificationActionIcon(systemImageName: "xmark"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.ask, actions: [allow, deny, clear], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.plain, actions: [open, clear], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.once, actions: [UNNotificationAction(identifier: Self.done, title: "That's done"), clear], intentIdentifiers: []),
        ])
    }

    /// On opening: whether iOS lets Pocket tell, asked for once it's paired.
    func opened(paired: Bool) async {
        permission = await Self.status()
        guard paired, permission == .notDetermined, !PocketDemo.isOn else { return }
        #if DEBUG
        guard !PocketShots.isOn else { return }
        #endif
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        permission = await Self.status()
        replan()
    }

    nonisolated private static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: Hearing the Mac

    func heard(_ state: PocketMacState, heardAt: Date) {
        latest = (state, heardAt)
        replan()
        // An old box is no news, only numbers for the recaps.
        guard Date().timeIntervalSince(heardAt) < PocketAlerts.fresh else { return }
        let told = Set(UserDefaults.standard.stringArray(forKey: Self.toldKey) ?? [])
        let news = PocketAlerts.news(state, told: told, settings: settings, now: Date())
        if news.told != told { UserDefaults.standard.set(news.told.sorted(), forKey: Self.toldKey) }
        if !news.withdraw.isEmpty { center.removeDeliveredNotifications(withIdentifiers: news.withdraw) }
        for alert in news.post { center.add(UNNotificationRequest(identifier: alert.id, content: content(alert), trigger: nil)) }
    }

    /// Unpaired: nothing left to tell.
    func forget() {
        latest = nil
        plannedLast = nil
        UserDefaults.standard.removeObject(forKey: Self.toldKey)
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    /// A button pressed while Pocket was closed never reached the Mac.
    func didNotArrive() {
        let content = UNMutableNotificationContent()
        content.title = "That didn't reach your Mac"
        content.body = "Open Pocket to try again."
        content.sound = .default
        content.categoryIdentifier = Self.plain
        content.userInfo = ["route": PocketAlert.Route.claude.rawValue]
        center.add(UNNotificationRequest(identifier: "didNotArrive", content: content, trigger: nil))
    }

    // MARK: Planned ahead

    /// Hands iOS everything it can hold already, when any of it changed.
    private func replan() {
        guard !PocketDemo.isOn, PairingStore.load() != nil else { return }
        let mac = latest ?? WidgetVault.load()?.mac.map { ($0.state, $0.heardAt) }
        let plan = PocketAlerts.planned(mac?.state, heardAt: mac?.heardAt, settings: settings,
                                        appExpiresAt: PhoneBattery.appExpiresAt, now: Date())
        guard plan != plannedLast else { return }
        plannedLast = plan
        let before = planning
        planning = Task {
            await before?.value
            let calendar = Calendar.current
            let ids = Set(plan.map { Self.plannedPrefix + $0.id })
            let waiting = await Self.waiting()
            center.removePendingNotificationRequests(withIdentifiers: waiting.filter { $0.hasPrefix(Self.plannedPrefix) && !ids.contains($0) })
            for alert in plan {
                guard let at = alert.at else { continue }
                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at), repeats: false)
                try? await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: Self.plannedPrefix + alert.id, content: content(alert), trigger: trigger))
            }
        }
    }

    /// What a module plans on its own takes the place of what it planned before.
    /// The first one asks iOS for permission.
    func plan(_ group: String, _ nudges: [PocketNudge]) {
        guard !PocketDemo.isOn else { return }
        let before = planning, prefix = group + " "
        planning = Task {
            await before?.value
            let ids = Set(nudges.map { prefix + $0.id })
            center.removePendingNotificationRequests(withIdentifiers: await Self.waiting().filter { $0.hasPrefix(prefix) && !ids.contains($0) })
            guard !nudges.isEmpty else { return }
            if await Self.status() == .notDetermined { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            permission = await Self.status()
            for nudge in nudges {
                let content = UNMutableNotificationContent()
                content.title = nudge.title; content.body = nudge.body; content.sound = .default
                content.threadIdentifier = group; content.categoryIdentifier = Self.plain; content.userInfo = ["route": nudge.route.rawValue]
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: nudge.at)
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: prefix + nudge.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
    }

    /// Says something right now, for a module that was just woken. `rule` puts
    /// a button on it that ends the reminder; `link` opens when it's tapped.
    func say(_ group: String, id: String, title: String, body: String, route: PocketAlert.Route, link: String? = nil, rule: String? = nil) async {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default; content.interruptionLevel = .active
        content.threadIdentifier = group; content.categoryIdentifier = rule == nil ? Self.plain : Self.once
        var info = ["route": route.rawValue]
        info["link"] = link; info["rule"] = rule
        content.userInfo = info
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(group) now \(id)", content: content, trigger: nil))
    }

    nonisolated private static func waiting() async -> [String] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
    }

    private func content(_ alert: PocketAlert) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.threadIdentifier = alert.kind.rawValue
        content.categoryIdentifier = alert.questionID == nil ? Self.plain : Self.ask
        var info = ["route": alert.route.rawValue]
        info["question"] = alert.questionID
        content.userInfo = info
        if let picture = alert.picture, let file = drawn(picture, at: alert.at ?? Date()),
           let attachment = try? UNNotificationAttachment(identifier: picture.rawValue, url: file) {
            content.attachments = [attachment]
        }
        return content
    }

    /// The recap's picture, drawn as the Recap page draws it.
    private func drawn(_ picture: PocketAlert.Picture, at: Date) -> URL? {
        guard let state = latest?.state ?? WidgetVault.load()?.mac?.state else { return nil }
        let scheme: ColorScheme = ThemeChoice(rawValue: UserDefaults.standard.string(forKey: ThemeChoice.key) ?? "")?.scheme
            ?? (UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light)
        guard let image = RecapPicture.image(picture, state: state, at: at, scheme: scheme), let png = image.pngData() else { return nil }
        let file = URL.temporaryDirectory.appending(path: "recap-\(picture.rawValue)-\(UUID().uuidString).png")
        return (try? png.write(to: file)) == nil ? nil : file
    }

    // MARK: Pressed

    private func pressed(_ action: String, route: PocketAlert.Route?, question: String?, link: String?, rule: String?) async {
        switch action {
        case Self.allow, Self.deny:
            guard let question else { return }
            let task = UIApplication.shared.beginBackgroundTask(withName: "answer")
            await PocketFollow.shared.answer(question, allow: action == Self.allow)
            UIApplication.shared.endBackgroundTask(task)
        case Self.clear, UNNotificationDismissActionIdentifier:
            break
        case Self.done:
            if let rule { PlacesStore.shared.change { $0.did(rule) } }
        default:
            if let url = link.flatMap(URL.init(string:)) { _ = await UIApplication.shared.open(url) } else { self.route = route }
        }
    }
}

/// iOS calls these off the main thread and expects its completion on it: the
/// async versions of these methods complete elsewhere, which crashes.
extension PocketNotices: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Open, Pocket already shows Claude's question itself.
        let claude = notification.request.content.threadIdentifier == PocketAlertSettings.Kind.claude.rawValue
        done(claude ? [] : [.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let route = (info["route"] as? String).flatMap(PocketAlert.Route.init), question = info["question"] as? String, link = info["link"] as? String, rule = info["rule"] as? String
        let action = response.actionIdentifier
        let finish = Finish(call: done)
        Task { @MainActor in
            await self.pressed(action, route: route, question: question, link: link, rule: rule)
            finish.call()
        }
    }

    private struct Finish: @unchecked Sendable { let call: () -> Void }
}
