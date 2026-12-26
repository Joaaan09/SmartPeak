import BandProtocol
import Charts
import SwiftUI
import TodayKit

/// Un día de una métrica: cifra, gráfica que se recorre con el dedo y mín/media/máx.
struct SeriesDetailView: View {
    let label: String
    let unit: String
    let color: Color
    let series: SeriesSummary?
    let figure: Int?

    @State private var selectedMinute: Int?

    // A mano: con un @State privado, el inicializador automático no se ve desde otro archivo.
    init(label: String, unit: String, color: Color, series: SeriesSummary?, figure: Int?) {
        self.label = label
        self.unit = unit
        self.color = color
        self.series = series
        self.figure = figure
    }

    var body: some View {
        ScreenScroll {
            if let series, let figure {
                Eyebrow("\(label) · \(TodayFormat.day(series.day, now: .now))")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(figure)")
                        .font(.spFigure)
                        .foregroundStyle(Color.spText)
                    Text(unit)
                        .font(.spCaption)
                        .foregroundStyle(Color.spTextMuted)
                }
                .accessibilityElement(children: .combine)
                Card { chart(series) }
                Card {
                    HStack {
                        stat("Mín", series.minimum)
                        stat("Media", series.average)
                        stat("Máx", series.maximum)
                    }
                }
            } else {
                Text("Sin desglose disponible.")
                    .font(.spBody)
                    .foregroundStyle(Color.spTextMuted)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func chart(_ series: SeriesSummary) -> some View {
        let selected = selectedMinute.flatMap { series.sample(nearest: $0) }
        // Lo que hay bajo el dedo se escribe arriba: en un globo lo taparía la mano.
        Text(selected.map { "\(TodayFormat.clock($0.minute)) · \($0.value) \(unit)" } ?? "Arrastra por la gráfica")
            .font(.spData)
            .foregroundStyle(selected == nil ? Color.spTextMuted : Color.spText)
        SeriesChart(series: series, color: color, unit: unit)
            .chartBackground { proxy in
                GeometryReader { geometry in
                    if let selected, let x = proxy.position(forX: selected.minute), let plot = proxy.plotFrame {
                        Rectangle()
                            .fill(Color.spTextFaint)
                            .frame(width: 1, height: geometry[plot].height)
                            .position(x: geometry[plot].minX + x, y: geometry[plot].midY)
                    }
                }
            }
            .chartXSelection(value: $selectedMinute)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [0, 360, 720, 1080, 1440]) { value in
                    AxisGridLine().foregroundStyle(Color.spLine)
                    AxisValueLabel {
                        if let minute = value.as(Int.self) {
                            Text("\(minute / 60)").font(.spCaption).foregroundStyle(Color.spTextMuted)
                        }
                    }
                }
            }
            .frame(height: 180)
    }

    private func stat(_ name: String, _ value: Int) -> some View {
        VStack(spacing: 4) {
            Eyebrow(name)
            Text("\(value)")
                .font(.spData)
                .foregroundStyle(Color.spText)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
