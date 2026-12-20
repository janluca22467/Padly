import AppKit
import CryptoKit
import Foundation

final class ArtworkStore: @unchecked Sendable {
    static let shared = ArtworkStore()
    static let limit = 12

    private let lock = NSLock()
    private var images: [String: Data] = [:]
    private var order: [String] = []

    func store(_ data: Data) -> String {
        let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        lock.lock()
        defer { lock.unlock() }
        if images[key] == nil {
            images[key] = data
            order.append(key)
            while order.count > Self.limit { images[order.removeFirst()] = nil }
        }
        return key
    }

    func data(_ key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return images[key]
    }

    func contains(_ key: String) -> Bool { data(key) != nil }

    static func isValidKey(_ key: String) -> Bool {
        key.count == 64 && key.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    static func cover(from data: Data, size: CGFloat = 320) -> Data? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let side = Int(size)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let scale = max(size / image.size.width, size / image.size.height)
        let width = image.size.width * scale, height = image.size.height * scale
        image.draw(in: NSRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}
