import BandProtocol
import CoreBluetooth
import Foundation

/// Busca la pulsera, se conecta y hace una lectura completa. Solo envía lo que define `BandRequest`: lecturas.
/// Todo ocurre en la cola principal (es la que se le da a CoreBluetooth); `start()` y `cancel()` se llaman desde ella.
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

    private var central: CBCentralManager?
    private var band: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var session: ReadingSession?
    private var retries = 0
    private var timeout: DispatchWorkItem?

    private var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public func start() {
        guard session == nil else { return }
        session = ReadingSession()
        retries = 0
        state = .searching
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            // Al crearlo, iOS pide permiso de Bluetooth la primera vez y luego avisa en centralManagerDidUpdateState.
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    public func cancel() {
        guard session != nil else { return }
        finish(.idle)
    }

    private func finish(_ final: State) {
        timeout?.cancel()
        session = nil
        central?.stopScan()
        if let band { central?.cancelPeripheralConnection(band) }
        band = nil
        characteristics = [:]
        state = final
    }

    /// Si lo imprescindible ya está leído, un fallo no tira la lectura: se guarda lo que haya.
    private func fail(_ failure: Failure) {
        if let snapshot = session?.finishEarly() {
            finish(.finished(snapshot))
        } else {
            finish(.failed(failure))
        }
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
        state = .searching
        schedule(after: Self.connectionTimeout) { [weak self] in self?.fail(.notFound) }
        // Si KSIX Ring la tiene conectada ya no se anuncia, pero iOS nos deja compartir esa conexión.
        let connected = central.retrieveConnectedPeripherals(withServices: [ID.smallService, ID.largeService])
        if let known = connected.first(where: { Self.isBand($0.name) }) {
            connect(known)
        } else {
            central.scanForPeripherals(withServices: [ID.advertised])
        }
    }

    private static func isBand(_ name: String?) -> Bool {
        name?.uppercased().hasPrefix("KSIX") ?? false
    }

    private func connect(_ peripheral: CBPeripheral) {
        guard let central else { return }
        central.stopScan()
        band = peripheral
        characteristics = [:]
        peripheral.delegate = self
        state = .connecting
        schedule(after: Self.connectionTimeout) { [weak self] in self?.fail(.connectionLost) }
        central.connect(peripheral)
    }

    // MARK: Leer

    private func sendCurrentRequest() {
        guard let band, let request = session?.request else { return }
        let target = request.channel == .small ? ID.smallWrite : ID.largeWrite
        guard let characteristic = characteristics[target] else {
            fail(.unsupported)
            return
        }
        state = .reading
        schedule(after: Self.responseTimeout) { [weak self] in self?.retryStep() }
        band.writeValue(Data(request.bytes), for: characteristic, type: .withoutResponse)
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
}

extension BandClient: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard session != nil else { return }
        switch central.state {
        case .poweredOn: search()
        case .poweredOff: fail(.bluetoothOff)
        case .unauthorized: fail(.notAuthorized)
        case .unsupported: fail(.unsupported)
        default: break // .unknown y .resetting: iOS volverá a avisar.
        }
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard session != nil, band == nil, Self.isBand(advertisedName ?? peripheral.name) else { return }
        connect(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == band else { return }
        peripheral.discoverServices([ID.smallService, ID.largeService])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == band else { return }
        lostConnection()
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == band else { return }
        lostConnection()
    }
}

extension BandClient: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == band else { return }
        let services = peripheral.services ?? []
        guard error == nil, services.count >= 2 else {
            fail(.unsupported)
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
        peripheral.setNotifyValue(true, for: small)
        peripheral.setNotifyValue(true, for: large)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == band else { return }
        guard error == nil else {
            fail(.unsupported)
            return
        }
        guard characteristics[ID.smallNotify]?.isNotifying == true, characteristics[ID.largeNotify]?.isNotifying == true else { return }
        sendCurrentRequest()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == band, error == nil, let value = characteristic.value else { return }
        let channel: BandChannel
        switch characteristic.uuid {
        case ID.smallNotify: channel = .small
        case ID.largeNotify: channel = .large
        default: return
        }
        do {
            guard let outcome = try session?.receive([UInt8](value), on: channel), outcome != .waiting else { return }
            advance(outcome)
        } catch {
            retryStep()
        }
    }
}
