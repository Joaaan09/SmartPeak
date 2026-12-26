import BandProtocol
import Charts
import SwiftUI
import TodayKit

/// La tarjeta grande: sueño contra la meta de 8 h.
struct SleepHeroCard: View {
    let sleep: SleepSummary?
    let now: Date

    var body: some View {
        if let sleep {
            NavigationLink(value: TodayRoute.sleep) { card(sleep) }
                .buttonStyle(PressStyle())
        } else {
            card(nil)
        }
    }

    private func card(_ sleep: SleepSummary?) -> some View {
        let isTonight = sleep.map { TodayFormat.isToday($0.day, now: now) } ?? false
        return Card {
            VStack(spacing: 6) {
                Ring(progress: sleep?.goalProgress ?? 0, color: .spSleep) {
                    Text(sleep.map { TodayFormat.duration($0.asleepMinutes) } ?? "—")
                        .font(.spHeroFigure)
                        .foregroundStyle(isTonight ? Color.spText : Color.spTextMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Eyebrow("Sueño")
                }
                .padding(.bottom, 8)
                if let sleep {
                    Text("\(TodayFormat.clock(sleep.start)) → \(TodayFormat.clock(sleep.end))")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                    Text("\(TodayFormat.night(sleep.day, now: now)) · meta 8 h")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                } else {
                    Text("sin dato")
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Tarjeta pequeña: cifra, un hueco para su línea o su anillo y el pie. Sin `route` no se puede pulsar.
struct MetricCard<Trend: View>: View {
    let label: String
    let value: String?
    var unit = ""
    let caption: String
    /// La cifra de otro día se apaga.
    let isToday: Bool
    var route: TodayRoute?
    @ViewBuilder let trend: Trend

    var body: some View {
        if let route, value != nil {
            NavigationLink(value: route) { card }
                .buttonStyle(PressStyle())
        } else {
            card
        }
    }

    private var card: some View {
        Card {
            Eyebrow(label)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "—")
                    .font(.spCardFigure)
                    .foregroundStyle(isToday ? Color.spText : Color.spTextMuted)
                if value != nil, !unit.isEmpty {
                    Text(unit)
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            // El hueco se reserva aunque no haya nada, para que las dos tarjetas de la fila midan lo mismo.
            ZStack(alignment: .leading) {
                Color.clear
                trend
            }
            .frame(height: 30)
            Text(caption)
                .font(.spCaption)
                .foregroundStyle(Color.spTextMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Los pasos tienen meta, así que llevan anillo.
struct StepsGoalCard: View {
    let steps: StepsSummary?
    let unread: Bool
    let now: Date

    var body: some View {
        MetricCard(
            label: "Pasos",
            value: steps.map { TodayFormat.count($0.total) },
            caption: TodayFormat.caption("meta \(TodayFormat.goal(steps?.goal ?? StepsGoal.standard))", day: steps?.day, unread: unread, now: now),
            isToday: steps.map { TodayFormat.isToday($0.day, now: now) } ?? false
        ) {
            if let steps {
                Ring(progress: steps.goalProgress, color: .spSteps, size: 30, width: 4) { EmptyView() }
                    .accessibilityHidden(true)
            }
        }
    }
}

/// La línea de un día, de 00 a 24 h, cortada donde la pulsera no midió.
struct SeriesChart: View {
    let series: SeriesSummary
    let color: Color
    let unit: String

    var body: some View {
        Chart {
            ForEach(Array(series.segments.enumerated()), id: \.offset) { index, segment in
                ForEach(segment, id: \.minute) { sample in
                    if segment.count > 1 {
                        LineMark(x: .value("Hora", sample.minute), y: .value(unit, sample.value), series: .value("Tramo", index))
                            .foregroundStyle(color)
                            .accessibilityLabel(TodayFormat.clock(sample.minute))
                            .accessibilityValue("\(sample.value) \(unit)")
                    } else {
                        PointMark(x: .value("Hora", sample.minute), y: .value(unit, sample.value))
                            .symbolSize(12)
                            .foregroundStyle(color)
                            .accessibilityLabel(TodayFormat.clock(sample.minute))
                            .accessibilityValue("\(sample.value) \(unit)")
                    }
                }
            }
        }
        .chartXScale(domain: 0...1440)
        .chartYScale(domain: .automatic(includesZero: false))
    }
}

/// Anillo de progreso que se llena al aparecer (DESIGN.md §15).
struct Ring<Content: View>: View {
    let progress: Double
    let color: Color
    var size: CGFloat = 176
    var width: CGFloat = 13
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private var fill: Animation? { reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.8) }

    var body: some View {
        ZStack {
            Circle()
                .inset(by: width / 2)
                .stroke(Color.spRingTrack, lineWidth: width)
            if progress > 0 {
                Circle()
                    .inset(by: width / 2)
                    .trim(from: 0, to: shown ? progress : 0)
                    .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(fill, value: shown)
                    .animation(fill, value: progress)
            }
            VStack(spacing: 4) { content }
                .padding(.horizontal, width * 2)
        }
        .frame(width: size, height: size)
        .onAppear { shown = true }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.14), value: configuration.isPressed)
    }
}
