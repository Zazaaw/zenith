// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: Projects' decisions on fixtures: which Vercel projects count
/// and under which address and name, what a look means, a day of answers,
/// GitHub's reply, and what must never be pushed. Nothing here reaches the
/// network or runs git.
enum PocketProjectsMacTests {
    typealias Rules = PocketProjectsSupport
    static func run(_ suite: TestSuite) {
        suite.run("pocket-projects-vercel") { vercel(suite) }
        suite.run("pocket-projects-names") { names(suite) }
        suite.run("pocket-projects-looks") { looks(suite) }
        suite.run("pocket-projects-github") { github(suite) }
        suite.run("pocket-projects-push") { push(suite) }
    }

    private static func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
    private static func project(_ id: String, _ domains: [String], day: Double, repo: String? = nil) -> [String: Any] {
        var out: [String: Any] = ["id": id, "name": id, "targets": ["production": ["alias": domains, "readyState": "READY", "createdAt": day * 86_400_000]]]
        if let repo { out["link"] = ["type": "github", "org": "someone", "repo": repo] }
        return out
    }

    private static func vercel(_ suite: TestSuite) {
        let data = json(["projects": [
            project("old", ["www.example.id", "example.id", "old.vercel.app"], day: 100, repo: "old-site"),
            project("new", ["www.example.id", "new.vercel.app", "example.id", "new-git-main-team.vercel.app"], day: 900, repo: "site"),
            project("twin", ["twin.vercel.app"], day: 800, repo: "site"),
            project("sibling", ["sibling.vercel.app"], day: 890, repo: "site"),
            ["id": "empty", "name": "empty"],
        ]])
        let current = Rules.current(Rules.projects(from: data) ?? [])
        suite.expect(current.map(\.id) == ["new", "sibling"], "leftovers and undeployed ones go: \(current.map(\.id))")
        suite.expect(current.first?.own == ["example.id"] && current.first?.vercel == "new.vercel.app", "its own address without www, the shortest vercel.app")
        suite.expect(current.first?.repo == "someone/site", "its repository")
        suite.expect(Rules.defaultTeam(from: json(["user": ["defaultTeamId": "team_1"]])) == "team_1", "the account's own team")
        suite.expect(Rules.projects(from: Data("no".utf8)) == nil, "an unreadable answer isn't an empty list")
    }

    private static func names(_ suite: TestSuite) {
        suite.expect(Rules.title(inPage: "<head><title data-x>\n Tom &amp; Co | Home </title>") == "Tom & Co | Home", "the title, decoded")
        suite.expect(Rules.title(inPage: "<p>none") == nil, "no title")
        suite.expect(Rules.name(title: "Attendance made simple | Absenin", slug: "absenin") == "Absenin", "the part that sounds like the project")
        suite.expect(Rules.name(title: "Create Next App", slug: "dst-kinerja") == "Dst Kinerja", "a placeholder title is no name")
        suite.expect(Rules.name(title: "Team Hura - Dashboard", slug: "th") == "Team Hura", "the first short part")
        suite.expect(Rules.name(title: nil, slug: "manual-book.aghris") == "Manual Book Aghris", "the project's own name, readable")
    }

    private static func looks(_ suite: TestSuite) {
        typealias Probe = PocketWatchtowerSupport.Probe
        let up = Probe(status: 200, latencyMs: 300), fake = Probe(untrusted: true)
        suite.expect(Rules.reading(own: fake, vercel: up) == (.up, 300, true), "a network that reads traffic isn't a dead site")
        suite.expect(Rules.reading(own: fake, vercel: Probe(status: 500, latencyMs: 9)).status == .down, "down everywhere is down")
        suite.expect(Rules.reading(own: Probe(timedOut: true), vercel: up).status == .down, "an address that doesn't answer is down")
        suite.expect(Rules.reading(own: Probe(offline: true), vercel: nil).status == .unknown, "offline says nothing")
        let now = Date(timeIntervalSince1970: 1_000_000 * 1800 + 5)
        var answers = Rules.recorded([1: 5], ms: 120, now: now)
        suite.expect(answers == [1_000_000: 120], "older than a day goes")
        answers = Rules.recorded(answers, ms: nil, now: now.addingTimeInterval(1800))
        let pulse = Rules.pulse(answers, now: now.addingTimeInterval(1800))
        suite.expect(pulse.count == 48 && pulse[46] == 120 && pulse[47] == 0, "a half hour nobody looked is a gap")
    }

