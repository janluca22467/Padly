import AppKit

enum Assets {
    static func data(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil) else { return nil }
        return try? Data(contentsOf: url)
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: Data] = [:]

    static func own() -> Data? {
        cached("self") { NSApp.applicationIconImage.flatMap { PNGEncoder.encode($0, side: 512) } }
    }

    static func data(for app: AppReference) -> Data? {
        cached(app.path) {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) ?? URL(filePath: app.path)
            let path = url.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return PNGEncoder.encode(NSWorkspace.shared.icon(forFile: path), side: 160)
        }
    }

    private static func cached(_ key: String, _ make: () -> Data?) -> Data? {
        if let found = cache[key] { return found }
        let made = make()
        cache[key] = made
        return made
    }
}

@MainActor
func appIcon(_ action: ButtonAction) -> Data? {
    if case .launchApp(let app) = action { AppIcons.data(for: app) } else { nil }
}

enum PNGEncoder {
    static func encode(_ image: NSImage, side: Int) -> Data? {
        guard image.size.width > 0, image.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let scale = min(CGFloat(side) / image.size.width, CGFloat(side) / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let target = NSRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: target)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
