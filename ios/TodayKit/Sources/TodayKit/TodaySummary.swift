import BandProtocol
import Foundation

/// Lo que «Hoy» enseña de una lectura. Cada métrica es `nil` si la pulsera no trae nada de ella.
public struct TodaySummary {
    public let sleep: SleepSummary?
    public let heartRate: SeriesSummary?
    public let hrv: SeriesSummary?
    public let steps: StepsSummary?
    public let spo2: SeriesSummary?
    /// En décimas de grado.
    public let temperature: SeriesSummary?
    public let stress: SeriesSummary?
    /// Lo que no se ha podido leer, que no es lo mismo que no tener dato.
    public let unread: [BandMetric]

    public init(snapshot: BandSnapshot?, stepsGoal: Int = StepsGoal.standard) {
        sleep = snapshot?.sleep.flatMap(SleepSummary.init)
        heartRate = snapshot?.heartRate.flatMap(SeriesSummary.init)
        hrv = snapshot?.hrv.flatMap(SeriesSummary.init)
        steps = snapshot?.steps.flatMap { StepsSummary(series: $0, goal: stepsGoal) }
        spo2 = snapshot?.spo2.flatMap(SeriesSummary.init)
        temperature = snapshot?.temperature.flatMap(SeriesSummary.init)
        stress = snapshot?.stress.flatMap(SeriesSummary.init)
        unread = snapshot?.unread ?? []
    }
}

public struct StepsSummary: Equatable {
    public let day: Date
    public let total: Int
    public let goal: Int

    public init?(series: DaySeries, goal: Int = StepsGoal.standard) {
        guard !series.samples.isEmpty else { return nil }
        self.goal = goal
        day = series.day
        total = series.total
    }

    /// De 0 a 1: lo que llena el anillo.
    public var goalProgress: Double {
        min(Double(total) / Double(goal), 1)
    }
}

public struct PhaseSummary: Equatable {
    public let phase: SleepPhase
    public let minutes: Int
    /// Parte de la noche, de 0 a 1, contando los minutos despierto.
    public let share: Double
}

public struct SleepSummary: Equatable {
    public static let goalMinutes = 480

    /// Día en el que termina la noche.
    public let day: Date
    /// Sin los minutos despierto, como en la web.
    public let asleepMinutes: Int
    public let start: Int
    public let end: Int
    /// Solo las fases con minutos, de la más profunda a despierto.
    public let phases: [PhaseSummary]

    public init?(night: SleepNight) {
        let order: [SleepPhase] = [.deep, .rem, .light, .awake]
        let present = order
            .map { (phase: $0, minutes: night.minutes(in: $0)) }
            .filter { $0.minutes > 0 }
        let inBed = present.reduce(0) { $0 + $1.minutes }
        let asleep = inBed - night.minutes(in: .awake)
        guard asleep > 0 else { return nil }
        day = night.day
        asleepMinutes = asleep
        start = night.start
        end = night.end
        phases = present.map { PhaseSummary(phase: $0.phase, minutes: $0.minutes, share: Double($0.minutes) / Double(inBed)) }
    }

    /// De 0 a 1: lo que llena el anillo.
    public var goalProgress: Double {
        min(Double(asleepMinutes) / Double(Self.goalMinutes), 1)
    }
}

public struct SeriesSummary: Equatable {
    public let day: Date
    /// En orden de hora.
    public let samples: [MinuteSample]
    public let minimum: Int
    public let average: Int
    public let maximum: Int

    public init?(series: DaySeries) {
        guard let minimum = series.minimum, let average = series.average, let maximum = series.maximum else { return nil }
        day = series.day
        samples = series.samples.sorted { $0.minute < $1.minute }
        self.minimum = minimum
        self.average = average
        self.maximum = maximum
    }

    /// Las muestras partidas donde la pulsera dejó de medir, para no dibujar una línea sobre un hueco.
    /// Hay hueco cuando falta más de una medida: la distancia pasa del doble de la más corta de la serie.
    public var segments: [[MinuteSample]] {
        let points = perMinute
        let distances = zip(points.dropFirst(), points).map { $0.minute - $1.minute }
        guard let interval = distances.min() else { return [points] }
        var segments: [[MinuteSample]] = []
        for sample in points {
            if let last = segments.last?.last, sample.minute - last.minute <= interval * 2 {
                segments[segments.count - 1].append(sample)
            } else {
                segments.append([sample])
            }
        }
        return segments
    }

    /// Un punto por minuto: SpO₂ trae los dos extremos de cada hora y la línea pasa por el medio.
    private var perMinute: [MinuteSample] {
        Dictionary(grouping: samples, by: \.minute)
            .map { minute, group in
                let sum = group.reduce(0) { $0 + $1.value }
                return MinuteSample(minute: minute, value: Int((Double(sum) / Double(group.count)).rounded()))
            }
            .sorted { $0.minute < $1.minute }
    }

    /// La muestra más cercana a una hora, para recorrer la gráfica con el dedo.
    public func sample(nearest minute: Int) -> MinuteSample? {
        samples.min { abs($0.minute - minute) < abs($1.minute - minute) }
    }
}