    private static func github(_ suite: TestSuite) {
        let answer = """
        {"data":{"viewer":{"contributionsCollection":{"contributionCalendar":{"totalContributions":7,"weeks":[{"contributionDays":[{"date":"2025-12-28","contributionCount":3},{"date":"2025-12-29","contributionCount":4}]}]}}},"r0":{"nameWithOwner":"Someone/Site","isPrivate":false,"hasIssuesEnabled":true,"issues":{"nodes":[{"number":4,"title":"Dark mode"}]}},"r1":null}}
        gh: Could not resolve to a Repository
        """
        let read = Rules.answer(Data(answer.utf8))
        suite.expect(read?.year == .init(total: 7, from: "2025-12-28", days: [3, 4]), "the year")
        suite.expect(read?.repos["someone/site"] == .init(isPublic: true, takesIdeas: true, ideas: [.init(number: 4, title: "Dark mode")]), "the ideas, past gh's complaint")
        suite.expect(Rules.answer(Data("gh: not logged in".utf8)) == nil, "no answer")
        let query = Rules.query(["a/b", "a/b\"){x}"])
        suite.expect(query.contains("r0:") && !query.contains("r1:") && !query.contains("{x}"), "a name that isn't one never gets into the question")
        suite.expect(Rules.repo(remote: "git@github.com:someone/site.git") == "someone/site" && Rules.repo(remote: "https://gitlab.com/a/b") == nil, "only GitHub")
        suite.expect(Rules.issueArguments(repo: "a/b", title: "@file").contains("title=@file") && Rules.issueArguments(repo: "a/b", title: "x").contains("--raw-field"), "the words are never read as a file")
        suite.expect(Rules.issueNumber(Data("{\"number\":12}".utf8)) == 12, "the new issue")
    }

    private static func push(_ suite: TestSuite) {
        suite.expect(Rules.secret(in: "src/a.swift\nweb/.env.local\n") == "web/.env.local", "passwords stay here")
        suite.expect(Rules.secret(in: ".env.example\nkeyboard.swift\nmonkey.png") == nil, "examples are fine")
        suite.expect(Rules.secret(in: "a/client_secret_1.json") != nil && Rules.secret(in: "AuthKey.p8") != nil, "keys")
        let branches = Rules.branches("main\tupstream\t \ndev\t\t*\nidea/1\tgone\t \nbackup/big\t\t \n", remotes: ["origin", "upstream"])
        suite.expect(branches.map { $0.name } == ["main", "dev", "idea/1"] && branches.map { $0.remote } == ["origin", "origin", "origin"], "never to upstream")
        suite.expect(Rules.branches("main\tmine\n", remotes: ["origin", "mine"]).map { $0.remote } == ["mine"], "each to its own remote")
        suite.expect(Rules.branches("main\tupstream\n", remotes: ["upstream"]).isEmpty, "someone else's repository alone is nowhere to push")
        suite.expect(Rules.branches("main\t\t*\nbackup/big\t\t \n", remotes: ["origin"], all: true).count == 2, "the first time, all of it")
        suite.expect(Rules.branches("main\t", remotes: []).isEmpty, "nowhere to push")
        suite.expect(!Rules.pushCommand("dev", remote: "origin").contains { $0.contains("force") || $0.hasPrefix("+") }, "never forced")
        suite.expect(Rules.createArguments(name: "x", path: "/x").contains("--private"), "a new repository is private")
        suite.expect(Rules.repositoryName("Adu Layangan (3D)") == "Adu-Layangan-3D" && Rules.repositoryName("日本") == "project", "a name GitHub takes")
        suite.expect(Rules.failed("remote rejected (non-fast-forward)").contains("newer"), "why it didn't go")
    }
}
