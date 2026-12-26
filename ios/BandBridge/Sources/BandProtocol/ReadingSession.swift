import Foundation

/// Una lectura completa, paso a paso: batería → VFC → pulso → sueño → estrés → pasos → SpO₂ → temperatura. No sabe nada de Bluetooth: dice qué pedir y traga respuestas.
/// Si se corta la conexión conserva lo leído, y `restartStep()` repite solo el paso que quedó a medias.
public struct ReadingSession {
    public enum Outcome: Equatable {
        /// Faltan paquetes, o el recibido no era para este paso.
        case waiting
        /// Paso terminado: hay que enviar el siguiente `request`.
        case next
        case finished
    }

    /// La pulsera guarda más o menos una semana.
    static let lastDayBack: UInt8 = 6

    private enum Step: Equatable {
        case battery
        case hrv(UInt8)
        case heartRate(UInt8)
        case sleep
        case stress
        case activity(UInt8)
        case spo2
        case temperature
        case done

        /// Lo que se puede saltar. Batería, VFC, pulso y sueño no.
        var metric: BandMetric? {
            switch self {
            case .stress: return .stress
            case .activity: return .steps
            case .spo2: return .spo2
            case .temperature: return .temperature
            case .battery, .hrv, .heartRate, .sleep, .done: return nil
            }
        }
    }

    public private(set) var snapshot: BandSnapshot
    private var step: Step = .battery
    private var series = SeriesCollector(firstValueIndex: 3)
    private var activity = ActivityCollector()
    private var large = LargeCollector(type: Command.sleepType)
    private let calendar: Calendar

    public init(now: Date = Date(), calendar: Calendar = .current) {
        snapshot = BandSnapshot(readAt: now)
        self.calendar = calendar
    }

    /// Qué hay que pedir ahora, o `nil` si ya está todo.
    public var request: BandRequest? {
        switch step {
        case .battery: return .battery
        case .hrv(let daysAgo): return .hrv(daysAgo: daysAgo)
        case .heartRate(let daysAgo): return .heartRate(localMidnight: localMidnight(daysAgo))
        case .sleep: return .sleep
        case .stress: return .stress
        case .activity(let daysAgo): return .activity(daysAgo: daysAgo)
        case .spo2: return .spo2
        case .temperature: return .temperature
        case .done: return nil
        }
    }

    public mutating func restartStep() {
        enter(step)
    }

    /// Da por perdido el paso actual y sigue. `nil` si es uno que no se puede saltar.
    public mutating func skipStep() -> Outcome? {
        guard let metric = step.metric else { return nil }
        markUnread(metric)
        switch step {
        case .stress: enter(.activity(0))
        case .activity: enter(.spo2)
        case .spo2: enter(.temperature)
        default: enter(.done)
        }
        return step == .done ? .finished : .next
    }

    /// Cierra la lectura con lo que haya, si lo imprescindible ya está leído. `nil` si todavía falta.
    public mutating func finishEarly() -> BandSnapshot? {
        guard step.metric != nil else { return nil }
        while skipStep() == .next {}
        return snapshot
    }

    private mutating func markUnread(_ metric: BandMetric) {
        // La temperatura llega día a día: si algo llegó, se enseña.
        if metric == .temperature, snapshot.temperature != nil { return }
        snapshot.unread = (snapshot.unread ?? []) + [metric]
    }

