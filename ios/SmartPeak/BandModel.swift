import BandBridge
import BandProtocol
import Combine
import Foundation
import TodayKit
import UIKit

/// Une BandBridge con la pantalla. BandClient avisa siempre en la cola principal.
@MainActor
final class BandModel: ObservableObject {
    @Published private(set) var state: BandClient.State = .idle
    @Published private(set) var snapshot: BandSnapshot?
    /// La lectura se ve, pero no se ha podido guardar en el móvil.
    @Published private(set) var saveFailed = false
    /// Días en el histórico; `nil` si no se puede abrir ahora.
    @Published private(set) var savedDays: Int?
    /// Hay un histórico que no se pudo abrir y está apartado.
    @Published private(set) var historySetAside = false
    @Published var stepsGoal: Int {
        didSet { Settings.stepsGoal = stepsGoal }
    }
    @Published var keepsConnection: Bool {
        didSet {
            Settings.keepsConnection = keepsConnection
            client.setKeepsConnection(keepsConnection)
        }
    }

    private let client: BandClient
    private var history: History?
    /// La lectura en curso la ha empezado la app: si falla, no se enseña error.
    private var isQuiet = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    init() {
        let snapshot = SnapshotStore.load()
        let isFirstHistory = !HistoryStore.exists
        var history = HistoryStore.open()
        // La lectura guardada antes de haber histórico entra como sus primeros días.
        if isFirstHistory, let snapshot, snapshot.days == nil {
            history?.merge(snapshot)
            if let history { try? HistoryStore.save(history) }
        }
        self.snapshot = snapshot
        self.history = history
        savedDays = history?.days.count
        historySetAside = HistoryStore.hasAside
        stepsGoal = Settings.stepsGoal
        keepsConnection = Settings.keepsConnection
        client = BandClient(knownBand: Settings.knownBand, keepsConnection: Settings.keepsConnection)
        client.onStateChange = { [weak self] state in self?.update(state) }
        client.onBandFound = { Settings.knownBand = $0 }
        client.onWake = { [weak self] in self?.readIfDue() }
        client.onPartialReading = { [weak self] reading in self?.keepInHistory(reading) }
        client.activate()
    }

    var isBusy: Bool {
        switch state {
        case .searching, .connecting, .reading: return true
        case .idle, .finished, .failed: return false
        }
    }

    func toggleReading() {
        if isBusy { client.cancel() } else { read(quiet: false) }
    }

    /// Al abrir la app y al volver a ella.
    func becomeActive() {
        // Si iOS abrió la app antes del primer desbloqueo, ahora ya se pueden leer los archivos.
        if snapshot == nil { snapshot = SnapshotStore.load() }
        if history == nil { history = HistoryStore.open() }
        savedDays = history?.days.count
        historySetAside = HistoryStore.hasAside
        refreshAlerts(reading: nil, askPermission: AlertState.shouldAskPermission(after: snapshot, isActive: true))
        readIfDue()
    }

    private func readIfDue() {
        // La primera lectura la pide el usuario: es cuando iOS pregunta por el Bluetooth.
        guard !isBusy, snapshot != nil || Settings.knownBand != nil,
              ReadPolicy.shouldRead(lastRead: snapshot?.readAt, lastAttempt: Settings.lastAttempt, now: Date()) else { return }
        read(quiet: true)
    }

    private func read(quiet: Bool) {
        isQuiet = quiet
        if history == nil { history = HistoryStore.open() }
        client.start(since: history?.lastCompleteRead)
    }

    private func update(_ newState: BandClient.State) {
        let wasReading = isBusy
        if case .failed = newState, isQuiet {
            state = .idle
        } else {
            state = newState
        }
        Settings.lastAttempt = ReadPolicy.attemptDate(
            previous: Settings.lastAttempt, wasReading: wasReading, isReading: isBusy, now: Date()
        )
        // Unos segundos más si la app pasa a segundo plano a media lectura.
        if isBusy { holdBackgroundTime(true) }
        guard case .finished(let reading) = newState else {
            if !isBusy { holdBackgroundTime(false) }
            return
        }
        // Con la pulsera en otra fecha no ha llegado nada nuevo: se sigue enseñando lo de antes.
        if reading.clockMismatch != true {
            snapshot = reading
            saveFailed = !save(reading)
        }
        refreshAlerts(
            reading: reading,
            askPermission: AlertState.shouldAskPermission(after: reading, isActive: UIApplication.shared.applicationState == .active)
        )
    }

    private func save(_ reading: BandSnapshot) -> Bool {
        var saved = keepInHistory(reading)
        do {
            try SnapshotStore.save(reading)
        } catch {
            saved = false
        }
        return saved
    }

    /// También para lecturas a medias: fusionar no borra y solo una completa mueve el punto de partida de la siguiente.
    @discardableResult
    private func keepInHistory(_ reading: BandSnapshot) -> Bool {
        if history == nil { history = HistoryStore.open() }
        historySetAside = HistoryStore.hasAside
        guard history != nil else { return false }
        history?.merge(reading)
        savedDays = history?.days.count
        do {
            if let history { try HistoryStore.save(history) }
        } catch {
            return false
        }
        return true
    }

    private func refreshAlerts(reading: BandSnapshot?, askPermission: Bool) {
        Task {
            await Notifier.refresh(reading: reading, stepsGoal: stepsGoal, askPermission: askPermission)
            if !isBusy { holdBackgroundTime(false) }
        }
    }

    private func holdBackgroundTime(_ hold: Bool) {
        if hold, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in self?.holdBackgroundTime(false) }
        } else if !hold, backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
