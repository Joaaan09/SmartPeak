import Foundation

/// Une los paquetes de una serie del día (VFC, pulso, estrés). El paquete 0 anuncia cuántos hay y cada cuántos minutos es cada valor;
/// los demás traen los valores seguidos. Un valor 0 es «sin medida».
struct SeriesCollector {
    /// Dónde empiezan los valores en el paquete 1 (en los siguientes, siempre en el byte 2).
    let firstValueIndex: Int
    /// El día pedido, tal como lo repite el paquete 1 a partir del byte 2. Vacío si la serie no lo trae.
    var dayMark: [UInt8] = []
    private var total: Int?
    private var interval = 0
    private var nextIndex = 1
    private var values: [UInt8] = []

    init(firstValueIndex: Int) {
        self.firstValueIndex = firstValueIndex
    }

    /// Devuelve las muestras al completarse la serie, o `nil` si faltan paquetes.
    mutating func add(_ packet: [UInt8]) throws -> [MinuteSample]? {
        let index = Int(packet[1])
        if index == 0xFF { return [] }
        if index == 0 {
            total = Int(packet[2])
            interval = Int(packet[3])
            nextIndex = 1
            values = []
            guard Int(packet[2]) > 1, interval > 0 else { throw BandError.malformed }
            return nil
        }
        // Sin cabecera es un resto de una petición anterior.
        guard let total else { return nil }
        guard index == nextIndex else { throw BandError.missingPacket }
        // Una respuesta rezagada de otro día se descarta entera: guardarla pisaría el día pedido.
        if index == 1, Array(packet[2..<(2 + dayMark.count)]) != dayMark {
            self.total = nil
            return nil
        }
        values += packet[(index == 1 ? firstValueIndex : 2)..<15]
        nextIndex += 1
        guard index == total - 1 else { return nil }
        return values.enumerated().compactMap { slot, value in
            let minute = slot * interval
            return value > 0 && minute < 1440 ? MinuteSample(minute: minute, value: Int(value)) : nil
        }
    }
}

/// Une los paquetes de la actividad de un día: una cabecera (`F0`) y un paquete por tramo, con sus pasos.
struct ActivityCollector {
    /// Fecha que traen los tramos (año, mes y día en BCD), según el reloj de la pulsera. `nil` si no hay ninguno.
    private(set) var date: [UInt8]?
    private var started = false
    private var nextIndex = 0
    private var samples: [MinuteSample] = []

    /// Devuelve los tramos al completarse el día, o `nil` si faltan paquetes.
    mutating func add(_ packet: [UInt8]) throws -> [MinuteSample]? {
        if packet[1] == 0xFF { return [] }
        if packet[1] == 0xF0 {
            started = true
            nextIndex = 0
            samples = []
            date = nil
            // El byte 2 es cuántos tramos vienen.
            return packet[2] == 0 ? [] : nil
        }
        // Sin cabecera es un resto de una petición anterior.
        guard started else { return nil }
        // Bytes 1-3: fecha. Byte 4: cuarto de hora del día. Byte 5: número de paquete. Byte 6: cuántos son. Bytes 9 y 10: pasos.
        let index = Int(packet[5])
        guard index == nextIndex else { throw BandError.missingPacket }
        nextIndex += 1
        date = Array(packet[1...3])
        let minute = Int(packet[4]) * 15
        if minute < 1440 {
            samples.append(MinuteSample(minute: minute, value: Int(packet[9]) | Int(packet[10]) << 8))
        }
        return index == Int(packet[6]) - 1 ? samples : nil
    }
}

/// Une los trozos de una respuesta larga: `BC`, tipo, longitud (2), CRC (2) y contenido.
struct LargeCollector {
    let type: UInt8
    private var buffer: [UInt8] = []

    init(type: UInt8) {
        self.type = type
    }

