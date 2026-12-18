import SwiftUI
import UIKit

/// Espejo de client/src/styles/tokens.css (DESIGN.md §3). Si cambia allí, cambia aquí.
extension Color {
    static let spBackground = token(dark: 0x0E0F12, light: 0xEFEFEC)
    static let spSurface = token(dark: 0x16181D, light: 0xFFFFFF)
    static let spLine = token(dark: 0x262931, light: 0xE6E6E1)
    static let spText = token(dark: 0xF4F4F1, light: 0x14161B)
    static let spTextMuted = token(dark: 0x9A9C9F, light: 0x5A5C61)
    static let spTextFaint = token(dark: 0x65676C, light: 0x9D9E98)
    static let spAccent = token(dark: 0xF4F4F1, light: 0x14161B)
    static let spAccentText = token(dark: 0x14161B, light: 0xFFFFFF)
    static let spHRV = token(dark: 0x2BC9B8, light: 0x0E9484)
    static let spHeartRate = token(dark: 0xFF6482, light: 0xE23E64)
    static let spSleep = token(dark: 0x8278F6, light: 0x5F58E0)

    private static func token(dark: UInt32, light: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// Space Grotesk para la interfaz y Space Mono para todo lo que sea un dato (DESIGN.md §2). Crecen con el tamaño de texto del sistema.
extension Font {
    static let spTitle = Font.custom("SpaceGrotesk-Bold", size: 28, relativeTo: .title)
    static let spBody = Font.custom("SpaceGrotesk-Regular", size: 15, relativeTo: .body)
    static let spButton = Font.custom("SpaceGrotesk-Medium", size: 15, relativeTo: .body)
    static let spEyebrow = Font.custom("SpaceMono-Bold", size: 11, relativeTo: .caption2)
    static let spCaption = Font.custom("SpaceMono-Regular", size: 12, relativeTo: .caption)
    static let spFigure = Font.custom("SpaceMono-Bold", size: 40, relativeTo: .largeTitle)
    static let spData = Font.custom("SpaceMono-Regular", size: 14, relativeTo: .callout)
}

struct Eyebrow: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.spEyebrow)
            .tracking(1.1)
            .foregroundStyle(Color.spTextMuted)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.spSurface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.spLine, lineWidth: 1))
    }
}
