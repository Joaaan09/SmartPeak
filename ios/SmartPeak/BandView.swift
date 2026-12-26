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
                SeriesCard(title: "Pulso", unit: "lpm", color: .spHeartRate, series: model.snapshot?.heartRate)
                SleepCard(night: model.snapshot?.sleep)
                StepsCard(series: model.snapshot?.steps, unread: isUnread(.steps))
                SeriesCard(title: "SpO₂", unit: "%", color: .spText, series: model.snapshot?.spo2, unread: isUnread(.spo2))
                SeriesCard(
                    title: "Temperatura", unit: "°C", color: .spText, series: model.snapshot?.temperature,
                    unread: isUnread(.temperature), format: Format.degrees
                )
                SeriesCard(title: "Estrés", unit: "", color: .spText, series: model.snapshot?.stress, unread: isUnread(.stress))
            }
            .padding(18)
        }
        .background(Color.spBackground.ignoresSafeArea())
        // Fondo opaco bajo la hora y la batería: sin él, el contenido se ve pasar por detrás.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(Color.spBackground)
        }
    }

    private func isUnread(_ metric: BandMetric) -> Bool {
        model.snapshot?.unread?.contains(metric) ?? false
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
        case .finished(let reading):
            if reading.clockMismatch == true { return BandStatus.clockMismatch }
            return model.snapshot?.unread == nil ? "Lectura completa." : "Lectura hecha, pero falta algún dato."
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
    var showsHours = false
    var unread = false
    var format: (Int) -> String = { "\($0)" }

    var body: some View {
        Card {
            Eyebrow(title)
            if let series, let average = series.average, let minimum = series.minimum, let maximum = series.maximum {
                Figure(value: format(average), unit: unit.isEmpty ? nil : unit, color: color)
                Text("Media del \(series.day.formatted(Format.day)) · mín \(format(minimum)) · máx \(format(maximum))")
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
                NoData(unread: unread)
            }
        }
    }
}

private struct StepsCard: View {
    let series: DaySeries?
    let unread: Bool

    var body: some View {
        Card {
            Eyebrow("Pasos")
            if let series {
                Figure(value: series.total.formatted(Format.count), unit: nil, color: .spSteps)
                Text("Total del \(series.day.formatted(Format.day))")
                    .font(.spCaption)
                    .foregroundStyle(Color.spTextMuted)
            } else {
                NoData(unread: unread)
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
    var unread = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("—").font(.spFigure).foregroundStyle(Color.spTextFaint).accessibilityHidden(true)
            Text(unread ? "no se ha podido leer" : "sin dato").font(.spCaption).foregroundStyle(Color.spTextMuted)
        }
    }
}

private enum Format {
    private static let spanish = Locale(identifier: "es_ES")
    static let day = Date.FormatStyle(locale: spanish).day().month(.abbreviated)
    static let dateTime = Date.FormatStyle(locale: spanish).day().month(.abbreviated).hour().minute()
    static let count = IntegerFormatStyle<Int>(locale: spanish)

    /// De décimas de grado a «36,5».
    static func degrees(_ tenths: Int) -> String {
        (Double(tenths) / 10).formatted(.number.precision(.fractionLength(1)).locale(spanish))
    }

    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60 % 24, minute % 60)
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
