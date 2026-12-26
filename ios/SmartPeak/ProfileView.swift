import BandProtocol
import SwiftUI
import TodayKit

struct ProfileView: View {
    @ObservedObject var model: BandModel

    var body: some View {
        NavigationStack {
            ScreenScroll {
                TabHeader(tab: "Perfil")
                Card {
                    Eyebrow("Pulsera")
                    Text(lastReading)
                        .font(.spBody)
                        .foregroundStyle(Color.spText)
                    if let battery = model.snapshot?.battery {
                        Text("Batería \(battery) %")
                            .font(.spCaption)
                            .foregroundStyle(Color.spTextMuted)
                    }
                    NavigationLink {
                        BandView(model: model)
                    } label: {
                        Text("Datos en bruto")
                            .font(.spButton)
                            .foregroundStyle(Color.spText)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(Capsule().strokeBorder(Color.spLine, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
                Text("Todavía sin sesión: lo leído se queda en este móvil.")
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
            }
            .navigationTitle("Perfil")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var lastReading: String {
        guard let snapshot = model.snapshot else { return "Aún no se ha leído." }
        return "Leída \(TodayFormat.timeAgo(snapshot.readAt, now: .now))."
    }
}
