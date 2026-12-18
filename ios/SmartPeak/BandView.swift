import BandBridge
import BandProtocol
import SwiftUI

struct BandView: View {
    @ObservedObject var model: BandModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("SmartPeak")
                    .font(.spTitle)
                    .foregroundStyle(Color.spText)
                    .accessibilityAddTraits(.isHeader)
                bandCard
                SeriesCard(title: "VFC", unit: "ms", color: .spHRV, series: model.snapshot?.hrv, showsHours: true)
                SeriesCard(title: "Pulso", unit: "lpm", color: .spHeartRate, series: model.snapshot?.heartRate, showsHours: false)
                SleepCard(night: model.snapshot?.sleep)
            }
            .padding(18)
        }
        .background(Color.spBackground.ignoresSafeArea())
    }

    private var bandCard: some View {
        Card {
            Eyebrow("Pulsera")
            Text(status)
                .font(.spBody)
                .foregroundStyle(Color.spText)
            if let snapshot = model.snapshot {
                Text(lastReading(snapshot))
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
            }
            if model.saveFailed {
                Text("No se ha podido guardar en el móvil: se perderá al cerrar la app.")
                    .font(.spBody)
                    .foregroundStyle(Color.spText)
            }
            Button(action: model.toggleReading) {
                Text(model.isBusy ? "Cancelar" : "Leer pulsera")
                    .font(.spButton)
                    .foregroundStyle(Color.spAccentText)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color.spAccent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func lastReading(_ snapshot: BandSnapshot) -> String {
        let time = snapshot.readAt.formatted(Format.dateTime)
        guard let battery = snapshot.battery else { return "Leída \(time)" }
        return "Leída \(time) · batería \(battery) %"
    }

    private var status: String {
        switch model.state {
        case .idle: return model.snapshot == nil ? "Aún no hay datos. Acerca la pulsera y pulsa «Leer pulsera»." : "Lista para leer."
        case .searching: return "Buscando la pulsera… Puede tardar hasta dos minutos."
        case .connecting: return "Conectando…"
        case .reading: return "Leyendo los datos…"
        case .finished: return "Lectura completa."
        case .failed(let failure): return message(for: failure)
        }
    }

    private func message(for failure: BandClient.Failure) -> String {
        switch failure {
        case .bluetoothOff: return "El Bluetooth está apagado. Enciéndelo y vuelve a intentarlo."
        case .notAuthorized: return "SmartPeak no tiene permiso de Bluetooth. Actívalo en Ajustes > Privacidad y seguridad > Bluetooth."
        case .unsupported: return "Este dispositivo no se puede leer."
        case .notFound: return "No encuentro la pulsera. Acércala al móvil y cierra KSIX Ring."
        case .connectionLost: return "Se ha cortado la conexión. Vuelve a intentarlo."
        case .badResponse: return "La pulsera no ha respondido bien. Vuelve a intentarlo."
        }
    }
}

private struct SeriesCard: View {
    let title: String
    let unit: String
    let color: Color
    let series: DaySeries?
    let showsHours: Bool

    var body: some View {
        Card {
            Eyebrow(title)
            if let series, let average = series.average, let minimum = series.minimum, let maximum = series.maximum {
                Figure(value: "\(average)", unit: unit, color: color)
                Text("Media del \(series.day.formatted(Format.day)) · mín \(minimum) · máx \(maximum)")
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
                if showsHours {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(series.samples, id: \.minute) { sample in
                            Text("\(Format.clock(sample.minute)) \(sample.value)")
                                .font(.spData)
                                .foregroundStyle(Color.spText)
                        }
                    }
                }
            } else {
                NoData()
            }
        }
    }
}

private struct SleepCard: View {
    let night: SleepNight?

    var body: some View {
        Card {
            Eyebrow("Sueño")
            if let night {
                Figure(value: Format.duration(night.totalMinutes), unit: nil, color: .spSleep)
                Text("Noche del \(night.day.formatted(Format.day)) · \(Format.clock(night.start)) a \(Format.clock(night.end))")
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
                ForEach(SleepPhase.allCases, id: \.self) { phase in
                    HStack {
                        Text(name(of: phase)).font(.spBody)
                        Spacer()
                        Text(Format.duration(night.minutes(in: phase))).font(.spData)
                    }
                    .foregroundStyle(Color.spText)
                    .accessibilityElement(children: .combine)
                }
            } else {
                NoData()
            }
        }
    }

    private func name(of phase: SleepPhase) -> String {
        switch phase {
        case .light: return "Ligero"
        case .deep: return "Profundo"
        case .rem: return "REM"
        case .awake: return "Despierto"
        }
    }
}

private struct Figure: View {
    let value: String
    let unit: String?
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(value).font(.spFigure).foregroundStyle(color)
            if let unit {
                Text(unit).font(.spCaption).foregroundStyle(Color.spTextMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NoData: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("—").font(.spFigure).foregroundStyle(Color.spTextFaint).accessibilityHidden(true)
            Text("sin dato").font(.spCaption).foregroundStyle(Color.spTextMuted)
        }
    }
}

private enum Format {
    private static let spanish = Locale(identifier: "es_ES")
    static let day = Date.FormatStyle(locale: spanish).day().month(.abbreviated)
    static let dateTime = Date.FormatStyle(locale: spanish).day().month(.abbreviated).hour().minute()

    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60 % 24, minute % 60)
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
