import Foundation

public struct MinuteSample: Codable, Equatable {
    /// Minutos desde la medianoche.
    public let minute: Int
    public let value: Int

    public init(minute: Int, value: Int) {
        self.minute = minute
        self.value = value
    }
}

/// Lo que se puede saltar si la pulsera no responde: la lectura sigue y se avisa.
public enum BandMetric: String, Codable, Equatable {
    case stress
    case steps
    case spo2
    case temperature
}

public struct DaySeries: Codable, Equatable {
    public let day: Date
    public let samples: [MinuteSample]

    public init(day: Date, samples: [MinuteSample]) {
        self.day = day
        self.samples = samples
    }

    public var minimum: Int? { samples.map(\.value).min() }
    public var maximum: Int? { samples.map(\.value).max() }
    public var total: Int { samples.reduce(0) { $0 + $1.value } }
    public var average: Int? {
        guard !samples.isEmpty else { return nil }
        return Int((Double(total) / Double(samples.count)).rounded())
    }
}

public enum SleepPhase: UInt8, Codable, CaseIterable {
    case light = 2
    case deep = 3
    case rem = 4
    case awake = 5
}

public struct SleepStage: Codable, Equatable {
    public let phase: SleepPhase
    public let minutes: Int

    public init(phase: SleepPhase, minutes: Int) {
        self.phase = phase
        self.minutes = minutes
    }
}

public struct SleepNight: Codable, Equatable {
    /// Día en el que termina la noche.
    public let day: Date
    /// Minutos desde la medianoche. Si `start` es mayor que `end`, se durmió antes de medianoche.
    public let start: Int
    public let end: Int
    public let stages: [SleepStage]

    public init(day: Date, start: Int, end: Int, stages: [SleepStage]) {
        self.day = day
        self.start = start
        self.end = end
        self.stages = stages
    }

    public var totalMinutes: Int { start > end ? end + 1440 - start : end - start }

    public func minutes(in phase: SleepPhase) -> Int {
        stages.filter { $0.phase == phase }.reduce(0) { $0 + $1.minutes }
    }
}

public struct BandSnapshot: Codable, Equatable {
    public var readAt: Date
    public var battery: Int?
    /// Último día con datos de cada métrica; `nil` si la pulsera no guarda ninguno.
    public var hrv: DaySeries?
    public var heartRate: DaySeries?
    public var sleep: SleepNight?
    // Opcionales también por la lectura ya guardada en el móvil, que no los tiene.
    public var stress: DaySeries?
    /// Pasos de cada tramo; el total del día es `total`.
    public var steps: DaySeries?
    public var spo2: DaySeries?
    /// En décimas de grado: 365 son 36,5 °C.
    public var temperature: DaySeries?
    /// Lo que no se ha podido leer, que no es lo mismo que no tener dato.
    public var unread: [BandMetric]?

    public init(readAt: Date, battery: Int? = nil, hrv: DaySeries? = nil, heartRate: DaySeries? = nil, sleep: SleepNight? = nil) {
        self.readAt = readAt
        self.battery = battery
        self.hrv = hrv
        self.heartRate = heartRate
        self.sleep = sleep
    }
}
