import BandProtocol
import CoreBluetooth
import Foundation

/// Busca la pulsera, se conecta y hace una lectura. Solo envía lo que define `BandRequest`: lecturas.
/// Si hay que seguir conectado, al acabar no la suelta: queda suscrito para que iOS despierte la app cuando la pulsera
/// hable o vuelva al alcance. Cuándo leer lo decide quien escucha `onWake`; aquí no hay temporizadores que despierten.
/// Todo ocurre en la cola principal (es la que se le da a CoreBluetooth); los métodos públicos se llaman desde ella.
public final class BandClient: NSObject {
    public enum Failure: Equatable {
        case bluetoothOff
        case notAuthorized
        case unsupported
        case notFound
        case connectionLost
        case badResponse
    }

    public enum State: Equatable {
        case idle
        case searching
        case connecting
        case reading
        case finished(BandSnapshot)
        case failed(Failure)
    }

    public var onStateChange: ((State) -> Void)?
    /// La pulsera ha vuelto o ha mandado un aviso, y no se está leyendo.
    public var onWake: (() -> Void)?
    /// Para recordarla y poder pedir la conexión sin buscarla.
    public var onBandFound: ((UUID) -> Void)?
    /// Lo que se había leído de una lectura que acaba en error o se repite: hay que guardarlo igual.
    public var onPartialReading: ((BandSnapshot) -> Void)?

    private enum ID {
        static let advertised = CBUUID(string: "FE00")
        static let smallService = CBUUID(string: "6E40FFF0-B5A3-F393-E0A9-E50E24DCCA9E")
        static let smallWrite = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
        static let smallNotify = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
        static let largeService = CBUUID(string: "DE5BF728-D711-4E47-AF26-65E3012A5DC7")
        static let largeWrite = CBUUID(string: "DE5BF72A-D711-4E47-AF26-65E3012A5DC7")
        static let largeNotify = CBUUID(string: "DE5BF729-D711-4E47-AF26-65E3012A5DC7")
    }

    /// La pulsera se anuncia a ratos y conectar puede pasar de 30 s: con un margen corto se corta antes de tiempo.
    private static let connectionTimeout: TimeInterval = 120
    private static let responseTimeout: TimeInterval = 12
    private static let maxRetries = 3
    /// Con este nombre iOS devuelve la conexión a la app si la había cerrado por su cuenta.
    private static let restorationID = "app.smartpeak.pulsera"

    private var central: CBCentralManager?
    private var band: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    /// Suscrito a los dos canales en la conexión actual.
    private var isReady = false
    private var session: ReadingSession?
    private var since: Date?
    private var retries = 0
    private var reconnect = ReconnectPolicy()
    /// Desde cuándo está lista la conexión actual.
    private var readyAt: Date?
    /// El corte que viene lo ha pedido la app.
    private var isReleasing = false
    /// Hay pedida una conexión con pausa: para leer ya hay que pedirla de nuevo.
    private var pendingHasDelay = false
    /// iOS ha rechazado una conexión con pausa: no se vuelve a pedir así en esta ejecución.
    private var delayRejected = false
    /// Conexiones seguidas que ni se han llegado a hacer. Con un tope, para que un rechazo inmediato no sea un bucle que se coma la batería.
    private var failedInRow = 0
    private static let maxFailedInRow = 5
    private var timeout: DispatchWorkItem?
    private var knownBand: UUID?
    private var keepsConnection: Bool

    private var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public init(knownBand: UUID? = nil, keepsConnection: Bool = false) {
        self.knownBand = knownBand
        self.keepsConnection = keepsConnection
        super.init()
    }

    /// Al arrancar la app: iOS solo devuelve una conexión si el gestor se crea enseguida.
    public func activate() {
        if keepsConnection, knownBand != nil { makeCentral() }
    }

    public func setKeepsConnection(_ keeps: Bool) {
        keepsConnection = keeps
        if keeps {
            reconnect.reset()
            failedInRow = 0
            activate()
            standBy()
        } else if session == nil {
            release()
        }
    }

