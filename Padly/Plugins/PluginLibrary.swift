import Foundation

struct LibraryEntry: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var version: String
    var description: String
    var package: String
    var sha256: String
    var image: String?
}

struct PluginLibrary: Sendable {
    static let standard = URL(string: "https://raw.githubusercontent.com/janluca22467/padly-plugins/main/")!

    var base = PluginLibrary.standard

    static let maximumImageBytes = 200_000

    private struct Index: Decodable {
        var plugins: [LibraryEntry]
    }

    func entries() async throws -> [LibraryEntry] {
        let data = try await download("index.json", limit: 200_000)
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> [LibraryEntry] {
        guard let index = try? JSONDecoder().decode(Index.self, from: data), index.plugins.count <= 500 else {
            throw PluginError("Das Verzeichnis der Bibliothek ist beschädigt.")
        }
        return index.plugins.filter {
            ManifestValidator.isValidPluginID($0.id) && ManifestValidator.isSafePath($0.package) && $0.package.hasSuffix(".padplug")
        }
    }

    func image(for entry: LibraryEntry) async -> Data? {
        guard let path = entry.image, Self.isImagePath(path),
              let data = try? await download(path, limit: Self.maximumImageBytes),
              data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return nil }
        return data
    }

    static func isImagePath(_ path: String) -> Bool {
        ManifestValidator.isSafePath(path) && path.hasSuffix(".png")
    }

    func package(for entry: LibraryEntry, appVersion: String) async throws -> PluginPackage {
        let data = try await download(entry.package, limit: ZipArchive.maximumArchiveBytes)
        return try Self.verify(data, entry: entry, appVersion: appVersion)
    }

    static func verify(_ data: Data, entry: LibraryEntry, appVersion: String, trustedKeys: Set<String> = PluginTrust.trustedKeys) throws -> PluginPackage {
        guard PluginPackage.sha256(data) == entry.sha256.lowercased() else {
            throw PluginError("Die heruntergeladene Datei passt nicht zum Verzeichnis.")
        }
        let package = try PluginPackage.load(files: ZipArchive.read(data), appVersion: appVersion, trustedKeys: trustedKeys)
        guard package.signature == .trusted else { throw PluginError("Das Paket ist nicht mit dem Schlüssel der Bibliothek signiert.") }
        guard package.manifest.id == entry.id, package.manifest.version == entry.version else {
            throw PluginError("Das Paket passt nicht zum Verzeichniseintrag.")
        }
        return package
    }

    private func download(_ path: String, limit: Int) async throws -> Data {
        let url = base.appending(path: path)
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        } catch {
            throw PluginError("Die Bibliothek ist nicht erreichbar.")
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PluginError("Die Bibliothek ist nicht erreichbar oder nicht öffentlich.") }
        guard data.count <= limit else { throw PluginError("Die Datei aus der Bibliothek ist zu groß.") }
        return data
    }
}
