// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Observation
import PocketKit

/// Projects as the Mac last told it (kept on disk, so the page shows at
/// once), what is on its way there, and the ideas marked for tonight.
@MainActor
@Observable
final class ProjectsStore {
    static let shared = ProjectsStore()

    private(set) var projects: PocketProjects?
    private(set) var hash: String?
    /// Folders being put online right now, by path.
    private(set) var pushing: Set<String> = []
    /// Folders put online while the page is open: they stay in the list, said to be safe.
    private(set) var saved: [PocketProjects.Local] = []
    /// Ideas on their way to GitHub, by site, until the Mac lists them.
    private(set) var fresh: [String: [String]] = [:]
    private(set) var tonight: [PocketNightIdea] = [] { didSet { keepTonight() } }
    /// Ideas handed to the Mac, until it says it took each.
    @ObservationIgnored private var handed: [PocketNightIdea] = []

    private static let tonightKey = "pocket.projects.tonight"
    /// The Mac gives a push three minutes; past this its answer was lost.
    private static let pushTimeout: TimeInterval = 200

    private init() {
        guard !PocketDemo.isOn else { return }
        if let box = Self.load() { projects = box.projects; hash = box.hash }
        if let data = UserDefaults.standard.data(forKey: Self.tonightKey) { tonight = (try? JSONDecoder().decode([PocketNightIdea].self, from: data)) ?? [] }
    }

    func take(_ box: PocketProjectsBox) {
        projects = box.projects
        hash = box.hash
        for (id, titles) in fresh {
            let known = Set(box.projects.sites.first { $0.id == id }?.ideas.map(\.title) ?? [])
            fresh[id] = titles.filter { !known.contains($0) }
        }
        // An idea closed on GitHub isn't for tonight anymore.
        tonight.removeAll { idea in
            box.projects.sites.first { $0.id == idea.siteID }.map { site in !site.ideas.contains { $0.number == idea.number } } ?? false
        }
        if !PocketDemo.isOn, let data = try? JSONEncoder().encode(box) {
            try? data.write(to: Self.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func forget() {
        projects = nil; hash = nil; pushing = []; saved = []; fresh = [:]; tonight = []; handed = []
        try? FileManager.default.removeItem(at: Self.url)
        SiteShots.shared.forget()
    }

    // MARK: Pushing

    /// The folders with work only on the Mac, and those just saved.
    var locals: [PocketProjects.Local] {
        let open = projects?.locals ?? []
        return saved.filter { done in !open.contains { $0.path == done.path } } + open
    }

    func isSaved(_ path: String) -> Bool { !pushing.contains(path) && saved.contains { $0.path == path } }

    func pushStarted(_ path: String) {
        pushing.insert(path)
        saved.removeAll { $0.path == path }
        Task {
            try? await Task.sleep(for: .seconds(Self.pushTimeout))
            pushing.remove(path)
        }
    }

    func pushEnded(_ path: String, ok: Bool) {
        pushing.remove(path)
        if ok, let local = projects?.locals.first(where: { $0.path == path }) { saved.append(local) }
    }

    func pageClosed() { saved = [] }

    // MARK: Ideas

    func ideaSent(_ title: String, siteID: String) { fresh[siteID, default: []].insert(title, at: 0) }
    func ideaRefused(_ title: String, siteID: String) { fresh[siteID]?.removeAll { $0 == title } }

    func isTonight(_ idea: PocketProjects.Idea, of site: PocketProjects.Site) -> Bool { tonight.contains { $0.siteID == site.id && $0.number == idea.number } }

    /// Marks an idea for tonight, or takes it off; true when it's on now.
    @discardableResult
    func toggleTonight(_ idea: PocketProjects.Idea, of site: PocketProjects.Site) -> Bool {
        guard let folder = site.folderID else { return false }
        if isTonight(idea, of: site) { tonight.removeAll { $0.siteID == site.id && $0.number == idea.number }; return false }
        tonight.append(PocketNightIdea(siteID: site.id, site: site.name, folderID: folder, number: idea.number, title: idea.title))
        return true
    }

    func remove(_ idea: PocketNightIdea) { tonight.removeAll { $0.id == idea.id } }

    func handOver() -> [PocketNightIdea] { handed = tonight; tonight = []; return handed }

    /// The Mac took a task, or didn't: then it goes back on the list.
    func answered(task: String, ok: Bool) {
        guard let index = handed.firstIndex(where: { $0.task.trimmingCharacters(in: .whitespacesAndNewlines) == task }) else { return }
        let idea = handed.remove(at: index)
        if !ok { tonight.append(idea) }
    }

    private func keepTonight() {
        guard !PocketDemo.isOn else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(tonight), forKey: Self.tonightKey)
    }

    // MARK: On disk

    private static var url: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pocket-projects.json") }
    private static func load() -> PocketProjectsBox? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PocketProjectsBox.self, from: $0) }
    }
}

/// What the page asks of the Mac.
extension PocketModel {
    /// Looks again, quietly: nothing is said when the Mac is out of reach.
    func lookAtProjects() { if canControl() { send(.projectsLook) } }

    @discardableResult
    func saveIdea(_ text: String, for site: PocketProjects.Site) -> Bool {
        guard let title = PocketProjectsPresentation.idea(text), send(.projectIdea(siteID: site.id, text: title)) else { return false }
        ProjectsStore.shared.ideaSent(title, siteID: site.id)
        return true
    }

    func putOnline(_ path: String) {
        guard !ProjectsStore.shared.pushing.contains(path), send(.pushProject(path: path)) else { return }
        ProjectsStore.shared.pushStarted(path)
    }

    /// Tonight's ideas onto Kickoff's queue, with the Mac kept awake for them.
    func goodNight() async {
        setOvernight(true)
        for idea in ProjectsStore.shared.handOver() {
            // Kept in order: the queue runs them as they came.
            try? await Task.sleep(for: .milliseconds(350))
            let task = idea.task.trimmingCharacters(in: .whitespacesAndNewlines)
            if !send(.claudeStart(projectID: idea.folderID, text: task, queue: true, photoSlot: nil)) { ProjectsStore.shared.answered(task: task, ok: false) }
        }
    }
}