    /// `since`: cuándo fue la última lectura completa, para pedir solo desde ese día. Sin ella, toda la semana.
    public func start(since: Date? = nil) {
        guard session == nil else { return }
        self.since = since
        session = ReadingSession(since: since)
        retries = 0
        reconnect.reset()
        failedInRow = 0
        state = .searching
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            makeCentral()
        }
    }

    public func cancel() {
        guard session != nil else { return }
        finish(.idle)
    }

    /// Al crearlo, iOS pide permiso de Bluetooth la primera vez y luego avisa en centralManagerDidUpdateState.
    private func makeCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restorationID])
    }

    private func finish(_ final: State) {
        timeout?.cancel()
        session = nil
        central?.stopScan()
        var keeps = false
        if case .finished = final { keeps = keepsConnection && isReady && band?.state == .connected }
        if !keeps { release() }
        state = final
    }

    /// Suelta la conexión. Si hay que seguir conectado, la vuelve a pedir sin plazo.
    private func release() {
        isReady = false
        characteristics = [:]
        guard let band else {
            standBy()
            return
        }
        let waitForDisconnect = keepsConnection && band.state == .connected
        isReleasing = true
        central?.cancelPeripheralConnection(band)
        // Si estaba conectada, didDisconnectPeripheral avisa y ahí se vuelve a pedir.
        if !waitForDisconnect {
            self.band = nil
            standBy()
        }
    }

    /// Deja pedida la conexión (iOS la completa cuando la pulsera esté al alcance) y se suscribe.
    private func standBy() {
        guard keepsConnection, session == nil,
              let central, central.state == .poweredOn, let peripheral = band ?? knownPeripheral() else { return }
        if peripheral.state == .connected {
            guard !isReady else { return }
            attach(peripheral)
            peripheral.discoverServices([ID.smallService, ID.largeService])
        } else {
            // Pedirla dos veces no hace daño, y así no se pierde la petición si se acaba de anular otra.
            attach(peripheral)
            // La pausa la cuenta iOS, así que corre también con la app dormida.
            // Al encender el Bluetooth o al pedir una lectura se vuelve a intentar.
            guard failedInRow < Self.maxFailedInRow else { return }
            let delay = delayRejected ? 0 : Int(reconnect.delay)
            pendingHasDelay = delay > 0
            central.connect(peripheral, options: delay > 0 ? [CBConnectPeripheralOptionStartDelayKey: NSNumber(value: delay)] : nil)
        }
    }

    private func knownPeripheral() -> CBPeripheral? {
        guard let knownBand else { return nil }
        return central?.retrievePeripherals(withIdentifiers: [knownBand]).first
    }

    private func attach(_ peripheral: CBPeripheral) {
        band = peripheral
        characteristics = [:]
        isReady = false
        readyAt = nil
        peripheral.delegate = self
    }

    /// Si lo imprescindible ya está leído, un fallo no tira la lectura: se guarda lo que haya.
    private func fail(_ failure: Failure) {
        if let snapshot = session?.finishEarly() {
            finish(.finished(snapshot))
        } else {
            keepPartialReading()
            finish(.failed(failure))
        }
    }

    private func keepPartialReading() {
        if let partial = session?.partial { onPartialReading?(partial) }
    }

    private func schedule(after seconds: TimeInterval, _ action: @escaping () -> Void) {
        timeout?.cancel()
        let item = DispatchWorkItem(block: action)
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    // MARK: Buscar y conectar

    private func search() {
        guard let central, session != nil else { return }
        // Ya conectada y suscrita de la lectura anterior.
        if isReady, band?.state == .connected {
            sendCurrentRequest()
            return
        }
        state = .searching
        // Una conexión pedida con pausa haría esperar a la lectura: se anula y se vuelve a pedir sin ella.
        if pendingHasDelay, let band {
            pendingHasDelay = false
            isReleasing = true
            central.cancelPeripheralConnection(band)
        }
        schedule(after: Self.connectionTimeout) { [weak self] in self?.fail(.notFound) }
        // Si KSIX Ring la tiene conectada ya no se anuncia, pero iOS nos deja compartir esa conexión.
        let connected = central.retrieveConnectedPeripherals(withServices: [ID.smallService, ID.largeService])
        if let band, band.state == .connected {
            connect(band)
        } else if let found = connected.first(where: { Self.isBand($0.name) }) {
            connect(found)
        } else {
            // A la ya conocida se le deja pedida la conexión, que también avanza en segundo plano; y además se busca.
            if let known = band ?? knownPeripheral() {
                attach(known)
                central.connect(known)
            }
            central.scanForPeripherals(withServices: [ID.advertised])
        }
    }

    private static func isBand(_ name: String?) -> Bool {
        name?.uppercased().hasPrefix("KSIX") ?? false
    }

    private func connect(_ peripheral: CBPeripheral) {
        guard let central else { return }
        central.stopScan()
        attach(peripheral)
        state = .connecting
        schedule(after: Self.connectionTimeout) { [weak self] in self?.fail(.connectionLost) }
        if peripheral.state == .connected {
            peripheral.discoverServices([ID.smallService, ID.largeService])
        } else {
            central.connect(peripheral)
        }
    }

    private func ready() {
        guard !isReady else { return }
        isReady = true
        readyAt = Date()
        if session != nil {
            sendCurrentRequest()
        } else {
            onWake?()
        }
    }

    /// La pulsera no ha dejado suscribirse: en espera cuenta como fallo, y la siguiente conexión tarda más.
    private func setupFailed() {
        if session != nil {
            fail(.unsupported)
        } else {
            reconnect.dropped(connectedFor: nil, byApp: false)
            release()
        }
    }

    // MARK: Leer

    private func sendCurrentRequest() {
        // La lectura empieza cuando hay conexión, no cuando se pidió. Y si ha pasado la medianoche se repite entera:
        // los días se piden contando desde hoy y lo que falta caería en el día equivocado.
        if let snapshot = session?.snapshot, snapshot.battery == nil || !Calendar.current.isDateInToday(snapshot.readAt) {
            keepPartialReading()
            session = ReadingSession(since: since)
        }
        guard let band, let request = session?.request else { return }
        let target = request.channel == .small ? ID.smallWrite : ID.largeWrite
        guard let characteristic = characteristics[target] else {
            fail(.unsupported)
            return
        }
        state = .reading
        awaitResponse()
        band.writeValue(Data(request.bytes), for: characteristic, type: .withoutResponse)
    }

    private func awaitResponse() {
        schedule(after: Self.responseTimeout) { [weak self] in self?.retryStep() }
    }

    /// Tras un paso terminado, el siguiente vuelve a tener todos sus reintentos.
    private func advance(_ outcome: ReadingSession.Outcome) {
        retries = 0
        if outcome == .next {
            sendCurrentRequest()
        } else if let snapshot = session?.snapshot {
            finish(.finished(snapshot))
        }
    }

    private func retryStep() {
        guard retries < Self.maxRetries else {
            if let outcome = session?.skipStep() {
                advance(outcome)
            } else {
                fail(.badResponse)
            }
            return
        }
        retries += 1
        session?.restartStep()
        sendCurrentRequest()
    }

    private func lostConnection() {
        guard session != nil else { return }
        isReady = false
        characteristics = [:]
        if retries < Self.maxRetries {
            retries += 1
            session?.restartStep()
        } else {
            // Si el paso que corta la conexión se puede saltar, se salta y se vuelve a conectar.
            guard let outcome = session?.skipStep() else {
                fail(.connectionLost)
                return
            }
            retries = 0
            // Era el último: no hay que volver a conectar. `advance` cierra la lectura con lo que hay.
            if outcome == .finished {
                advance(outcome)
                return
            }
        }
        band = nil
        search()
    }

    /// La conexión se ha cortado o no se ha podido hacer.
    private func disconnected(_ peripheral: CBPeripheral) {
        let byApp = isReleasing
        isReleasing = false
        reconnect.dropped(connectedFor: readyAt.map { Date().timeIntervalSince($0) }, byApp: byApp)
        readyAt = nil
        if session != nil {
            // El aviso de una conexión que la app ya ha vuelto a pedir no es un corte de la lectura.
            if !byApp {
                lostConnection()
            } else if peripheral.state == .disconnected {
                band = nil
                isReady = false
                search()
            }
        } else {
            isReady = false
            characteristics = [:]
            standBy()
        }
    }
}

