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
    /// Solo hay el de hoy.
    case stress
    case activity(daysAgo: UInt8)
    /// Ayer y hoy, en una sola respuesta.
    case spo2
    /// Desde hace `daysBack` días hasta hoy, en una respuesta por día. Comprobado contra la pulsera: 2 y 6.
    case temperature(daysBack: UInt8)

    public var channel: BandChannel {
        switch self {
        case .sleep, .spo2, .temperature: return .large
        case .battery, .hrv, .heartRate, .stress, .activity: return .small
        }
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
            return Self.largePacket(Command.sleepType, [0xFF])
        case .stress:
            return Self.smallPacket([Command.stress])
        case .activity(let daysAgo):
            return Self.smallPacket([Command.activity, daysAgo, 0x0F, 0x00, 0x5F, 0x01])
        case .spo2:
            return Self.largePacket(Command.spo2Type, [0x01])
        case .temperature(let daysBack):
            return Self.largePacket(Command.temperatureType, [daysBack])
        }
    }

    /// `BC`, tipo, longitud (2), CRC del contenido (2) y contenido.
    static func largePacket(_ type: UInt8, _ content: [UInt8]) -> [UInt8] {
        let crc = crc16(content)
        return [Command.large, type, UInt8(content.count), 0x00, UInt8(truncatingIfNeeded: crc), UInt8(truncatingIfNeeded: crc >> 8)] + content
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
    static let stress: UInt8 = 0x37
    static let activity: UInt8 = 0x43
    static let large: UInt8 = 0xBC
    static let temperatureType: UInt8 = 0x25
    static let sleepType: UInt8 = 0x27
    static let spo2Type: UInt8 = 0x2A
}

public enum BandError: Error, Equatable {
    case badChecksum
    case missingPacket
    case malformed
    case rejected
}
