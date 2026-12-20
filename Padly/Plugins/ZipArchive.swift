import Compression
import Foundation

enum ZipArchive {
    static let maximumArchiveBytes = 5_000_000
    static let maximumFileBytes = 2_000_000
    static let maximumTotalBytes = 8_000_000
    static let maximumEntries = 200

    static func read(_ data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22, bytes.count <= maximumArchiveBytes else { throw damaged }

        func short(_ offset: Int) throws -> Int {
            guard offset >= 0, offset + 2 <= bytes.count else { throw damaged }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }
        func long(_ offset: Int) throws -> Int {
            try short(offset) | short(offset + 2) << 16
        }

        let lowest = max(0, bytes.count - 22 - 65_535)
        var end = bytes.count - 22
        while end >= lowest, try long(end) != 0x06054b50 { end -= 1 }
        guard end >= lowest else { throw damaged }
        let count = try short(end + 10)
        var cursor = try long(end + 16)
        guard count <= maximumEntries else { throw PluginError("Das Paket enthält zu viele Dateien.") }

        var files: [String: Data] = [:]
        var total = 0
        for _ in 0..<count {
            guard try long(cursor) == 0x02014b50 else { throw damaged }
            let flags = try short(cursor + 8)
            let method = try short(cursor + 10)
            let compressed = try long(cursor + 20)
            let size = try long(cursor + 24)
            let nameLength = try short(cursor + 28)
            let extraLength = try short(cursor + 30)
            let commentLength = try short(cursor + 32)
            let mode = try long(cursor + 38) >> 16
            let local = try long(cursor + 42)
            guard cursor + 46 + nameLength <= bytes.count,
                  let name = String(bytes: bytes[cursor + 46..<cursor + 46 + nameLength], encoding: .utf8) else { throw damaged }
            cursor += 46 + nameLength + extraLength + commentLength

            guard flags & 1 == 0, mode & 0o170000 != 0o120000 else { throw PluginError("Verschlüsselte Dateien und Verknüpfungen sind nicht erlaubt.") }
            if name.hasSuffix("/") { continue }
            if name.hasPrefix("__MACOSX/") || name.hasSuffix(".DS_Store") { continue }
            guard ManifestValidator.isSafePath(name), files[name] == nil else { throw PluginError("Das Paket enthält einen unzulässigen Dateinamen.") }
            total += size
            guard size <= maximumFileBytes, total <= maximumTotalBytes else { throw PluginError("Das Paket ist zu groß.") }

            guard try long(local) == 0x04034b50 else { throw damaged }
            let start = local + 30 + (try short(local + 26)) + (try short(local + 28))
            guard start >= 0, start + compressed <= bytes.count else { throw damaged }
            let raw = Data(bytes[start..<start + compressed])
            switch method {
            case 0:
                guard compressed == size else { throw damaged }
                files[name] = raw
            case 8:
                files[name] = try inflate(raw, size: size)
            default:
                throw PluginError("Das Kompressionsverfahren wird nicht unterstützt.")
            }
        }
        return files
    }

    private static var damaged: PluginError { PluginError("Die Datei ist kein gültiges Plugin-Paket.") }

    private static func inflate(_ data: Data, size: Int) throws -> Data {
        guard !data.isEmpty, size > 0 else {
            guard size == 0 else { throw damaged }
            return Data()
        }
        var output = [UInt8](repeating: 0, count: size + 1)
        let written = data.withUnsafeBytes { source -> Int in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return compression_decode_buffer(&output, output.count, base, data.count, nil, COMPRESSION_ZLIB)
        }
        guard written == size else { throw damaged }
        return Data(output.prefix(size))
    }
}
