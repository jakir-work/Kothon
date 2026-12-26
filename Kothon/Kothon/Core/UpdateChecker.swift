import Foundation
import Observation

/// Tells the user when a newer Kothon has been published on GitHub Releases.
/// Drafts and pre-releases are never returned by this endpoint, so only a final release shows up.
/// It only links to the download page; nothing is downloaded or installed automatically.
@MainActor @Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    struct Release: Equatable, Sendable {
        var version: String
        var page: URL
    }
    enum State: Equatable { case idle, checking, upToDate, available(Release), failed }

    nonisolated static let releasesPage = URL(string: "https://github.com/jakir-work/Kothon/releases")!
    nonisolated static let feed = URL(string: "https://api.github.com/repos/jakir-work/Kothon/releases/latest")!

    private(set) var state: State = .idle
    let currentVersion: String
    private let feed: URL
    private var loop: Task<Void, Never>?

    var available: Release? { if case .available(let r) = state { r } else { nil } }

    init(feed: URL = UpdateChecker.feed,
         currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") {
        self.feed = feed
        self.currentVersion = currentVersion
    }

    /// Checks now and then once a day, while `isEnabled` says so.
    func start(isEnabled: @escaping @MainActor () -> Bool) {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                if isEnabled() { await self?.check() }
                try? await Task.sleep(for: .seconds(24 * 3600), clock: .continuous)
            }
        }
    }

    func check() async {
        guard state != .checking else { return }
        let known = available
        state = .checking
        do {
            var req = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: req)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200:
                let release = try Self.parse(data)
                state = Self.isNewer(release.version, than: currentVersion) ? .available(release) : .upToDate
            case 404: state = .upToDate // nothing published yet
            default: state = known.map(State.available) ?? .failed
            }
        } catch {
            state = known.map(State.available) ?? .failed // offline: keep what we already knew
        }
    }

    nonisolated static func parse(_ data: Data) throws -> Release {
        struct Payload: Decodable { var tag_name: String; var html_url: String }
        let p = try JSONDecoder().decode(Payload.self, from: data)
        // Only ever open a page of our own repository.
        let page = p.html_url.hasPrefix(releasesPage.absoluteString + "/") ? URL(string: p.html_url) : nil
        return Release(version: p.tag_name.hasPrefix("v") ? String(p.tag_name.dropFirst()) : p.tag_name,
                       page: page ?? releasesPage)
    }

    /// Compares dotted numbers (0.10.0 > 0.9.1). Anything that isn't a plain version is ignored.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int]? {
            let p = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return p.contains(nil) ? nil : p.compactMap { $0 }
        }
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
