import SwiftUI

/// Pestaña aún sin contenido, igual que en la web.
struct PlaceholderView: View {
    let tab: String
    let message: String

    var body: some View {
        ScreenScroll {
            TabHeader(tab: tab)
            Card {
                Eyebrow("Próximamente")
                Text(message)
                    .font(.spBody)
                    .foregroundStyle(Color.spTextMuted)
            }
        }
    }
}
