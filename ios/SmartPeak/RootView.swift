import SwiftUI

/// Las cuatro pestañas de la web (DESIGN.md §6 y §15).
struct RootView: View {
    @ObservedObject var model: BandModel

    var body: some View {
        TabView {
            TodayView(model: model)
                .tabItem { Label("Hoy", image: "TabToday") }
            PlaceholderView(tab: "Tendencias", message: "Aquí irá tu histórico de VFC, sueño y peso.")
                .tabItem { Label("Tendencias", image: "TabTrends") }
            PlaceholderView(tab: "Entreno", message: "Aquí irá la autorregulación según tu objetivo.")
                .tabItem { Label("Entreno", image: "TabTrain") }
            ProfileView(model: model)
                .tabItem { Label("Perfil", image: "TabProfile") }
        }
        .tint(Color.spText)
    }
}

/// Cabecera de pestaña: el «pico» de la marca y el nombre de la pestaña.
struct TabHeader: View {
    let tab: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            PeakMark()
                .stroke(Color.spText, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 20)
            Text("SmartPeak")
                .font(.spWordmark)
                .foregroundStyle(Color.spText)
            Text("· \(tab)")
                .font(.spButton)
                .foregroundStyle(Color.spTextMuted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SmartPeak, \(tab)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// El mismo trazo que client/src/components/PeakMark.tsx.
private struct PeakMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.width * 0.14, y: rect.height * 0.74))
        path.addLine(to: CGPoint(x: rect.width * 0.50, y: rect.height * 0.26))
        path.addLine(to: CGPoint(x: rect.width * 0.86, y: rect.height * 0.74))
        return path
    }
}

/// El fondo de la app y, encima, una franja opaca para que el contenido no se vea bajo la hora y la batería.
struct ScreenScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(Color.spBackground)
        }
        .background(Color.spBackground.ignoresSafeArea())
    }
}
