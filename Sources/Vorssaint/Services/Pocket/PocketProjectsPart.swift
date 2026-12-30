// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Projects for Zenith Pocket. Every half hour it asks Vercel
/// for the person's own projects, whether each one answers, GitHub for the
/// ideas (open issues) and the year of contributions, and the Mac for work
/// that is nowhere else. The result goes into a box of its own; the state
/// names it by its hash. From the phone it only saves an idea as an issue and
/// pushes a folder it listed itself. Used on the main thread.
final class PocketProjectsPart: PocketPart {
    typealias Rules = PocketProjectsSupport

    /// What is kept between launches.
    private struct Memory: Codable {
        struct Known: Codable {
            var address: String
            var name: String?
            /// The deploy its name was read from.
            var namedAt: Date?
            var status: PocketSites.Site.Status?
            var since: Date?
            var answers: [Int: Int] = [:]
        }
        var sites: [String: Known] = [:]
        var last: PocketProjects?
    }

    private struct Folder {
        var path: String
        var relative: String
        var name: String
        var repo: String?
        var hasRemote: Bool
        var unpushed: Int
        var changed: [String]
        var vercelIDs: Set<String>
    }

    private var context: PocketPartContext?
    private var memory = Memory()
    private var projects: PocketProjects?
    private var folders: [Folder] = []
    private var enabled = false
    private var timer: Timer?
    private var looking = false
    private var again = false
    private var pushing = false
    private var generation = 0
    private var lookedAt: Date?
    private var sentHash: String?
    private var sending: String?
    private var observer: NSObjectProtocol?
    private let checker = PocketSiteChecker()
    private let io = DispatchQueue(label: "id.satuvisual.zenith.pocket.projects", qos: .utility)

    private static var storeURL: URL? { PrivateFileStore.containerURL?.appendingPathComponent("PocketProjects.json") }

