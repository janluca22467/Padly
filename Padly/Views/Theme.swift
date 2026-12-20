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

extension Color {
    static let chassis = Color(hex: 0x151719)
    static let keyWell = Color(hex: 0x050606)
    static let blankKey = Color(hex: 0x101213)
}

struct KeyFace: View {
    let button: DeckButton
    var selected = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let inset = side * 0.045
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.2, style: .continuous).fill(Color.keyWell)
                VStack(spacing: side * 0.04) {
                    icon.frame(width: side * (button.title.isEmpty ? 0.5 : 0.4), height: side * (button.title.isEmpty ? 0.5 : 0.4))
                    if !button.title.isEmpty {
                        Text(button.title)
                            .font(.system(size: max(9, side * 0.12), weight: .semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.8)
                    }
                }
                .padding(side * 0.07)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(Color(hex: button.color.textHex))
                .background(Color(hex: button.color.hex), in: RoundedRectangle(cornerRadius: side * 0.16, style: .continuous))
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1).mask(alignment: .top) { Rectangle().frame(height: 2) }
                }
                .padding(inset)
                if selected {
                    RoundedRectangle(cornerRadius: side * 0.2, style: .continuous).strokeBorder(Color.accentMark, lineWidth: 3)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let data = button.imageData ?? appIcon(button.action), let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(nsImage: IconSet.image(button.symbol, side: 96)).renderingMode(.template).resizable().scaledToFit()
        }
    }
}

struct BlankKey: View {
    var hovering = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.2, style: .continuous).fill(Color.keyWell)
                RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).fill(Color.blankKey).padding(side * 0.045)
                Image(systemName: "plus")
                    .font(.system(size: side * 0.2, weight: .medium))
                    .foregroundStyle(.white.opacity(hovering ? 0.75 : 0.22))
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
