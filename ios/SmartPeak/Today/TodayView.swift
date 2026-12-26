import BandBridge
import BandProtocol
import SwiftUI
import TodayKit

enum TodayRoute: Hashable {
    case sleep, heartRate, hrv
}

/// «Hoy» con lo que la pulsera deja en el móvil. Preparación llegará cuando la app hable con el servidor (DESIGN.md §15).
struct TodayView: View {
    @ObservedObject var model: BandModel

    var body: some View {
        NavigationStack {
            // Cada minuto, para que «hace X» y «hoy/ayer» no se queden viejos.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                content(now: context.date)
            }
            .navigationTitle("Hoy")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: TodayRoute.self) { detail($0) }
        }
    }

    private func content(now: Date) -> some View {
        let today = TodaySummary(snapshot: model.snapshot, stepsGoal: model.stepsGoal)
        return ScreenScroll {
            TabHeader(tab: "Hoy")
            SyncRow(model: model, now: now)
            if let notice {
                Card {
                    Text(notice)
                        .font(.spBody)
                        .foregroundStyle(Color.spText)
                }
            }
            SleepHeroCard(sleep: today.sleep, now: now)
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    seriesCard("FC reposo", today.heartRate, value: today.heartRate.map { "\($0.minimum)" }, unit: "lpm",
                               kind: "mín", color: .spHeartRate, route: .heartRate, now: now)
                    seriesCard("VFC", today.hrv, value: today.hrv.map { "\($0.average)" }, unit: "ms",
                               kind: "media", color: .spHRV, route: .hrv, now: now)
                }
                GridRow {
                    StepsGoalCard(steps: today.steps, unread: today.unread.contains(.steps), now: now)
                    seriesCard("SpO₂", today.spo2, value: today.spo2.map { "\($0.average)" }, unit: "%",
                               kind: "media", color: .spText, unread: today.unread.contains(.spo2), now: now)
                }
                GridRow {
                    seriesCard("Temperatura", today.temperature, value: today.temperature.map { TodayFormat.degrees($0.average) }, unit: "°C",
                               kind: "media", color: .spText, unread: today.unread.contains(.temperature), now: now)
                    // Tinta y sin semáforo: el estrés de la pulsera puede no ser una medida real.
                    seriesCard("Estrés", today.stress, value: today.stress.map { "\($0.average)" }, unit: "",
                               kind: "media", color: .spText, unread: today.unread.contains(.stress), now: now)
                }
            }
        }
    }

    /// Una métrica sin meta: en vez de anillo, la línea del día.
    private func seriesCard(
        _ label: String, _ series: SeriesSummary?, value: String?, unit: String, kind: String, color: Color,
        route: TodayRoute? = nil, unread: Bool = false, now: Date
    ) -> some View {
        MetricCard(
            label: label,
            value: value,
            unit: unit,
            caption: TodayFormat.caption(kind, day: series?.day, unread: unread, now: now),
            isToday: series.map { TodayFormat.isToday($0.day, now: now) } ?? false,
            route: route
        ) {
            if let series {
                SeriesChart(series: series, color: color, unit: unit)
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Lo que hay que saber además de los datos: un fallo, una espera larga o que aún no hay nada.
    private var notice: String? {
        if let message = BandStatus.message(for: model.state) { return message }
        if model.saveFailed { return "No se ha podido guardar en el móvil: se perderá al cerrar la app." }
        if model.snapshot == nil { return "Aún no hay datos. Acerca la pulsera y pulsa «Leer pulsera»." }
        return nil
    }

    @ViewBuilder
    private func detail(_ route: TodayRoute) -> some View {
        let today = TodaySummary(snapshot: model.snapshot)
        switch route {
        case .sleep:
            SleepDetailView(sleep: today.sleep)
        case .heartRate:
            SeriesDetailView(label: "FC reposo", unit: "lpm", color: .spHeartRate, series: today.heartRate, figure: today.heartRate?.minimum)
        case .hrv:
            SeriesDetailView(label: "VFC", unit: "ms", color: .spHRV, series: today.hrv, figure: today.hrv?.average)
        }
    }
}

private struct SyncRow: View {
    @ObservedObject var model: BandModel
    let now: Date

    var body: some View {
        // Con la letra grande del sistema no cabe en una línea y el botón baja.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                status
                Spacer(minLength: 8)
                button
            }
            VStack(alignment: .leading, spacing: 8) {
                status
                button
            }
        }
    }

    private var status: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(readToday ? Color.spPositive : Color.spTextFaint)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(text)
                .font(.spCaption)
                .foregroundStyle(Color.spTextMuted)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var button: some View {
        Button(action: model.toggleReading) {
            Text(model.isBusy ? "Cancelar" : "Leer pulsera")
                .font(.spButton)
                .foregroundStyle(Color.spAccentText)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Color.spAccent, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }

    private var readToday: Bool {
        guard let snapshot = model.snapshot else { return false }
        return TodayFormat.isToday(snapshot.readAt, now: now)
    }

    private var text: String {
        if let progress = BandStatus.progress(for: model.state) { return progress }
        guard let snapshot = model.snapshot else { return "Sin lecturas" }
        let ago = "Leída \(TodayFormat.timeAgo(snapshot.readAt, now: now))"
        guard let battery = snapshot.battery else { return ago }
        return "\(ago) · \(battery) %"
    }
}