extension BandClient: CBCentralManagerDelegate {
    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
        attach(restored)
        // No se sabe si la conexión que dejó pedida llevaba pausa.
        pendingHasDelay = restored.state == .connecting
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            reconnect.reset()
            failedInRow = 0
            if session != nil {
                search()
            } else {
                central.stopScan()
                if keepsConnection { standBy() } else { release() }
            }
        case .poweredOff:
            isReleasing = false
            readyAt = nil
            band = nil
            isReady = false
            characteristics = [:]
            if session != nil { fail(.bluetoothOff) }
        case .unauthorized:
            if session != nil { fail(.notAuthorized) }
        case .unsupported:
            if session != nil { fail(.unsupported) }
        default: break // .unknown y .resetting: iOS volverá a avisar.
        }
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard session != nil, band?.state != .connected, Self.isBand(advertisedName ?? peripheral.name) else { return }
        // Si la que se esperaba era otra (se ha cambiado de pulsera), se deja de esperar.
        if let band, band != peripheral { central.cancelPeripheralConnection(band) }
        connect(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == band else { return }
        isReleasing = false
        pendingHasDelay = false
        failedInRow = 0
        knownBand = peripheral.identifier
        onBandFound?(peripheral.identifier)
        if session != nil {
            central.stopScan()
            state = .connecting
            schedule(after: Self.connectionTimeout) { [weak self] in self?.fail(.connectionLost) }
        }
        peripheral.discoverServices([ID.smallService, ID.largeService])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == band else { return }
        if pendingHasDelay {
            delayRejected = true
            pendingHasDelay = false
        }
        failedInRow += 1
        disconnected(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == band else { return }
        disconnected(peripheral)
    }
}