    func start(_ context: PocketPartContext) {
        self.context = context
        enabled = Rules.isEnabled()
        if let url = Self.storeURL, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Memory.self, from: data) { memory = saved }
        projects = memory.last
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.preferencesChanged()
        }
        if enabled { publish(); schedule(after: Rules.firstDelay) }
    }

    func stop() {
        generation += 1
        timer?.invalidate(); timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        context = nil
        looking = false; again = false; pushing = false
        sentHash = nil; sending = nil
        checker.invalidate()
    }

    func fill(_ state: inout PocketMacState) { state.projectsHash = enabled ? sentHash : nil }

    func handle(_ command: PocketCommand, id: UUID) -> Bool {
        switch command {
        case .projectsLook:
            guard enabled else { context?.reply(id, false, Rules.off); return true }
            if lookedAt.map({ Date().timeIntervalSince($0) > Rules.lookAgainAfter }) ?? true { look() }
            context?.reply(id, true, nil)
        case .projectIdea(let siteID, let text): keep(text, siteID: siteID, id: id)
        case .pushProject(let path): push(path, id: id)
        default: return false
        }
        return true
    }

    private func preferencesChanged() {
        let next = Rules.isEnabled()
        guard next != enabled else { return }
        enabled = next
        if next { publish(); look() } else { timer?.invalidate(); timer = nil }
        context?.changed()
    }

    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.look() }
        timer.tolerance = max(1, delay * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Looking

    private func look() {
        guard context != nil, enabled else { return }
        guard !looking else { again = true; return }
        looking = true
        let generation = self.generation, known = memory.sites, checker = self.checker, part = PocketWeak(self)
        let token = ZenithSecretStore.read(VercelService.secretName), root = PocketWatchtowerDefaults.folder()
        let queue = io
        Task {
            async let scanned = Self.onQueue(queue) { Self.scan(root) }
            let (found, trouble) = await Self.list(token: token, checker: checker)
            let read = await Self.probeAll(found ?? [], known: known, checker: checker)
            let folders = await scanned
            let links = Self.links(found ?? [], folders: folders)
            let repos = (found ?? []).compactMap { $0.repo ?? links[$0.id]?.repo }
            let github = await Self.onQueue(queue) { Self.askGitHub(repos) }
            let kickoff = await Self.onQueue(queue) { UserDefaults.standard.bool(forKey: PocketDefaults.allowKickoff) ? PocketKickoffRules.folders() : [] }
            DispatchQueue.main.async {
                guard let self = part.value, self.generation == generation else { return }
                self.looking = false
                self.lookedAt = Date()
                self.folders = folders
                self.settle(found, trouble: trouble, read: read, links: links, github: github, kickoff: kickoff)
                self.schedule(after: self.again ? 1 : Rules.interval)
                self.again = false
            }
        }
    }

    private typealias Read = (address: String, name: String?, status: PocketSites.Site.Status, latencyMs: Int?, blocked: Bool)

    private func settle(_ found: [Rules.Project]?, trouble: PocketProjects.Trouble?, read: [String: Read], links: [String: Folder],
                        github: (year: PocketProjects.Year?, repos: [String: Rules.Repo])?, kickoff: [PocketKickoffRules.Folder]) {
        let now = Date()
        var next = projects ?? PocketProjects()
        next.trouble = trouble
        if let found {
            let before = Dictionary(next.sites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var known: [String: Memory.Known] = [:]
            next.sites = found.map { project in
                let look = read[project.id]
                var mine = memory.sites[project.id] ?? .init(address: look?.address ?? project.own.first ?? project.vercel ?? "")
                if let look {
                    mine.address = look.address
                    if let name = look.name { mine.name = name; mine.namedAt = project.deployedAt }
                    let down = look.status == .down || look.status == .paused
                    mine.answers = Rules.recorded(mine.answers, ms: down ? -1 : look.status == .unknown ? nil : max(1, look.latencyMs ?? 1), now: now)
                    if look.status != .unknown {
                        if mine.status != look.status { mine.since = down ? now : nil }
                        mine.status = look.status
                    }
                }
                known[project.id] = mine
                let folder = links[project.id], repo = project.repo ?? folder?.repo, old = before[project.id]
                let hub = repo.flatMap { github?.repos[$0.lowercased()] }
                return PocketProjects.Site(
                    id: project.id, name: mine.name ?? Rules.name(title: nil, slug: project.slug), url: "https://" + mine.address,
                    status: look?.status ?? .unknown, latencyMs: look?.latencyMs, since: mine.since, deployedAt: project.deployedAt, deployState: project.state,
                    addressBlocked: look?.blocked == true ? true : nil, pulse: Rules.pulse(mine.answers, now: now),
                    repo: github == nil ? old?.repo : hub?.takesIdeas == true ? repo : nil,
                    isPublic: github == nil ? old?.isPublic : hub?.isPublic, ideas: github == nil ? old?.ideas ?? [] : hub?.ideas ?? [],
                    folderID: folder.flatMap { mine in kickoff.first { $0.path == mine.path }?.id }, path: folder?.relative,
                    unpushed: folder?.unpushed ?? 0, changedCount: folder?.changed.count ?? 0,
                    changed: (folder?.changed ?? []).prefix(Rules.maximumChanged).map { String($0.suffix(120)) })
            }
            memory.sites = known
            next.checkedAt = now
        }
        next.locals = locals()
        if let year = github?.year { next.year = year }
        take(next)
    }

    private func locals() -> [PocketProjects.Local] {
        folders.filter { $0.unpushed > 0 }.sorted { ($0.hasRemote ? 1 : 0, -$0.unpushed) < ($1.hasRemote ? 1 : 0, -$1.unpushed) }
            .prefix(PocketWatchtowerSupport.maximumListedRepos)
            .map { .init(path: $0.relative, name: $0.name, commits: $0.unpushed, hasRemote: $0.hasRemote) }
    }

    private func take(_ next: PocketProjects) {
        projects = next
        memory.last = next
        if let url = Self.storeURL, let data = try? JSONEncoder().encode(memory) { _ = PrivateFileStore.write(data, to: url) }
        publish()
    }

    /// Into the box when it differs from what's there; the state names it after.
    private func publish() {
        guard let context, enabled, let projects else { return }
        let box = PocketProjectsBox(projects)
        guard box.hash != sentHash, box.hash != sending else { return }
        sending = box.hash
        let link = context.link, id = context.pairing.projectsBoxID, part = PocketWeak(self)
        Task {
            let ok = (try? await link.putBox(id, box)) != nil
            DispatchQueue.main.async {
                guard let self = part.value, self.sending == box.hash else { return }
                self.sending = nil
                guard ok else { return }
                self.sentHash = box.hash
                self.context?.changed()
            }
        }
    }

    // MARK: From the phone

    private func keep(_ text: String, siteID: String, id: UUID) {
        guard enabled else { context?.reply(id, false, Rules.off); return }
        guard let title = PocketProjectsPresentation.idea(text) else { context?.reply(id, false, Rules.empty); return }
        guard let site = projects?.sites.first(where: { $0.id == siteID }) else { context?.reply(id, false, Rules.unknown); return }
        guard let repo = site.repo, Rules.isRepo(repo) else { context?.reply(id, false, Rules.noRepo); return }
        guard let gh = GitHubCLI.installed() else { context?.reply(id, false, Rules.noGitHub); return }
        let generation = self.generation
        io.async { [weak self] in
            let result = Self.gh(gh, Rules.issueArguments(repo: repo, title: title))
            let number = result.status == 0 ? Rules.issueNumber(result.output) : nil
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                guard let number, var next = self.projects, let index = next.sites.firstIndex(where: { $0.id == siteID }) else {
                    self.context?.reply(id, number != nil, number == nil ? Rules.notKept : "Saved in \(site.name).")
                    return
                }
                next.sites[index].ideas.insert(.init(number: number, title: title), at: 0)
                next.sites[index].ideas = Array(next.sites[index].ideas.prefix(Rules.maximumIdeas))
                self.take(next)
                self.context?.reply(id, true, "Saved in \(site.name).")
            }
        }
    }

    private func push(_ relative: String, id: UUID) {
        guard enabled else { context?.reply(id, false, Rules.off); return }
        guard let folder = folders.first(where: { $0.relative == relative }) else { context?.reply(id, false, Rules.unknown); return }
        guard !pushing else { context?.reply(id, false, Rules.busy); return }
        guard let git = GitCLI.executable() else { context?.reply(id, false, Rules.unknown); return }
        pushing = true
        let generation = self.generation
        // The phone hears it has begun: the push itself may take a while.
        context?.reply(id, true, "Your Mac is putting \(folder.name) online.")
        io.async { [weak self] in
            let problem = Self.putOnline(folder, git: git)
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.pushing = false
                // Under an id of its own, the phone reads this one as news.
                self.context?.send(.projects(.init(path: relative, ok: problem == nil, line: problem ?? Rules.safe(folder.name))))
                if problem == nil, let index = self.folders.firstIndex(where: { $0.relative == relative }), var next = self.projects {
                    self.folders[index].unpushed = 0
                    self.folders[index].hasRemote = true
                    next.locals = self.locals()
                    for site in next.sites.indices where next.sites[site].path == relative { next.sites[site].unpushed = 0 }
                    self.take(next)
                }
            }
        }
    }

    private static func remotes(_ git: String, _ path: String) -> [String] { PocketWatchtowerSupport.remotes(run(git, path, PocketWatchtowerSupport.remoteCommand).output) }

    /// nil when all of it is online; else why not. Never forced.
    private static func putOnline(_ folder: Folder, git: String) -> String? {
        let listed = String(decoding: run(git, folder.path, Rules.branchesCommand).output, as: UTF8.self)
        func going(_ remotes: [String]) -> [(name: String, remote: String)] { Rules.branches(listed, remotes: remotes, all: !folder.hasRemote) }
        let first = going(folder.hasRemote ? remotes(git, folder.path) : ["origin"])
        if first.isEmpty { return Rules.nowhere }
        let named = run(git, folder.path, Rules.filesCommand(first.map { $0.name }), timeout: 20, limit: 8 * 1024 * 1024)
        guard named.status == 0, !named.timedOut else { return Rules.failed("") }
        if let file = Rules.secret(in: String(decoding: named.output, as: UTF8.self)) { return Rules.holds(file) }
        if !folder.hasRemote {
            guard let gh = GitHubCLI.installed() else { return Rules.noGitHub }
            let made = self.gh(gh, Rules.createArguments(name: Rules.repositoryName(folder.name), path: folder.path), timeout: Rules.pushTimeout)
            guard made.status == 0 else { return Rules.failed(String(decoding: made.output, as: UTF8.self)) }
        }
        for branch in going(remotes(git, folder.path)) {
            let ahead = run(git, folder.path, Rules.aheadCommand([branch.name]))
            guard ahead.status == 0, (PocketWatchtowerSupport.count(ahead.output) ?? 0) > 0 else { continue }
            let pushed = run(git, folder.path, Rules.pushCommand(branch.name, remote: branch.remote), timeout: Rules.pushTimeout)
            guard pushed.status == 0, !pushed.timedOut else { return Rules.failed(String(decoding: pushed.output, as: UTF8.self)) }
        }
        return nil
    }

    // MARK: Off the main thread

    private static func onQueue<T>(_ queue: DispatchQueue, _ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    private static func list(token: String?, checker: PocketSiteChecker) async -> ([Rules.Project]?, PocketProjects.Trouble?) {
        guard let token else { return (nil, .noToken) }
        let agent = "\(AppInfo.name)/\(AppInfo.version)"
        let team = await checker.load(Rules.userRequest(token: token, userAgent: agent)).flatMap(Rules.defaultTeam)
        guard let data = await checker.load(PocketWatchtowerSupport.vercelProjectsRequest(teamID: team, token: token, userAgent: agent)),
              let all = Rules.projects(from: data) else { return (nil, .noAnswer) }
        return (Rules.current(all), nil)
    }

    private static func probeAll(_ projects: [Rules.Project], known: [String: Memory.Known], checker: PocketSiteChecker) async -> [String: Read] {
        await withTaskGroup(of: (String, Read).self) { group in
            var left = projects[...], out: [String: Read] = [:]
            func add() {
                guard let next = left.popFirst() else { return }
                let mine = known[next.id]
                group.addTask { (next.id, await probe(next, known: mine, checker: checker)) }
            }
            for _ in 0..<Rules.parallelProbes { add() }
            while let (id, read) = await group.next() { out[id] = read; add() }
            return out
        }
    }

    private static func probe(_ project: Rules.Project, known: Memory.Known?, checker: PocketSiteChecker) async -> Read {
        // The address it was first found up at; before that, each in turn.
        let kept = known?.address
        let addresses = project.domains.contains(kept ?? "") ? [kept!] : project.own + [project.vercel].compactMap { $0 }
        var best: Read?
        for address in addresses {
            guard let url = URL(string: "https://" + address) else { continue }
            var own = await checker.probe(url)
            // Once may be the network's hiccup; twice is down.
            if PocketWatchtowerSupport.classify(own) == .down, !own.untrusted {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                own = await checker.probe(url)
            }
            var other: PocketWatchtowerSupport.Probe?
            if own.untrusted, let vercel = project.vercel, vercel != address, let url = URL(string: "https://" + vercel) { other = await checker.probe(url) }
            let reading = Rules.reading(own: own, vercel: other)
            let read: Read = (address, nil, reading.status, reading.latencyMs, reading.blocked)
            if best == nil { best = read }
            if reading.status != .down { best = read; break }
        }
        var read = best ?? (project.vercel ?? "", nil, .unknown, nil, false)
        if read.status == .up || read.status == .slow, known?.name == nil || known?.namedAt != project.deployedAt,
           let url = URL(string: "https://" + (read.blocked ? project.vercel ?? read.address : read.address)) {
            read.name = Rules.name(title: await checker.page(url).flatMap(Rules.title), slug: project.slug)
        }
        return read
    }

    private static func askGitHub(_ repos: [String]) -> (year: PocketProjects.Year?, repos: [String: Rules.Repo])? {
        guard let gh = GitHubCLI.installed() else { return nil }
        var seen = Set<String>()
        return Rules.answer(self.gh(gh, ["api", "graphql", "--raw-field", "query=" + Rules.query(repos.filter { seen.insert($0.lowercased()).inserted })]).output)
    }

    /// Each project's folder on this Mac: linked by Vercel's own note in it,
    /// or a clone of its repository.
    private static func links(_ projects: [Rules.Project], folders: [Folder]) -> [String: Folder] {
        projects.reduce(into: [:]) { out, project in
            out[project.id] = folders.first { $0.vercelIDs.contains(project.id) }
                ?? project.repo.flatMap { repo in folders.first { $0.repo?.lowercased() == repo.lowercased() } }
        }
    }

    private static func scan(_ root: String) -> [Folder] {
        guard let git = GitCLI.executable() else { return [] }
        let manager = FileManager.default
        func children(_ path: String) -> [String]? {
            (try? manager.contentsOfDirectory(atPath: path))?.filter {
                (try? manager.attributesOfItem(atPath: (path as NSString).appendingPathComponent($0)))?[.type] as? FileAttributeType == .typeDirectory
            }
        }
        return PocketWatchtowerSupport.repositories(in: root, children: children, isRepository: { GitRepoLocator.repository(at: $0) != nil }).compactMap { path in
            let status = run(git, path, PocketWatchtowerSupport.statusCommand)
            guard status.status == 0, !status.timedOut else { return nil }
            let remotes = GitRemote.urls(fromConfig: run(git, path, GitCLI.remotesCommand).output)
            // What a push would take (`Rules.branches`), so the number and the button agree.
            let listed = String(decoding: run(git, path, Rules.branchesCommand).output, as: UTF8.self)
            let branches = Rules.branches(listed, remotes: remotes.isEmpty ? ["origin"] : remotes.map { $0.name }, all: remotes.isEmpty).map { $0.name }
            let count = branches.isEmpty ? nil : run(git, path, Rules.aheadCommand(branches))
            let usual = remotes.first { $0.name == "origin" } ?? remotes.first
            // The folder itself and one step down (a "web" folder beside a server).
            let places = [path] + (children(path) ?? []).filter { !$0.hasPrefix(".") && !PocketWatchtowerSupport.skippedFolders.contains($0) }
                .prefix(40).map { (path as NSString).appendingPathComponent($0) }
            let ids = places.compactMap { place -> String? in
                guard let data = manager.contents(atPath: place + "/.vercel/project.json"), data.count < 16_384 else { return nil }
                return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["projectId"] as? String
            }
            return Folder(path: path, relative: PocketWatchtowerSupport.relativePath(path, root: root), name: (path as NSString).lastPathComponent,
                          repo: usual.flatMap { Rules.repo(remote: $0.url) }, hasRemote: !remotes.isEmpty,
                          unpushed: count.flatMap { $0.status == 0 && !$0.timedOut ? PocketWatchtowerSupport.count($0.output) : nil } ?? 0,
                          changed: GitPorcelain.parse(status.output).changes.map(\.path), vercelIDs: Set(ids))
        }
    }

    private static func run(_ git: String, _ root: String, _ command: [String], timeout: TimeInterval = PocketWatchtowerSupport.gitTimeout,
                            limit: Int = GitRunner.maxStatusBytes) -> BoundedProcessRunner.Result {
        BoundedProcessRunner.run("/usr/bin/nice", ["-n", "10", git] + GitCLI.arguments(root, command), timeout: timeout, maxOutputBytes: limit,
                                 environment: GitCLI.environment())
    }

    private static func gh(_ gh: URL, _ arguments: [String], timeout: TimeInterval = Rules.ghTimeout) -> BoundedProcessRunner.Result {
        BoundedProcessRunner.run(gh.path, arguments, timeout: timeout, maxOutputBytes: 4 * 1024 * 1024,
                                 environment: GitCLI.environment(base: GitHubSupport.environment(for: gh)))
    }
}