    /// Devuelve el contenido al completarse cada respuesta, o `nil` si falta.
    mutating func add(_ chunk: [UInt8]) throws -> [UInt8]? {
        // Una respuesta empieza en un trozo nuevo; lo que no sea del tipo pedido es un resto de otra petición.
        if buffer.isEmpty {
            guard chunk.count >= 2, chunk[0] == Command.large, chunk[1] == type else { return nil }
        }
        buffer += chunk
        guard buffer.count >= 6 else { return nil }
        let length = Int(buffer[2]) | Int(buffer[3]) << 8
        guard buffer.count >= 6 + length else { return nil }
        let content = Array(buffer[6..<(6 + length)])
        guard crc16(content) == UInt16(buffer[4]) | UInt16(buffer[5]) << 8 else { throw BandError.badChecksum }
        buffer = []
        return content
    }
}

/// CRC-16/MODBUS.
func crc16(_ bytes: [UInt8]) -> UInt16 {
    var crc: UInt16 = 0xFFFF
    for byte in bytes {
        crc ^= UInt16(byte)
        for _ in 0..<8 {
            crc = crc & 1 == 1 ? (crc >> 1) ^ 0xA001 : crc >> 1
        }
    }
    return crc
}

struct RawNight: Equatable {
    let daysAgo: Int
    let start: Int
    let end: Int
    let stages: [SleepStage]
}

/// Contenido: número de noches y, por noche, días atrás, longitud, inicio (2), fin (2) y pares fase-minutos.
func decodeSleep(_ content: [UInt8]) throws -> [RawNight] {
    guard let count = content.first else { return [] }
    var nights: [RawNight] = []
    var index = 1
    for _ in 0..<Int(count) {
        guard index + 2 <= content.count else { throw BandError.malformed }
        let daysAgo = Int(content[index])
        let length = Int(content[index + 1])
        let body = index + 2
        guard length >= 4, length % 2 == 0, body + length <= content.count else { throw BandError.malformed }
        var stages: [SleepStage] = []
        for position in stride(from: body + 4, to: body + length, by: 2) {
            // Una fase desconocida se salta: mejor un hueco que etiquetarla mal.
            if let phase = SleepPhase(rawValue: content[position]) {
                stages.append(SleepStage(phase: phase, minutes: Int(content[position + 1])))
            }
        }
        nights.append(RawNight(
            daysAgo: daysAgo,
            start: Int(content[body]) | Int(content[body + 1]) << 8,
            end: Int(content[body + 2]) | Int(content[body + 3]) << 8,
            stages: stages
        ))
        index = body + length
    }
    return nights
}

struct RawDay: Equatable {
    let daysAgo: Int
    let samples: [MinuteSample]
}

/// Contenido: un bloque por día, con días atrás y dos valores (%) por cada una de las 24 horas. 0 es «sin medida».
/// Se guardan los dos: son los extremos de la hora y así no importa en qué orden vengan.
func decodeSpO2(_ content: [UInt8]) throws -> [RawDay] {
    let blockLength = 1 + 24 * 2
    guard content.count % blockLength == 0 else { throw BandError.malformed }
    return stride(from: 0, to: content.count, by: blockLength).map { block in
        var samples: [MinuteSample] = []
        for hour in 0..<24 {
            for value in content[(block + 1 + hour * 2)...(block + 2 + hour * 2)] where value > 0 {
                samples.append(MinuteSample(minute: hour * 60, value: Int(value)))
            }
        }
        return RawDay(daysAgo: Int(content[block]), samples: samples)
    }
}

/// Contenido de un día: días atrás, minutos entre valores y los valores. Cada uno es (°C − 20) × 10; 0 es «sin medida».
/// Las muestras salen en décimas de grado.
func decodeTemperature(_ content: [UInt8]) throws -> RawDay {
    guard content.count >= 2, content[1] > 0 else { throw BandError.malformed }
    let interval = Int(content[1])
    let samples = content.dropFirst(2).enumerated().compactMap { slot, raw -> MinuteSample? in
        let minute = slot * interval
        return raw > 0 && minute < 1440 ? MinuteSample(minute: minute, value: 200 + Int(raw)) : nil
    }
    return RawDay(daysAgo: Int(content[0]), samples: samples)
}
