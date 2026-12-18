import Foundation

/// Una lectura completa, paso a paso: batería → VFC → pulso → sueño. No sabe nada de Bluetooth: dice qué pedir y traga respuestas.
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
        case done
    }

    public private(set) var snapshot: BandSnapshot
    private var step: Step = .battery
    private var series = SeriesCollector(firstValueIndex: 3)
    private var large = LargeCollector()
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
        case .done: return nil
        }
    }

    public mutating func restartStep() {
        enter(step)
    }

    public mutating func receive(_ packet: [UInt8], on channel: BandChannel) throws -> Outcome {
        guard let request, request.channel == channel else { return .waiting }
        if channel == .large {
            guard let content = try large.add(packet) else { return .waiting }
            let nights = try decodeSleep(content)
            if let last = nights.min(by: { $0.daysAgo < $1.daysAgo }) {
                snapshot.sleep = SleepNight(day: day(last.daysAgo), start: last.start, end: last.end, stages: last.stages)
            }
            enter(.done)
            return .finished
        }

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
        case .sleep, .done:
            return .waiting
        }
        return .next
    }

    private mutating func enter(_ newStep: Step) {
        step = newStep
        large = LargeCollector()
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