    public mutating func receive(_ packet: [UInt8], on channel: BandChannel) throws -> Outcome {
        guard let request, request.channel == channel else { return .waiting }
        if channel == .large { return try receiveLarge(packet) }

        // La pulsera también manda avisos sueltos: lo que no responde a esta petición se ignora.
        guard packet.count == 16, let command = request.bytes.first, packet[0] & 0x7F == command else { return .waiting }
        guard BandRequest.checksum(packet[0..<15]) == packet[15] else { throw BandError.badChecksum }
        guard packet[0] & 0x80 == 0 else { throw BandError.rejected }

        switch step {
        case .battery:
            snapshot.battery = Int(packet[1])
            enter(.hrv(0))
        case .hrv(let daysAgo):
            guard let samples = try series.add(packet) else { return .waiting }
            snapshot.hrv = daySeries(samples, daysAgo)
            let keepLooking = snapshot.hrv == nil && daysAgo < Self.lastDayBack
            enter(keepLooking ? .hrv(daysAgo + 1) : .heartRate(0))
        case .heartRate(let daysAgo):
            guard let samples = try series.add(packet) else { return .waiting }
            snapshot.heartRate = daySeries(samples, daysAgo)
            let keepLooking = snapshot.heartRate == nil && daysAgo < Self.lastDayBack
            enter(keepLooking ? .heartRate(daysAgo + 1) : .sleep)
        case .stress:
            guard let samples = try series.add(packet) else { return .waiting }
            snapshot.stress = daySeries(samples, 0)
            enter(.activity(0))
        case .activity(let daysAgo):
            guard let samples = try activity.add(packet) else { return .waiting }
            snapshot.steps = daySeries(samples, daysAgo)
            let keepLooking = snapshot.steps == nil && daysAgo < Self.lastDayBack
            enter(keepLooking ? .activity(daysAgo + 1) : .spo2)
        case .sleep, .spo2, .temperature, .done:
            return .waiting
        }
        return .next
    }

    private mutating func receiveLarge(_ chunk: [UInt8]) throws -> Outcome {
        guard let content = try large.add(chunk) else { return .waiting }
        switch step {
        case .sleep:
            let nights = try decodeSleep(content)
            if let last = nights.min(by: { $0.daysAgo < $1.daysAgo }) {
                snapshot.sleep = SleepNight(day: day(last.daysAgo), start: last.start, end: last.end, stages: last.stages)
            }
            enter(.stress)
        case .spo2:
            // El día más reciente que tenga alguna medida.
            for reading in try decodeSpO2(content).sorted(by: { $0.daysAgo < $1.daysAgo }) {
                snapshot.spo2 = daySeries(reading.samples, UInt8(reading.daysAgo))
                if snapshot.spo2 != nil { break }
            }
            enter(.temperature)
        case .temperature:
            // Llegan del más antiguo al de hoy: cada día con datos pisa al anterior.
            let reading = try decodeTemperature(content)
            if let series = daySeries(reading.samples, UInt8(reading.daysAgo)) {
                snapshot.temperature = series
            }
            guard reading.daysAgo == 0 else { return .waiting }
            enter(.done)
            return .finished
        case .battery, .hrv, .heartRate, .stress, .activity, .done:
            return .waiting
        }
        return .next
    }

    private mutating func enter(_ newStep: Step) {
        step = newStep
        activity = ActivityCollector()
        switch newStep {
        case .spo2: large = LargeCollector(type: Command.spo2Type)
        case .temperature: large = LargeCollector(type: Command.temperatureType)
        default: large = LargeCollector(type: Command.sleepType)
        }
        // En el pulso, el paquete 1 lleva la fecha en los bytes 2-5.
        if case .heartRate = newStep {
            series = SeriesCollector(firstValueIndex: 6)
        } else {
            series = SeriesCollector(firstValueIndex: 3)
        }
    }

    private func daySeries(_ samples: [MinuteSample], _ daysAgo: UInt8) -> DaySeries? {
        var valid = samples
        if daysAgo == 0 {
            // En las horas de hoy que aún no han llegado puede quedar un valor viejo de otro día.
            let time = calendar.dateComponents([.hour, .minute], from: snapshot.readAt)
            let nowMinute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            valid = samples.filter { $0.minute <= nowMinute }
        }
        return valid.isEmpty ? nil : DaySeries(day: day(Int(daysAgo)), samples: valid)
    }

    private func day(_ daysAgo: Int) -> Date {
        let today = calendar.startOfDay(for: snapshot.readAt)
        return calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
    }

    private func localMidnight(_ daysAgo: UInt8) -> UInt32 {
        let midnight = day(Int(daysAgo))
        return UInt32(Int(midnight.timeIntervalSince1970) + calendar.timeZone.secondsFromGMT(for: midnight))
    }
}
