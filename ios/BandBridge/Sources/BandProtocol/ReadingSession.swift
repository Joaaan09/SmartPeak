import Foundation

/// Una lectura, paso a paso: batería, los pasos (que dicen qué fecha marca la pulsera), lo de hoy (VFC → pulso → sueño →
/// estrés → SpO₂ → temperatura) y después los días anteriores de VFC, pulso y pasos. No sabe nada de Bluetooth: dice qué
/// pedir y traga respuestas.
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
        /// Pasos, para saber la fecha de la pulsera antes de fechar nada contando días: hoy y, si no hay, hacia atrás.
        case clock(UInt8)
        case hrv(UInt8)
        case heartRate(UInt8)
        case sleep
        case stress
        case activity(UInt8)
        case spo2
        case temperature
        case done

        /// Lo de hoy que se puede saltar. Batería, VFC, pulso y sueño no.
        var metric: BandMetric? {
            switch self {
            case .stress: return .stress
            case .clock(0): return .steps
            case .spo2: return .spo2
            case .temperature: return .temperature
            case .battery, .clock, .hrv, .heartRate, .activity, .sleep, .done: return nil
            }
        }

        /// El día anterior que pide este paso, si es de uno: todos se pueden saltar.
        var previousDay: UInt8? {
            switch self {
            case .hrv(let daysAgo), .heartRate(let daysAgo), .activity(let daysAgo): return daysAgo > 0 ? daysAgo : nil
            case .battery, .clock, .sleep, .stress, .spo2, .temperature, .done: return nil
            }
        }
    }

    public private(set) var snapshot: BandSnapshot
    private var step: Step = .battery
    private var series = SeriesCollector(firstValueIndex: 3)
    private var activity = ActivityCollector()
    private var large = LargeCollector(type: Command.sleepType)
    /// Hasta qué día hacia atrás hay que leer.
    private let daysBack: UInt8
    private var temperatureDaysRead: Set<Int> = []
    /// Batería, VFC, pulso y sueño de hoy ya están.
    private var essentialsRead = false
    private let calendar: Calendar

    /// `since`: cuándo fue la última lectura completa. Se lee desde ese día (como mínimo, hoy y ayer); sin fecha, toda la semana.
    public init(now: Date = Date(), since: Date? = nil, calendar: Calendar = .current) {
        snapshot = BandSnapshot(readAt: now)
        snapshot.days = []
        self.calendar = calendar
        daysBack = Self.daysBack(since: since, now: now, calendar: calendar)
    }

    private static func daysBack(since: Date?, now: Date, calendar: Calendar) -> UInt8 {
        guard let since else { return lastDayBack }
        let from = calendar.startOfDay(for: since)
        let days = calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: now)).day
        // Una fecha posterior a hoy es un reloj que se ha movido: se lee todo.
        guard let days, days >= 0 else { return lastDayBack }
        return UInt8(min(max(days, 1), Int(lastDayBack)))
    }

    /// Qué hay que pedir ahora, o `nil` si ya está todo.
    public var request: BandRequest? {
        switch step {
        case .battery: return .battery
        case .clock(let daysAgo): return .activity(daysAgo: daysAgo)
        case .hrv(let daysAgo): return .hrv(daysAgo: daysAgo)
        case .heartRate(let daysAgo): return .heartRate(localMidnight: localMidnight(daysAgo))
        case .sleep: return .sleep
        case .stress: return .stress
        case .activity(let daysAgo): return .activity(daysAgo: daysAgo)
        case .spo2: return .spo2
        case .temperature: return .temperature(daysBack: daysBack > 2 ? Self.lastDayBack : 2)
        case .done: return nil
        }
    }

    public mutating func restartStep() {
        enter(step)
    }

    /// Lo leído hasta ahora, para no perderlo si la lectura acaba en error. `nil` si no hay ningún dato de ningún día.
    public var partial: BandSnapshot? {
        guard snapshot.days?.isEmpty == false else { return nil }
        var partial = snapshot
        partial.interrupted = true
        return partial
    }

    /// Da por perdido el paso actual y sigue. `nil` si es uno que no se puede saltar.
    public mutating func skipStep() -> Outcome? {
        // Sin los pasos de hoy queda probar con los de ayer; sin ninguno, la fecha se queda sin comprobar.
        if case .clock(let daysAgo) = step {
            guard daysAgo == 0 else { return withoutClock() }
            markUnread(.steps)
            return go(.clock(1))
        }
        if let metric = step.metric {
            markUnread(metric)
        } else if let daysAgo = step.previousDay {
            markMissed(Int(daysAgo))
        } else {
            return nil
        }
        return advance()
    }

    /// Cierra la lectura con lo que haya, si lo imprescindible ya está leído. `nil` si todavía falta.
    public mutating func finishEarly() -> BandSnapshot? {
        guard essentialsRead else { return nil }
        while skipStep() == .next {}
        return snapshot
    }

    private mutating func markUnread(_ metric: BandMetric) {
        // La temperatura llega día a día: si algo llegó, se enseña y solo se anotan los días que faltan.
        if metric == .temperature, !temperatureDaysRead.isEmpty {
            markMissedTemperature()
            return
        }
        snapshot.unread = (snapshot.unread ?? []) + [metric]
    }

    private mutating func markMissed(_ daysAgo: Int) {
        let date = day(daysAgo)
        if snapshot.missedDays?.contains(date) == true { return }
        snapshot.missedDays = (snapshot.missedDays ?? []) + [date]
    }

    private mutating func markMissedTemperature() {
        for daysAgo in 0...Int(daysBack) where !temperatureDaysRead.contains(daysAgo) {
            markMissed(daysAgo)
        }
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
        case .clock(let daysAgo):
            guard let samples = try activity.add(packet) else { return .waiting }
            guard let date = activity.date else {
                return daysAgo < Self.lastDayBack ? go(.clock(daysAgo + 1)) : withoutClock()
            }
            guard date == bcdDate(Int(daysAgo)) else { return closeForClock() }
            keep(samples, daysAgo, in: \.steps, latest: \.steps)
            return go(.hrv(0))
        case .hrv(let daysAgo):
            guard let samples = try series.add(packet) else { return .waiting }
            keep(samples, daysAgo, in: \.hrv, latest: \.hrv)
        case .heartRate(let daysAgo):
            guard let samples = try series.add(packet) else { return .waiting }
            keep(samples, daysAgo, in: \.heartRate, latest: \.heartRate)
        case .stress:
            guard let samples = try series.add(packet) else { return .waiting }
            keep(samples, 0, in: \.stress, latest: \.stress)
        case .activity(let daysAgo):
            guard let samples = try activity.add(packet) else { return .waiting }
            // Tramos de otro día: es una respuesta rezagada y se descarta entera.
            if let date = activity.date, date != bcdDate(Int(daysAgo)) {
                activity = ActivityCollector()
                return .waiting
            }
            keep(samples, daysAgo, in: \.steps, latest: \.steps)
        case .sleep, .spo2, .temperature, .done:
            return .waiting
        }
        return advance()
    }

    private mutating func receiveLarge(_ chunk: [UInt8]) throws -> Outcome {
        guard let content = try large.add(chunk) else { return .waiting }
        switch step {
        case .sleep:
            for night in try decodeSleep(content) {
                let new = SleepNight(day: day(night.daysAgo), start: night.start, end: night.end, stages: night.stages)
                // Si un día trae dos, se queda la más larga.
                record(new.day) { if new.totalMinutes >= ($0.sleep?.totalMinutes ?? 0) { $0.sleep = new } }
            }
            snapshot.sleep = snapshot.days?.last { $0.sleep != nil }?.sleep
            essentialsRead = true
        case .spo2:
            for reading in try decodeSpO2(content) {
                keep(reading.samples, UInt8(reading.daysAgo), in: \.spo2, latest: \.spo2)
            }
        case .temperature:
            // Llegan del más antiguo al de hoy, que cierra el paso.
            let reading = try decodeTemperature(content)
            temperatureDaysRead.insert(reading.daysAgo)
            keep(reading.samples, UInt8(reading.daysAgo), in: \.temperature, latest: \.temperature)
            guard reading.daysAgo == 0 else { return .waiting }
            markMissedTemperature()
        case .battery, .clock, .hrv, .heartRate, .stress, .activity, .done:
            return .waiting
        }
        return advance()
    }

    /// Guarda la serie en su día y, si es la más reciente con datos, también como la que se enseña.
    private mutating func keep(
        _ samples: [MinuteSample], _ daysAgo: UInt8,
        in field: WritableKeyPath<BandDay, [MinuteSample]>, latest: WritableKeyPath<BandSnapshot, DaySeries?>
    ) {
        guard let series = daySeries(samples, daysAgo) else { return }
        record(series.day) { $0[keyPath: field] = series.samples }
        if series.day >= snapshot[keyPath: latest]?.day ?? .distantPast {
            snapshot[keyPath: latest] = series
        }
    }

    private mutating func record(_ date: Date, _ change: (inout BandDay) -> Void) {
        var days = snapshot.days ?? []
        var record = days.first { $0.day == date } ?? BandDay(day: date)
        change(&record)
        days.removeAll { $0.day == date }
        days.append(record)
        snapshot.days = days.sorted { $0.day < $1.day }
    }

    private mutating func advance() -> Outcome {
        go(stepAfter(step))
    }

    private mutating func go(_ newStep: Step) -> Outcome {
        enter(newStep)
        return step == .done ? .finished : .next
    }

    /// Ningún día ha dicho su fecha: se da por buena salvo cerca de medianoche, que es cuando puede ir en otro día.
    private mutating func withoutClock() -> Outcome {
        Midnight.isNear(snapshot.readAt, calendar: calendar) ? closeForClock() : go(.hrv(0))
    }

    /// Con otra fecha no se lee nada más: todo lo que viene contado en días caería donde no es.
    private mutating func closeForClock() -> Outcome {
        snapshot.clockMismatch = true
        return go(.done)
    }

    private func stepAfter(_ current: Step) -> Step {
        switch current {
        case .battery: return .clock(0)
        case .clock: return .hrv(0)
        case .hrv(0): return .heartRate(0)
        case .heartRate(0): return .sleep
        case .sleep: return .stress
        case .stress: return .spo2
        case .spo2: return .temperature
        case .temperature: return .hrv(1)
        case .hrv(let daysAgo):
            return isWanted(daysAgo + 1, found: snapshot.hrv != nil) ? .hrv(daysAgo + 1) : .heartRate(1)
        case .heartRate(let daysAgo):
            if isWanted(daysAgo + 1, found: snapshot.heartRate != nil) { return .heartRate(daysAgo + 1) }
            // Si hoy no ha dado los pasos, no se insiste con los días anteriores.
            return snapshot.unread?.contains(.steps) == true ? .done : .activity(1)
        case .activity(let daysAgo):
            return isWanted(daysAgo + 1, found: snapshot.steps != nil) ? .activity(daysAgo + 1) : .done
        case .done: return .done
        }
    }

    /// Los días pedidos se leen todos; más atrás solo se sigue mientras no haya aparecido ningún dato que enseñar.
    private func isWanted(_ daysAgo: UInt8, found: Bool) -> Bool {
        daysAgo <= Self.lastDayBack && (daysAgo <= daysBack || !found)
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
        // Las respuestas repiten el día pedido: la VFC, los días atrás; el pulso, la medianoche.
        switch newStep {
        case .hrv(let daysAgo): series.dayMark = [daysAgo]
        case .heartRate: series.dayMark = Array(request?.bytes[1...4] ?? [])
        default: break
        }
    }

    private func bcdDate(_ daysAgo: Int) -> [UInt8] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: day(daysAgo))
        let values: [Int] = [(parts.year ?? 0) % 100, parts.month ?? 0, parts.day ?? 0]
        return values.map { (value: Int) -> UInt8 in UInt8(value / 10 * 16 + value % 10) }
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