extension BandClient: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == band else { return }
        let services = peripheral.services ?? []
        guard error == nil, services.count >= 2 else {
            setupFailed()
            return
        }
        for service in services {
            peripheral.discoverCharacteristics([ID.smallWrite, ID.smallNotify, ID.largeWrite, ID.largeNotify], for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == band else { return }
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid] = characteristic
        }
        guard characteristics.count == 4, let small = characteristics[ID.smallNotify], let large = characteristics[ID.largeNotify] else { return }
        // Al recuperar una conexión puede que sigan suscritos.
        if small.isNotifying, large.isNotifying {
            ready()
        } else {
            peripheral.setNotifyValue(true, for: small)
            peripheral.setNotifyValue(true, for: large)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == band else { return }
        guard error == nil else {
            setupFailed()
            return
        }
        guard characteristics[ID.smallNotify]?.isNotifying == true, characteristics[ID.largeNotify]?.isNotifying == true else { return }
        ready()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == band, error == nil, let value = characteristic.value else { return }
        let channel: BandChannel
        switch characteristic.uuid {
        case ID.smallNotify: channel = .small
        case ID.largeNotify: channel = .large
        default: return
        }
        guard session != nil else {
            if BandNotice.matches([UInt8](value), on: channel) { onWake?() }
            return
        }
        do {
            guard let outcome = try session?.receive([UInt8](value), on: channel) else { return }
            if outcome != .waiting {
                advance(outcome)
            } else if channel == .large, session?.request?.channel == .large {
                // Respuestas de varios trozos y mensajes: el plazo cuenta desde el último recibido. En el canal corto
                // no se renueva, porque sus avisos sueltos podrían dejar la espera abierta para siempre.
                awaitResponse()
            }
        } catch {
            retryStep()
        }
    }
}
