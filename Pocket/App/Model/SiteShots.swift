// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Network
import Observation
import PocketKit
import UIKit
import WebKit

/// A picture of each site's first screen, taken by the phone itself: the
/// page opens in a browser nobody sees, as wide as a computer's, and is
/// photographed once it has settled. One at a time, kept until the site is
/// deployed again, and only on Wi-Fi unless a site is being looked at.
@MainActor
@Observable
final class SiteShots: NSObject, WKNavigationDelegate {
    static let shared = SiteShots()

    /// Small ones for the page, by site.
    private(set) var pictures: [String: UIImage] = [:]
    /// The site in front of the camera.
    private(set) var taking: String?

    @ObservationIgnored private var line: [PocketProjects.Site] = []
    /// Tried this launch and not to be had: the address, by site.
    @ObservationIgnored private var failed: [String: Date] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var web: WKWebView?
    @ObservationIgnored private var loaded: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var cheap = false
    @ObservationIgnored private var generation = 0

    private static let page = CGSize(width: 1280, height: 800)
    private nonisolated static let small = CGSize(width: 900, height: 562)
    private static let settle: Duration = .seconds(4)
    private static let patience: Duration = .seconds(25)
    private static let retryAfter: TimeInterval = 10 * 60

    private override init() {
        super.init()
        monitor.pathUpdateHandler = { path in
            let cheap = path.status == .satisfied && !path.isExpensive && !path.isConstrained
            Task { @MainActor in SiteShots.shared.cheap = cheap; SiteShots.shared.next() }
        }
        monitor.start(queue: DispatchQueue(label: "id.satuvisual.zenith.pocket.siteshots"))
    }

    /// Shows what is kept for a site and takes a new one if it changed.
    /// `now`: the person opened this one, so it goes first, on any network.
    func want(_ site: PocketProjects.Site, now: Bool = false) async {
        #if DEBUG
        if PocketDemo.isOn, !Self.isReal(site) { pictures[site.id] = PocketDemo.sitePicture(site); return }
        #endif
        let name = Self.name(site)
        if !asked.contains(name) || pictures[site.id] == nil {
            asked.insert(name)
            let kept = await Self.kept(site.id)
            if let kept, let image = await Self.shrink(kept.url) { pictures[site.id] = image }
            if kept?.url.lastPathComponent == name { return }
        } else if FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent(name).path) { return }
        guard !site.isDown, taking != site.id, failed[site.id].map({ Date().timeIntervalSince($0) > Self.retryAfter }) ?? true else { return }
        line.removeAll { $0.id == site.id }
        if now { line.insert(site, at: 0); next(anyNetwork: true) } else { line.append(site); next() }
    }

    /// The whole picture, for the site's own page.
    func full(_ site: PocketProjects.Site) async -> UIImage? {
        #if DEBUG
        if PocketDemo.isOn, !Self.isReal(site) { return PocketDemo.sitePicture(site) }
        #endif
        guard let kept = await Self.kept(site.id) else { return nil }
        return await Task.detached { UIImage(contentsOfFile: kept.url.path)?.preparingForDisplay() }.value
    }

    #if DEBUG
    /// The demo's one real address.
    static func isReal(_ site: PocketProjects.Site) -> Bool { site.url.hasSuffix(".vercel.app") }
    #endif

    func forget() {
        generation += 1
        line = []; pictures = [:]; failed = [:]; asked = []
        try? FileManager.default.removeItem(at: Self.folder)
    }

    /// The page closed: what is still waiting isn't needed.
    func rest() { line = [] }

    // MARK: Taking one

    private func next(anyNetwork: Bool = false) {
        guard taking == nil, cheap || anyNetwork, !line.isEmpty, UIApplication.shared.applicationState == .active else { return }
        let site = line.removeFirst(), generation = self.generation
        guard let url = URL(string: site.url), url.scheme == "https" else { return next() }
        taking = site.id
        Task {
            let image = await take(url)
            taking = nil
            guard generation == self.generation else { return }
            if let image, let file = await Self.keep(image, site), let small = await Self.shrink(file) { pictures[site.id] = small } else { failed[site.id] = Date() }
            next()
        }
    }

    private func take(_ url: URL) async -> UIImage? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { return nil }
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.defaultWebpagePreferences.preferredContentMode = .desktop
        setup.mediaTypesRequiringUserActionForPlayback = .audio
        setup.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: CGRect(origin: .zero, size: Self.page), configuration: setup)
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        // Behind everything Pocket draws: a page only runs while it is in a window.
        window.insertSubview(web, at: 0)
        self.web = web
        defer { web.stopLoading(); web.navigationDelegate = nil; web.removeFromSuperview(); self.web = nil }
        let patience = Task { try? await Task.sleep(for: Self.patience); if !Task.isCancelled { finish(false) } }
        let ok = await withCheckedContinuation { loaded = $0; web.load(URLRequest(url: url, timeoutInterval: 20)) }
        patience.cancel()
        guard ok else { return nil }
        // Entrances and pictures get their moment.
        try? await Task.sleep(for: Self.settle)
        guard UIApplication.shared.applicationState == .active else { return nil }
        let shot = WKSnapshotConfiguration()
        shot.rect = CGRect(origin: .zero, size: Self.page)
        shot.snapshotWidth = NSNumber(value: 1280 / Double(window.screen.scale))
        return try? await web.takeSnapshot(configuration: shot)
    }

    private func finish(_ ok: Bool) { loaded?.resume(returning: ok); loaded = nil }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failedWith(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failedWith(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }

    /// A page that sends you on to another one "fails" first.
    private func failedWith(_ error: any Error) { if (error as NSError).code != NSURLErrorCancelled { finish(false) } }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // An error page isn't what the site looks like.
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 { finish(false); return .cancel }
        return response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        ["https", "http", "about", "blob", "data"].contains(action.request.url?.scheme ?? "") ? .allow : .cancel
    }

    // MARK: On disk

    private nonisolated static var folder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SiteShots", isDirectory: true) }

    private nonisolated static func safe(_ id: String) -> String { String(id.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" }) }
    /// The site and its deploy: a new deploy is a new picture.
    private nonisolated static func name(_ site: PocketProjects.Site) -> String { "\(safe(site.id))-\(Int(site.deployedAt?.timeIntervalSince1970 ?? 0)).jpg" }

    private struct Kept: Sendable { let url: URL }

    private nonisolated static func kept(_ id: String) async -> Kept? {
        await Task.detached {
            let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return all.filter { $0.lastPathComponent.hasPrefix(safe(id) + "-") }.max { $0.lastPathComponent < $1.lastPathComponent }.map(Kept.init)
        }.value
    }

    private nonisolated static func keep(_ image: UIImage, _ site: PocketProjects.Site) async -> URL? {
        await Task.detached {
            guard let data = image.jpegData(compressionQuality: 0.82) else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix(safe(site.id) + "-") {
                try? FileManager.default.removeItem(at: old)
            }
            let url = folder.appendingPathComponent(name(site))
            return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
        }.value
    }

    private nonisolated static func shrink(_ url: URL) async -> UIImage? {
        await Task.detached { UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: small) }.value
    }
}
