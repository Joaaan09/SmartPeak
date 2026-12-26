import BandProtocol
import Foundation

/// Cuándo lee la app sola: al abrirla, al volver a ella y cuando la pulsera da señales en segundo plano.
public enum ReadPolicy {
    /// Entre una lectura hecha y la siguiente automática.
    public static let interval: TimeInterval = 30 * 60
    /// Entre dos intentos, salgan como salgan: es lo que impide leer en bucle cuando la lectura falla.
    public static let retryInterval: TimeInterval = 5 * 60

    public static func shouldRead(lastRead: Date?, lastAttempt: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        // Cerca de medianoche la pulsera puede ir ya en otro día que el móvil.
        guard !Midnight.isNear(now, calendar: calendar) else { return false }
        func passed(_ date: Date?, _ interval: TimeInterval) -> Bool {
            guard let date else { return true }
            let elapsed = now.timeIntervalSince(date)
            // Una fecha futura es un reloj que se ha movido: no debe parar las lecturas hasta que se alcance.
            return elapsed >= interval || elapsed < 0
        }
        return passed(lastRead, interval) && passed(lastAttempt, retryInterval)
    }

    /// El intento se apunta al empezar y también al acabar: buscar la pulsera puede llevar minutos, y contando solo
    /// desde el principio una lectura fallida se repetiría en cuanto terminase.
    public static func attemptDate(previous: Date?, wasReading: Bool, isReading: Bool, now: Date) -> Date? {
        wasReading != isReading ? now : previous
    }
}
