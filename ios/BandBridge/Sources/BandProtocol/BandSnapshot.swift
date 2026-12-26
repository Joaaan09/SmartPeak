import Foundation

public struct MinuteSample: Codable, Equatable {
    /// Minutos desde la medianoche.
    public let minute: Int
    public let value: Int

    public init(minute: Int, value: Int) {
        self.minute = minute
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minute = try container.decode(Int.self, forKey: .minute)
        value = try container.decode(Int.self, forKey: .value)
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

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decode(SleepPhase.self, forKey: .phase)
        minutes = try container.decode(Int.self, forKey: .minutes)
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

    // Lo guardado en el histórico se lee a mano: un campo nuevo va con `decodeIfPresent`, o los archivos de antes no abren.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        day = try container.decode(Date.self, forKey: .day)
        start = try container.decode(Int.self, forKey: .start)
        end = try container.decode(Int.self, forKey: .end)
        stages = try container.decodeIfPresent([SleepStage].self, forKey: .stages) ?? []
    }

    /// La misma noche, aunque esté puesta en otro día.
    public func matches(_ other: SleepNight) -> Bool {
        start == other.start && end == other.end && stages == other.stages
    }

    public var totalMinutes: Int { start > end ? end + 1440 - start : end - start }

    public func minutes(in phase: SleepPhase) -> Int {
        stages.filter { $0.phase == phase }.reduce(0) { $0 + $1.minutes }
    }
}

/// Todo lo leído de un día. Una métrica vacía es que no ha llegado nada, no que haya que borrarla.
public struct BandDay: Codable, Equatable {
    /// Medianoche local del día.
    public let day: Date
    public var hrv: [MinuteSample] = []
    public var heartRate: [MinuteSample] = []
    public var stress: [MinuteSample] = []
    public var steps: [MinuteSample] = []
    public var spo2: [MinuteSample] = []
    /// En décimas de grado.
    public var temperature: [MinuteSample] = []
    /// La noche que termina este día.
    public var sleep: SleepNight?

    public init(day: Date) {
        self.day = day
    }

    // Como en SleepNight: todo campo nuevo, con `decodeIfPresent`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        day = try container.decode(Date.self, forKey: .day)
        hrv = try container.decodeIfPresent([MinuteSample].self, forKey: .hrv) ?? []
        heartRate = try container.decodeIfPresent([MinuteSample].self, forKey: .heartRate) ?? []
        stress = try container.decodeIfPresent([MinuteSample].self, forKey: .stress) ?? []
        steps = try container.decodeIfPresent([MinuteSample].self, forKey: .steps) ?? []
        spo2 = try container.decodeIfPresent([MinuteSample].self, forKey: .spo2) ?? []
        temperature = try container.decodeIfPresent([MinuteSample].self, forKey: .temperature) ?? []
        sleep = try container.decodeIfPresent(SleepNight.self, forKey: .sleep)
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
    /// Cada día leído, del más antiguo al más nuevo: lo que se fusiona en el histórico.
    public var days: [BandDay]?
    /// Días anteriores en los que ha fallado alguna métrica.
    public var missedDays: [Date]?
    /// La pulsera marca otra fecha que el móvil (o no se puede comprobar): no se ha leído nada fechado.
    public var clockMismatch: Bool?
    /// La lectura acabó en error: trae solo lo que llegó antes.
    public var interrupted: Bool?

    /// Se ha leído todo lo que se puede volver a pedir más adelante: la siguiente lectura puede empezar aquí.
    /// El estrés no cuenta, porque la pulsera solo da el de hoy. Una lectura sin `days` es de antes del histórico.
    public var isComplete: Bool {
        days != nil && missedDays == nil && clockMismatch != true && interrupted != true
            && (unread ?? []).allSatisfy { $0 == .stress }
    }

    public init(readAt: Date, battery: Int? = nil, hrv: DaySeries? = nil, heartRate: DaySeries? = nil, sleep: SleepNight? = nil) {
        self.readAt = readAt
        self.battery = battery
        self.hrv = hrv
        self.heartRate = heartRate
        self.sleep = sleep
    }
}
