import Foundation
import Observation

struct PluginOffer: Identifiable, Sendable {
    var entry: LibraryEntry
    var package: PluginPackage
    var url: URL

    var id: String { entry.id }
}

@MainActor
@Observable
final class UpdateCenter {
    static let interval: Duration = .seconds(6 * 60 * 60)

    private(set) var offers: [PluginOffer] = []
    private(set) var report: [String] = []
    private(set) var appRelease: AppRelease?
    private(set) var checking = false
    private(set) var installing = false
    private(set) var lastChecked: Date?
    var appError: String?

    @ObservationIgnored var confirm: (AppRelease) -> Bool = { _ in false }
    @ObservationIgnored var finishInstall: (URL) -> Void = { _ in }

    let appVersion: String
    let backups: URL
    @ObservationIgnored private let plugins: PluginManager
    @ObservationIgnored private let library: PluginLibrary
    @ObservationIgnored private let updater: AppUpdater
    @ObservationIgnored private let app: URL
    @ObservationIgnored private let healthTimeout: Duration
    @ObservationIgnored private var broken: Set<String> = []
    @ObservationIgnored private var postponed: String?
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(plugins: PluginManager, backups: URL, app: URL = Bundle.main.bundleURL, library: PluginLibrary = PluginLibrary(), updater: AppUpdater = AppUpdater(), healthTimeout: Duration = .seconds(15)) {
        self.plugins = plugins
        self.backups = backups
        self.app = app
        self.library = library
        self.updater = updater
        self.healthTimeout = healthTimeout
        appVersion = plugins.appVersion
    }

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check(manual: false)
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func check(manual: Bool) async {
        guard !checking, !installing else { return }
        checking = true
        var lines: [String] = []
        await checkPlugins(&lines)
        await checkApp(&lines)
        if lines.isEmpty { lines = ["Alles ist aktuell."] }
        report = lines
        lastChecked = Date()
        checking = false
        if let release = appRelease, manual || postponed != release.version {
            await offer(release)
        }
    }

    func offer(_ release: AppRelease) async {
        guard confirm(release) else {
            postponed = release.version
            return
        }
        await install(release)
    }

    func install(_ release: AppRelease) async {
        guard !installing else { return }
        installing = true
        appError = nil
        do {
            try await updater.install(release, replacing: app, backups: backups.appending(path: "app"))
            appRelease = nil
            finishInstall(app)
        } catch {
            appError = error.localizedDescription
        }
        installing = false
    }

    func dismissOffer(_ id: String) {
        offers.removeAll { $0.id == id }
    }

    private func checkApp(_ lines: inout [String]) async {
        do {
            appRelease = try await updater.latest(newerThan: appVersion)
            if let release = appRelease { lines.append("Padly \(release.version) ist verfügbar.") }
        } catch {
            lines.append("Padly: \(error.localizedDescription)")
        }
    }

    private func checkPlugins(_ lines: inout [String]) async {
        guard !plugins.plugins.isEmpty else {
            offers = []
            return
        }
        let entries: [LibraryEntry]
        do {
            entries = try await library.entries()
        } catch {
            lines.append("Plugins: \(error.localizedDescription)")
            return
        }
        var waiting: [PluginOffer] = []
        for entry in entries {
            guard let installed = plugins.plugin(entry.id), let manifest = installed.manifest,
                  ManifestValidator.isNewer(entry.version, than: manifest.version),
                  !broken.contains("\(entry.id) \(entry.version)") else { continue }
            do {
                let package = try await library.package(for: entry, appVersion: appVersion)
                if installed.package?.signature != .trusted || Self.asksForMore(package.manifest, than: manifest, approved: installed.record.permissions) {
                    waiting.append(PluginOffer(entry: entry, package: package, url: library.base.appending(path: entry.package)))
                    lines.append("\(manifest.name) \(entry.version) wartet auf deine Zustimmung.")
                } else {
                    lines.append(try await apply(package, from: manifest))
                }
            } catch {
                lines.append("\(manifest.name): \(error.localizedDescription)")
            }
        }
        offers = waiting
    }

    static func asksForMore(_ next: PluginManifest, than current: PluginManifest, approved: [PluginPermission]) -> Bool {
        let hostFields = { (manifest: PluginManifest) in
            Set((manifest.settings ?? []).filter(\.isHost).map { "\($0.key) \($0.fallback.string ?? "")" })
        }
        return !Set(next.permissions).isSubset(of: approved)
            || !Set(next.networkHosts ?? []).isSubset(of: current.networkHosts ?? [])
            || !hostFields(next).isSubset(of: hostFields(current))
    }

    private func apply(_ package: PluginPackage, from current: PluginManifest) async throws -> String {
        let id = package.manifest.id
        let version = package.manifest.version
        let backup = try plugins.install(package)
        if await isHealthy(id) {
            return "\(current.name) wurde von \(current.version) auf \(version) aktualisiert."
        }
        broken.insert("\(id) \(version)")
        guard let backup else { throw PluginError("Version \(version) startet nicht.") }
        try plugins.restore(id, from: backup)
        return "\(current.name) \(version) startet nicht. Version \(current.version) ist wiederhergestellt."
    }

    private func isHealthy(_ id: String) async -> Bool {
        guard plugins.plugin(id)?.record.enabled == true, let process = plugins.process(id) else { return true }
        let deadline = ContinuousClock.now + healthTimeout
        while ContinuousClock.now < deadline {
            switch process.status {
            case .running: return true
            case .failed, .restarting: return false
            case .stopped, .starting: try? await Task.sleep(for: .milliseconds(50))
            }
        }
        return false
    }
}
