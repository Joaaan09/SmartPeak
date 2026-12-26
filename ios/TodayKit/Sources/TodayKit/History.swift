import BandProtocol
import Foundation

/// El histórico, un registro por día. Fusionar nunca borra: lo que una lectura no trae se queda como estaba.
/// Aquí no hay archivos: la app guarda lo que da `encoded()` y lo abre con `History(data:)`.
public struct History: Codable, Equatable {
    public static let currentVersion = 1

    public enum Failure: Error, Equatable {
        /// El archivo es de un formato que esta app no conoce: se aparta, no se sobrescribe.
        case unknownVersion(Int)
    }

    public private(set) var version = History.currentVersion
    /// Por clave `aaaa-mm-dd` del calendario local.
    public private(set) var days: [String: BandDay] = [:]
    /// Desde cuándo tiene que leer la siguiente lectura.
    public private(set) var lastCompleteRead: Date?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case version, days, lastCompleteRead
    }

    // Lo guardado se lee a mano: un campo nuevo va con `decodeIfPresent`, o los archivos de antes no abren.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        days = try container.decodeIfPresent([String: BandDay].self, forKey: .days) ?? [:]
        lastCompleteRead = try container.decodeIfPresent(Date.self, forKey: .lastCompleteRead)
    }

    public init(data: Data) throws {
        struct Header: Decodable { let version: Int }
        let version = try JSONDecoder().decode(Header.self, from: data).version
        guard version == Self.currentVersion else { throw Failure.unknownVersion(version) }
        self = try JSONDecoder().decode(History.self, from: data)
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public enum Opened: Equatable {
        case ready(History)
        /// No se puede leer ahora (móvil recién encendido y bloqueado): no se toca.
        case unavailable
        /// Se lee pero no se entiende: hay que apartarlo antes de escribir otro.
        case broken
    }

    /// Qué hacer con el archivo guardado. Solo se empieza de cero si no hay archivo.
    public static func open(fileExists: Bool, read: () throws -> Data) -> Opened {
        guard fileExists else { return .ready(History()) }
        guard let data = try? read() else { return .unavailable }
        guard let history = try? History(data: data) else { return .broken }
        return .ready(history)
    }

    private static let asidePrefix = "historico-apartado-"

    /// Nombre con el que se aparta un archivo que no se entiende.
    public static func asideName(at date: Date) -> String {
        "\(asidePrefix)\(Int(date.timeIntervalSince1970)).json"
    }

    public static func hasAside(in fileNames: [String]) -> Bool {
        fileNames.contains { $0.hasPrefix(asidePrefix) }
    }

    public static func key(for day: Date, calendar: Calendar = .current) -> String {
        // Siempre gregoriano, aunque el móvil use otro calendario: solo importa su zona horaria.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public mutating func merge(_ snapshot: BandSnapshot, calendar: Calendar = .current) {
        // Del más antiguo al más nuevo: cada noche se compara con la de la víspera ya fusionada.
        for new in (snapshot.days ?? Self.days(of: snapshot)).sorted(by: { $0.day < $1.day }) {
            let key = Self.key(for: new.day, calendar: calendar)
            var record = Self.merge(days[key] ?? BandDay(day: new.day), new)
            mergeNight(new.sleep, into: &record, calendar: calendar)
            store(record, key: key)
        }
        if snapshot.isComplete { lastCompleteRead = snapshot.readAt }
    }

    /// Dos noches idénticas en días seguidos son la misma fechada dos veces (la pulsera iba en otro día): vale la primera.
    /// Por lo demás, una noche solo sustituye a otra si es igual o más larga: una lectura a medias no la recorta.
    private mutating func mergeNight(_ night: SleepNight?, into record: inout BandDay, calendar: Calendar) {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: record.day)
            .flatMap { days[Self.key(for: $0, calendar: calendar)]?.sleep }
        // La copia ya guardada se quita, y así la noche de verdad puede entrar aunque sea más corta.
        if let old = record.sleep, let yesterday, old.matches(yesterday) { record.sleep = nil }
        guard let night, yesterday.map(night.matches) != true else { return }
        if night.totalMinutes >= record.sleep?.totalMinutes ?? 0 { record.sleep = night }
        // Y si estaba copiada en el día siguiente, se quita de allí.
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: record.day) else { return }
        let key = Self.key(for: tomorrow, calendar: calendar)
        if var next = days[key], next.sleep?.matches(night) == true {
            next.sleep = nil
            store(next, key: key)
        }
    }

    /// Un día sin nada no cuenta como guardado.
    private mutating func store(_ record: BandDay, key: String) {
        days[key] = record == BandDay(day: record.day) ? nil : record
    }

    private static func merge(_ old: BandDay, _ new: BandDay) -> BandDay {
        var day = old
        day.hrv = merge(old.hrv, new.hrv)
        day.heartRate = merge(old.heartRate, new.heartRate)
        day.stress = merge(old.stress, new.stress)
        day.steps = merge(old.steps, new.steps)
        day.spo2 = merge(old.spo2, new.spo2)
        day.temperature = merge(old.temperature, new.temperature)
        return day
    }

    /// A igual minuto manda la lectura nueva, sustituyendo todas sus muestras (SpO₂ trae dos).
    private static func merge(_ old: [MinuteSample], _ new: [MinuteSample]) -> [MinuteSample] {
        guard !new.isEmpty else { return old }
        let minutes = Set(new.map(\.minute))
        return (old.filter { !minutes.contains($0.minute) } + new).sorted { ($0.minute, $0.value) < ($1.minute, $1.value) }
    }

    /// Las lecturas guardadas antes del histórico no tienen `days`: se rehacen con lo que enseñaban.
    private static func days(of snapshot: BandSnapshot) -> [BandDay] {
        let series: [(DaySeries?, WritableKeyPath<BandDay, [MinuteSample]>)] = [
            (snapshot.hrv, \.hrv), (snapshot.heartRate, \.heartRate), (snapshot.stress, \.stress),
            (snapshot.steps, \.steps), (snapshot.spo2, \.spo2), (snapshot.temperature, \.temperature),
        ]
        var days: [BandDay] = series.compactMap { series, field in
            guard let series else { return nil }
            var day = BandDay(day: series.day)
            day[keyPath: field] = series.samples
            return day
        }
        if let night = snapshot.sleep {
            var day = BandDay(day: night.day)
            day.sleep = night
            days.append(day)
        }
        return days
    }
}
