import BandProtocol
import Foundation
import TodayKit

/// Los archivos de la app: cifrados hasta el primer desbloqueo tras encender (en segundo plano hay que poder escribir
/// con el móvil bloqueado) y fuera de la copia de iCloud.
private enum AppFile {
    static func url(_ name: String) -> URL {
        URL.applicationSupportDirectory.appending(path: name)
    }

    static func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

/// La última lectura, que es lo que enseñan las pantallas.
enum SnapshotStore {
    private static var file: URL { AppFile.url("ultima-lectura.json") }

    static func load() -> BandSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(BandSnapshot.self, from: data)
    }

    static func save(_ snapshot: BandSnapshot) throws {
        try AppFile.write(JSONEncoder().encode(snapshot), to: file)
    }
}

enum HistoryStore {
    private static var file: URL { AppFile.url("historico.json") }

    static var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    static var hasAside: Bool {
        let names = try? FileManager.default.contentsOfDirectory(atPath: URL.applicationSupportDirectory.path)
        return History.hasAside(in: names ?? [])
    }

    /// `nil` si ahora no se puede usar. Un archivo que no se entiende se aparta; nunca se escribe encima.
    static func open() -> History? {
        switch History.open(fileExists: exists, read: { try Data(contentsOf: file) }) {
        case .ready(let history): return history
        case .unavailable: return nil
        case .broken:
            let aside = AppFile.url(History.asideName(at: Date()))
            do {
                try FileManager.default.moveItem(at: file, to: aside)
            } catch {
                return nil
            }
            return History()
        }
    }

    static func save(_ history: History) throws {
        try AppFile.write(history.encoded(), to: file)
    }
}

/// Preferencias y lo poco que hay que recordar entre arranques. Aquí no va biometría.
enum Settings {
    private static var defaults: UserDefaults { .standard }

    static var stepsGoal: Int {
        get { defaults.object(forKey: "stepsGoal") as? Int ?? StepsGoal.standard }
        set { defaults.set(newValue, forKey: "stepsGoal") }
    }

    static var keepsConnection: Bool {
        get { defaults.object(forKey: "keepsConnection") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "keepsConnection") }
    }

    static var knownBand: UUID? {
        get { defaults.string(forKey: "knownBand").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "knownBand") }
    }

    static var lastAttempt: Date? {
        get { defaults.object(forKey: "lastAttempt") as? Date }
        set { defaults.set(newValue, forKey: "lastAttempt") }
    }

    static var alerts: AlertState {
        get { defaults.data(forKey: "alerts").flatMap { try? JSONDecoder().decode(AlertState.self, from: $0) } ?? AlertState() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "alerts") }
    }
}
