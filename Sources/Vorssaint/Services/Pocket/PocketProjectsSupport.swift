// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Projects on plain values: which of the person's Vercel
/// projects count, under which address and name; a day of answers in half
/// hours; what GitHub said; and what may be pushed. Nothing here reaches the
/// network or runs git.
enum PocketProjectsSupport {
    /// Bool, default true.
    static let enabledKey = "zenithPocketProjects"
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: enabledKey) as? Bool ?? true }

    /// One look per bar of the day's chart: gentle on the sites' own limits.
    static let interval: TimeInterval = 30 * 60
    static let firstDelay: TimeInterval = 20
    /// The phone's page opening looks again only when the last look is older.
    static let lookAgainAfter: TimeInterval = 3 * 60
    static let maximumSites = 40
    static let maximumIdeas = 20
    static let maximumChanged = 12
    static let parallelProbes = 6
    static let ghTimeout: TimeInterval = 30
    static let pushTimeout: TimeInterval = 180
    /// An older project of the same repository is a leftover once the newer
    /// one has been deployed this much later.
    static let leftoverAfter: TimeInterval = 30 * 86_400

    // MARK: Vercel

    struct Project: Equatable {
        var id: String
        var slug: String
        var domains: [String]
        var deployedAt: Date
        var state: String?
        var repo: String?
        /// Its own addresses, the shortest first, without the "www." twin.
        var own: [String] {
            let custom = domains.filter { !$0.hasSuffix(".vercel.app") }
            return custom.filter { !$0.hasPrefix("www.") || !custom.contains(String($0.dropFirst(4))) }
                .sorted { ($0.count, $0) < ($1.count, $1) }
        }
        var vercel: String? { domains.filter { $0.hasSuffix(".vercel.app") }.min { ($0.count, $0) < ($1.count, $1) } }
    }

    static func userRequest(token: String, userAgent: String) -> URLRequest {
        VercelSupport.request("v2/user", token: token, userAgent: userAgent)
    }

    /// The account's own team, so nobody else's projects are listed.
    static func defaultTeam(from data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { ($0["user"] as? [String: Any])?["defaultTeamId"] as? String }
    }

    static func projects(from data: Data) -> [Project]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["projects"] as? [[String: Any]],
              let hosted = PocketWatchtowerSupport.vercelProjects(from: data) else { return nil }
        var repos: [String: String] = [:], live: Set<String> = []
        for project in list {
            guard let id = project["id"] as? String else { continue }
            if let link = project["link"] as? [String: Any], link["type"] as? String == "github",
               let owner = link["org"] as? String, let name = link["repo"] as? String, isRepo(owner + "/" + name) { repos[id] = owner + "/" + name }
            if (project["targets"] as? [String: Any])?["production"] is [String: Any] { live.insert(id) }
        }
        return hosted.compactMap { site in
            guard live.contains(site.id), let at = site.deployedAt else { return nil }
            return Project(id: site.id, slug: site.name, domains: site.domains, deployedAt: at, state: site.deployState, repo: repos[site.id])
        }
    }

    /// The newest first, without leftovers: a project whose address a newer
    /// one took, or an old one of a repository that lives on under another.
    static func current(_ projects: [Project]) -> [Project] {
        var taken = Set<String>(), repos: [String: Date] = [:], out: [Project] = []
        for project in projects.sorted(by: { ($0.deployedAt, $1.id) > ($1.deployedAt, $0.id) }) {
            let own = Set(project.own)
            defer { taken.formUnion(own) }
            if !own.isDisjoint(with: taken) { continue }
            if let repo = project.repo {
                if let newer = repos[repo], newer.timeIntervalSince(project.deployedAt) > leftoverAfter { continue }
                repos[repo] = max(repos[repo] ?? .distantPast, project.deployedAt)
            }
            out.append(project)
        }
        return Array(out.prefix(maximumSites))
    }

    // MARK: Names

    static func title(inPage html: String) -> String? {
        guard let match = html.range(of: #"(?is)<title[^>]*>(.*?)</title>"#, options: .regularExpression) else { return nil }
        var text = html[match].replacingOccurrences(of: #"(?s)<[^>]+>"#, with: "", options: .regularExpression)
        for (code, character) in ["&amp;": "&", "&#x27;": "'", "&#39;": "'", "&quot;": "\"", "&nbsp;": " ", "&ndash;": "–", "&mdash;": "—", "&middot;": "·"] {
            text = text.replacingOccurrences(of: code, with: character)
        }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    private static let plainTitles: Set<String> = ["home", "beranda", "login", "sign in", "masuk", "dashboard", "index", "vite app", "vite + react",
                                                   "vite + react + ts", "create next app", "react app", "untitled", "document", "portfolio", "admin"]

    /// A short name: the part of the page's title that names the site, or the
    /// project's own name made readable.
    static func name(title: String?, slug: String) -> String {
        let parts = (title ?? "").replacingOccurrences(of: #"\s*(\||·|•|–|—|: |\s-\s)\s*"#, with: "\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let fitting = parts.filter { (2...22).contains($0.count) && !plainTitles.contains($0.lowercased()) }
        let letters = key(slug)
        // The part that sounds like the project wins over a tagline.
        if let same = fitting.first(where: { letters.contains(key($0)) || key($0).contains(letters) }) { return same }
        if parts.count > 1 || fitting.count == parts.count, let first = fitting.first { return first }
        return slug.split(whereSeparator: { "-_.".contains($0) }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private static func key(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    // MARK: Answers through a day

    static func slot(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / interval) }

    /// The last day up to `now`, oldest first; 0 where nobody looked.
    static func pulse(_ answers: [Int: Int], now: Date) -> [Int] {
        let last = slot(now)
        return (0..<PocketProjects.pulseSlots).map { answers[last - PocketProjects.pulseSlots + 1 + $0] ?? 0 }
    }

    static func recorded(_ answers: [Int: Int], ms: Int?, now: Date) -> [Int: Int] {
        let last = slot(now)
        var out = answers.filter { $0.key > last - PocketProjects.pulseSlots && $0.key <= last }
        if let ms { out[last] = ms }
        return out
    }

    /// What one look found, from the site's own address and (when that
    /// failed) its vercel.app one. Only an untrusted certificate, with the
    /// site itself up, reads as this Mac's network being in the way.
    static func reading(own: PocketWatchtowerSupport.Probe, vercel: PocketWatchtowerSupport.Probe?)
        -> (status: PocketSites.Site.Status, latencyMs: Int?, blocked: Bool) {
        let status = PocketWatchtowerSupport.classify(own)
        if status == .down, own.untrusted, let vercel {
            let other = PocketWatchtowerSupport.classify(vercel)
            if other == .up || other == .slow { return (other, vercel.latencyMs, true) }
        }
        return (status, own.status == nil ? nil : own.latencyMs, false)
    }

    // MARK: GitHub

    static func isRepo(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9-]{1,39}/[A-Za-z0-9._-]{1,100}$"#, options: .regularExpression) != nil
    }

    /// "owner/name" of a GitHub remote.
    static func repo(remote: String) -> String? {
        GitRemote.gitHubURL(remote).map { String($0.path.dropFirst()) }.flatMap { isRepo($0) ? $0 : nil }
    }

    /// The year of contributions and each repository's open issues, in one question.
    static func query(_ repos: [String]) -> String {
        let each = repos.filter(isRepo).enumerated().map { index, repo in
            let parts = repo.split(separator: "/")
            return "r\(index):repository(owner:\"\(parts[0])\",name:\"\(parts[1])\"){nameWithOwner isPrivate hasIssuesEnabled issues(states:OPEN,first:\(maximumIdeas),orderBy:{field:CREATED_AT,direction:DESC}){nodes{number title}}}"
        }.joined(separator: " ")
        return "{viewer{contributionsCollection{contributionCalendar{totalContributions weeks{contributionDays{date contributionCount}}}}} \(each)}"
    }

    struct Repo: Equatable {
        var isPublic: Bool
        var takesIdeas: Bool
        var ideas: [PocketProjects.Idea]
    }

    /// `gh` prints the answer on one line, then its complaints (a repository
    /// that is gone) on others.
    static func answer(_ output: Data) -> (year: PocketProjects.Year?, repos: [String: Repo])? {
        guard let line = String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("{") }),
              let root = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let data = root["data"] as? [String: Any] else { return nil }
        var year: PocketProjects.Year?
        if let calendar = ((data["viewer"] as? [String: Any])?["contributionsCollection"] as? [String: Any])?["contributionCalendar"] as? [String: Any],
           let total = calendar["totalContributions"] as? Int, let weeks = calendar["weeks"] as? [[String: Any]] {
            let days = weeks.flatMap { $0["contributionDays"] as? [[String: Any]] ?? [] }
            if let first = days.first?["date"] as? String {
                year = PocketProjects.Year(total: total, from: first, days: days.map { $0["contributionCount"] as? Int ?? 0 })
            }
        }
        var repos: [String: Repo] = [:]
        for (key, value) in data where key != "viewer" {
            guard let repo = value as? [String: Any], let name = repo["nameWithOwner"] as? String else { continue }
            let nodes = (repo["issues"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
            repos[name.lowercased()] = Repo(isPublic: repo["isPrivate"] as? Bool == false, takesIdeas: repo["hasIssuesEnabled"] as? Bool ?? true,
                                            ideas: nodes.compactMap { node in
                guard let number = node["number"] as? Int, let title = node["title"] as? String else { return nil }
                return .init(number: number, title: PocketProjectsPresentation.idea(title) ?? "")
            })
        }
        return (year, repos)
    }

    static func issueArguments(repo: String, title: String) -> [String] {
        ["api", "--method", "POST", "repos/\(repo)/issues", "--raw-field", "title=" + title]
    }

    static func issueNumber(_ output: Data) -> Int? {
        String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).first { $0.hasPrefix("{") }
            .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }?["number"] as? Int
    }

    // MARK: Putting work online

    /// Every file named in the commits nobody else has.
    static let branchesCommand = ["for-each-ref", "--format=%(refname:short)%09%(upstream:remotename)%09%(HEAD)", "refs/heads"]

    /// A file that usually holds passwords or keys; examples are fine.
    static func secret(in names: String) -> String? {
        names.split(whereSeparator: \.isNewline).lazy.map(String.init).first { path in
            let name = (path as NSString).lastPathComponent.lowercased()
            if name == ".env" || (name.hasPrefix(".env.") && !["example", "sample", "template"].contains { name.hasSuffix($0) }) { return true }
            if ["id_rsa", "id_ed25519", "id_ecdsa", "credentials.json", ".netrc", ".dev.vars"].contains(name) { return true }
            if name.hasPrefix("client_secret") || name.hasPrefix("service-account") { return name.hasSuffix(".json") }
            return [".pem", ".p12", ".p8", ".pfx", ".key"].contains { name.hasSuffix($0) }
        }
    }

    /// The branches a push takes, each with its remote: the one checked out
    /// and those that are online already. The rest (a backup, an idea
    /// Claude worked on) were kept on the Mac on purpose; only a folder with
    /// no remote yet sends them `all`. Never "upstream": that is someone
    /// else's repository, and a fork's work goes to its own.
    static func branches(_ output: String, remotes: [String], all: Bool = false) -> [(name: String, remote: String)] {
        let remotes = remotes.filter { $0 != "upstream" }
        guard let usual = remotes.contains("origin") ? "origin" : remotes.first else { return [] }
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let name = parts.first, !name.isEmpty, !name.hasPrefix("-") else { return nil }
            let own = parts.count > 1 ? parts[1] : "", open = parts.count > 2 && parts[2] == "*"
            guard all || open || !own.isEmpty else { return nil }
            return (name, remotes.contains(own) ? own : usual)
        }
    }

    /// Commits on these branches that no remote has.
    static func aheadCommand(_ branches: [String]) -> [String] { ["rev-list", "--count"] + branches.map { "refs/heads/" + $0 } + ["--not", "--remotes"] }
    /// The files those commits touch.
    static func filesCommand(_ branches: [String]) -> [String] { ["log", "--name-only", "--format="] + branches.map { "refs/heads/" + $0 } + ["--not", "--remotes"] }

    static func pushCommand(_ branch: String, remote: String) -> [String] {
        ["push", "--quiet", remote, "refs/heads/\(branch):refs/heads/\(branch)"]
    }

    /// A folder's name as GitHub takes it.
    static func repositoryName(_ folder: String) -> String {
        let name = folder.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? String($0) : "-" }.joined()
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return name.isEmpty ? "project" : name
    }

    static func createArguments(name: String, path: String) -> [String] {
        ["repo", "create", name, "--private", "--source", path, "--remote", "origin", "--push"]
    }

    // MARK: Words

    static let off = "Projects is off on this Mac."
    static let noGitHub = "Your Mac isn't signed in to GitHub. Run gh auth login in its Terminal."
    static let noRepo = "That site has no GitHub repository to keep ideas in."
    static let notKept = "GitHub didn't take the idea. Try again in a moment."
    static let empty = "Say or type the idea first."
    static let unknown = "That project isn't on this Mac's list anymore."
    static let busy = "Your Mac is still on the last one."
    static let nowhere = "That folder has no repository of its own to go to. Give it one on your Mac first."
    static func holds(_ file: String) -> String { "It holds \((file as NSString).lastPathComponent), which usually has passwords in it. It stays on this Mac." }
    static func failed(_ output: String) -> String {
        let text = output.lowercased()
        if text.contains("already exists") { return "GitHub already has a repository with that name." }
        if text.contains("fetch first") || text.contains("non-fast-forward") { return "GitHub has newer commits. Pull them on your Mac first." }
        if text.contains("permission") || text.contains("403") || text.contains("authentication") { return "GitHub didn't let your Mac push there." }
        if text.contains("exceeds github's file size limit") { return "One of its files is too big for GitHub." }
        return "GitHub didn't take it. Look at it on your Mac."
    }
    static func safe(_ name: String) -> String { "\(name) is safe online." }
}
