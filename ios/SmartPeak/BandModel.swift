import BandBridge
import BandProtocol
import Combine
import Foundation

/// Une BandBridge con la pantalla. BandClient avisa siempre en la cola principal.
final class BandModel: ObservableObject {
    @Published private(set) var state: BandClient.State = .idle
    @Published private(set) var snapshot: BandSnapshot?
    /// La lectura se ve, pero no se ha podido guardar en el móvil.
    @Published private(set) var saveFailed = false

    private let client = BandClient()

    init() {
        snapshot = SnapshotStore.load()
        client.onStateChange = { [weak self] state in self?.update(state) }
    }

    var isBusy: Bool {
        switch state {
        case .searching, .connecting, .reading: return true
        case .idle, .finished, .failed: return false
        }
    }

    func toggleReading() {
        if isBusy { client.cancel() } else { client.start() }
    }

    private func update(_ newState: BandClient.State) {
        state = newState
        guard case .finished(let reading) = newState else { return }
        snapshot = reading
        do {
            try SnapshotStore.save(reading)
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }
}

/// Guarda solo la última lectura: cifrada mientras el móvil está bloqueado y fuera de la copia de iCloud.
enum SnapshotStore {
    private static var file: URL { URL.applicationSupportDirectory.appending(path: "ultima-lectura.json") }

    static func load() -> BandSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(BandSnapshot.self, from: data)
    }

    static func save(_ snapshot: BandSnapshot) throws {
        try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic, .completeFileProtection])
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
