import AppKit
import Foundation

enum MusicProvider: String, CaseIterable, Sendable {
    case appleMusic

    var bundleIdentifier: String {
        switch self {
        case .appleMusic: "com.apple.Music"
        }
    }
}

struct NowPlaying: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
    var playing: Bool
    var artwork: String?

    var json: JSONValue {
        .object([
            "title": .string(title),
            "artist": .string(artist),
            "album": .string(album),
            "duration": .number(duration),
            "position": .number(position),
            "playing": .bool(playing),
            "artwork": artwork.map(JSONValue.string) ?? .null
        ])
    }
}

final class NowPlayingReader: @unchecked Sendable {
    static let shared = NowPlayingReader()

    private let queue = DispatchQueue(label: "de.janluca.padly.nowplaying")
    private var lastTrack: String?
    private var lastArtwork: String?

    func read(_ provider: MusicProvider) async throws -> NowPlaying? {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.readNow(provider) })
            }
        }
    }

    private func readNow(_ provider: MusicProvider) throws -> NowPlaying? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: provider.bundleIdentifier).isEmpty else { return nil }
        switch provider {
        case .appleMusic: return try readAppleMusic()
        }
    }

    private func readAppleMusic() throws -> NowPlaying? {
        let source = """
        tell application id "com.apple.Music"
            if player state is stopped then return {"stopped"}
            set t to current track
            set d to 0
            try
                set d to duration of t
            end try
            set p to 0
            try
                set p to player position
            end try
            set i to ""
            try
                set i to persistent ID of t
            end try
            return {player state as text, name of t, artist of t, album of t, d, p, i}
        end tell
        """
        let result = try run(source)
        guard result.numberOfItems >= 7 else { return nil }
        func text(_ index: Int) -> String { result.atIndex(index)?.stringValue ?? "" }
        func number(_ index: Int) -> Double { result.atIndex(index)?.stringValue.flatMap(Self.number) ?? 0 }
        let track = text(7)
        if track != lastTrack {
            lastTrack = track
            lastArtwork = appleMusicArtwork()
        }
        return NowPlaying(title: text(2), artist: text(3), album: text(4), duration: number(5), position: number(6), playing: text(1) == "playing", artwork: lastArtwork)
    }

    private func appleMusicArtwork() -> String? {
        guard let descriptor = try? run("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track"),
              let cover = ArtworkStore.cover(from: descriptor.data) else { return nil }
        return ArtworkStore.shared.store(cover)
    }

    private func run(_ source: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else { throw PluginError("Die Abfrage ließ sich nicht vorbereiten.") }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int
            if code == -1743 { throw PluginError("Padly darf Musik nicht abfragen. Erlaube es unter Systemeinstellungen → Datenschutz & Sicherheit → Automation.") }
            throw PluginError("Musik antwortet nicht.")
        }
        return result
    }

    nonisolated static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }
}
