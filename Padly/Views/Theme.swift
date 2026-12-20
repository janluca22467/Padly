import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        })
    }

    static let accentMark = adaptive(light: 0x8E1F55, dark: 0xF08DB8)
    static let warning = adaptive(light: 0x8A3B00, dark: 0xF2A65A)
}

struct KeyFace: View {
    let button: DeckButton

    var body: some View {
        VStack(spacing: 6) {
            icon
                .frame(width: 26, height: 26)
            Text(button.title)
                .font(.callout.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color(hex: button.color.textHex))
        .background(Color(hex: button.color.hex), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var icon: some View {
        if let data = button.imageData ?? appIcon(button.action), let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(nsImage: IconSet.image(button.symbol, side: 52)).renderingMode(.template).resizable().scaledToFit()
        }
    }
}
