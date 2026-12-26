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
                    Text(savedDays)
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                    if model.historySetAside {
                        Text("Hay un histórico que no se pudo abrir. Está apartado en el móvil, no borrado.")
                            .font(.spBody)
                            .foregroundStyle(Color.spText)
                    }
                    Toggle(isOn: $model.keepsConnection) {
                        Text("Seguir conectada a la pulsera")
                            .font(.spBody)
                            .foregroundStyle(Color.spText)
                    }
                    // Gris y no tinta: en tema oscuro la bola blanca se perdería.
                    .tint(Color.spTextMuted)
                    .frame(minHeight: 44)
                    Text("Lee sola sin abrir la app. Mientras, KSIX Ring no puede conectarse.")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                    Text("Si cierras la app deslizándola, deja de leer sola.")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                    Text("Tras un cambio de hora, o si la pulsera se queda sin batería, abre KSIX Ring una vez para ponerla en hora.")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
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
                Card {
                    Eyebrow("Meta de pasos")
                    Stepper(value: $model.stepsGoal, in: StepsGoal.range, step: StepsGoal.step) {
                        Text(TodayFormat.count(model.stepsGoal))
                            .font(.spCardFigure)
                            .foregroundStyle(Color.spText)
                    }
                    .accessibilityLabel("Meta de pasos")
                    .accessibilityValue("\(model.stepsGoal)")
                }
                Text("Todavía sin sesión: lo leído se queda en este móvil.")
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
            }
            .navigationTitle("Perfil")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var savedDays: String {
        guard let days = model.savedDays else { return "El histórico no se puede abrir ahora." }
        return days == 1 ? "1 día guardado" : "\(days) días guardados"
    }

    private var lastReading: String {
        guard let snapshot = model.snapshot else { return "Aún no se ha leído." }
        return "Leída \(TodayFormat.timeAgo(snapshot.readAt, now: .now))."
    }
}
