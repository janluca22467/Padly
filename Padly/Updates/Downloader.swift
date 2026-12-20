import Foundation

typealias Download = @Sendable (URL, Int) async throws -> Data

enum DownloadError: Error, LocalizedError {
    case unreachable, missing, tooLarge

    var errorDescription: String? {
        switch self {
        case .unreachable: "Der Server ist nicht erreichbar."
        case .missing: "Die Datei ist auf dem Server nicht vorhanden."
        case .tooLarge: "Die Datei vom Server ist zu groß."
        }
    }
}

enum Downloader {
    static let load: Download = { url, limit in
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        } catch {
            throw DownloadError.unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 404 { throw DownloadError.missing }
        guard status == 200 else { throw DownloadError.unreachable }
        guard data.count <= limit else { throw DownloadError.tooLarge }
        return data
    }
}
