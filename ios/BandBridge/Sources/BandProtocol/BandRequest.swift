import Foundation

/// La pulsera tiene dos canales: paquetes fijos de 16 bytes y respuestas largas.
public enum BandChannel: Equatable {
    case small
    case large
}

/// Todo lo que la app puede pedirle a la pulsera. Es un tipo cerrado a propósito: solo hay LECTURAS.
/// El mismo protocolo tiene órdenes para apagarla, borrarla o cambiar ajustes; no se añaden aquí.
public enum BandRequest: Equatable {
    case battery
    case hrv(daysAgo: UInt8)
    /// `localMidnight`: medianoche del día pedido, en segundos, contada con la hora local como si fuera UTC.
    case heartRate(localMidnight: UInt32)
    case sleep

    public var channel: BandChannel {
        self == .sleep ? .large : .small
    }

    public var bytes: [UInt8] {
        switch self {
        case .battery:
            return Self.smallPacket([Command.battery])
        case .hrv(let daysAgo):
            return Self.smallPacket([Command.hrv, daysAgo])
        case .heartRate(let midnight):
            let littleEndian = (0..<4).map { UInt8(truncatingIfNeeded: midnight >> (8 * UInt32($0))) }
            return Self.smallPacket([Command.heartRate] + littleEndian)
        case .sleep:
            return [Command.large, Command.sleepType, 0x01, 0x00, 0xFF, 0x00, 0xFF]
        }
    }

    /// 15 bytes de contenido (relleno con ceros) y, en el último, la suma de todos.
    static func smallPacket(_ content: [UInt8]) -> [UInt8] {
        let body = content + [UInt8](repeating: 0, count: 15 - content.count)
        return body + [checksum(body)]
    }

    static func checksum<S: Sequence>(_ bytes: S) -> UInt8 where S.Element == UInt8 {
        bytes.reduce(0, &+)
    }
}

enum Command {
    static let battery: UInt8 = 0x03
    static let heartRate: UInt8 = 0x15
    static let hrv: UInt8 = 0x39
    static let large: UInt8 = 0xBC
    static let sleepType: UInt8 = 0x27
}

public enum BandError: Error, Equatable {
    case badChecksum
    case missingPacket
    case malformed
    case rejected
}
