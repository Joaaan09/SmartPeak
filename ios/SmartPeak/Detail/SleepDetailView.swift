import BandProtocol
import SwiftUI
import TodayKit

/// La noche por fases: barra apilada y lista, como en la web.
struct SleepDetailView: View {
    let sleep: SleepSummary?

    var body: some View {
        ScreenScroll {
            if let sleep {
                Eyebrow("Sueño · \(TodayFormat.night(sleep.day, now: .now))")
                Text(TodayFormat.duration(sleep.asleepMinutes))
                    .font(.spFigure)
                    .foregroundStyle(Color.spText)
                Card {
                    bar(sleep.phases)
                    ForEach(sleep.phases, id: \.phase) { row($0) }
                    Divider().overlay(Color.spLine)
                    Text("\(TodayFormat.clock(sleep.start)) → \(TodayFormat.clock(sleep.end))")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                        .accessibilityLabel("De \(TodayFormat.clock(sleep.start)) a \(TodayFormat.clock(sleep.end))")
                }
                Text("El total no cuenta los minutos despierto.")
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
            } else {
                Text("Sin desglose disponible.")
                    .font(.spBody)
                    .foregroundStyle(Color.spTextMuted)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// La lista de debajo dice lo mismo con texto: la barra no se lee en voz alta.
    private func bar(_ phases: [PhaseSummary]) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(phases, id: \.phase) { phase in
                    fill(phase.phase).frame(width: geometry.size.width * phase.share)
                }
            }
        }
        .frame(height: 16)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func row(_ phase: PhaseSummary) -> some View {
        HStack(spacing: 8) {
            fill(phase.phase)
                .frame(width: 10, height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .accessibilityHidden(true)
            Text(name(of: phase.phase))
                .font(.spBody)
            Spacer()
            Text(TodayFormat.duration(phase.minutes))
                .font(.spData)
            Text("\(Int((phase.share * 100).rounded()))%")
                .font(.spCaption)
                .foregroundStyle(Color.spTextMuted)
                .frame(minWidth: 40, alignment: .trailing)
        }
        .foregroundStyle(Color.spText)
        .accessibilityElement(children: .combine)
    }

    /// La profundidad se ve en la opacidad del color del sueño; despierto es neutro.
    private func fill(_ phase: SleepPhase) -> Color {
        switch phase {
        case .deep: return .spSleep
        case .rem: return .spSleep.opacity(0.72)
        case .light: return .spSleep.opacity(0.46)
        case .awake: return .spRingTrack
        }
    }

    private func name(of phase: SleepPhase) -> String {
        switch phase {
        case .deep: return "Profundo"
        case .rem: return "REM"
        case .light: return "Ligero"
        case .awake: return "Despierto"
        }
    }
}
