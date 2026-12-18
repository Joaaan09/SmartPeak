import XCTest
@testable import BandProtocol

/// Todos los datos son inventados. Los valores esperados están calculados a mano, no con el código que se prueba.
final class BandProtocolTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    /// 10 de enero de 2030, 12:40 en Madrid.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2030, month: 1, day: 10, hour: 12, minute: 40))!
    }

    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2030, month: 1, day: day))!
    }

    /// Rellena hasta 15 bytes y añade la suma.
    private func packet(_ bytes: [UInt8]) -> [UInt8] {
        let body = bytes + [UInt8](repeating: 0, count: 15 - bytes.count)
        return body + [UInt8(body.reduce(0) { $0 + Int($1) } % 256)]
    }

    private func newSession() -> ReadingSession {
        ReadingSession(now: now, calendar: calendar)
    }

    private func sessionAtHRV() throws -> ReadingSession {
        var session = newSession()
        XCTAssertEqual(try session.receive(packet([0x03, 80]), on: .small), .next)
        return session
    }

    private func sessionAtHeartRate() throws -> ReadingSession {
        var session = try sessionAtHRV()
        for _ in 0...6 { _ = try session.receive(packet([0x39, 0xFF]), on: .small) }
        return session
    }

    private func sessionAtSleep() throws -> ReadingSession {
        var session = try sessionAtHeartRate()
        for _ in 0...6 { _ = try session.receive(packet([0x15, 0xFF]), on: .small) }
        return session
    }

    // MARK: Peticiones

    func testRequestBytes() {
        XCTAssertEqual(BandRequest.battery.bytes, [3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3])
        // 0x39 + 3 = 0x3C
        XCTAssertEqual(BandRequest.hrv(daysAgo: 3).bytes, [0x39, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x3C])
        // Little endian; 0x15 + 4 + 3 + 2 + 1 = 0x1F
        XCTAssertEqual(BandRequest.heartRate(localMidnight: 0x01020304).bytes, [0x15, 4, 3, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x1F])
        XCTAssertEqual(BandRequest.sleep.bytes, [0xBC, 0x27, 1, 0, 0xFF, 0, 0xFF])
    }

    func testChecksumWrapsAround() {
        // 200 + 100 = 300; 300 - 256 = 44
        XCTAssertEqual(BandRequest.checksum([200, 100]), 44)
    }

    func testHeartRateAsksForLocalMidnight() throws {
        // Medianoche del 10/01/2030 contada como UTC: 21.924 días desde 1970 × 86.400 = 1.894.233.600.
        XCTAssertEqual(try sessionAtHeartRate().request, .heartRate(localMidnight: 1_894_233_600))
    }

    // MARK: VFC

    func testHRVSeriesSpansPackets() throws {
        var session = try sessionAtHRV()
        _ = try session.receive(packet([0x39, 0xFF]), on: .small) // hoy, sin datos: pasa a ayer
        XCTAssertEqual(session.request, .hrv(daysAgo: 1))

        XCTAssertEqual(try session.receive(packet([0x39, 0, 3, 30]), on: .small), .waiting)
        // Paquete 1: 12 valores desde el byte 3. Primero (00:00) = 61 y último (05:30) = 62.
        XCTAssertEqual(try session.receive(packet([0x39, 1, 9, 61, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 62]), on: .small), .waiting)
        // Paquete 2: 13 valores desde el byte 2. Primero (06:00) = 63 y tercero (07:00) = 66.
        XCTAssertEqual(try session.receive(packet([0x39, 2, 63, 0, 66]), on: .small), .next)

        XCTAssertEqual(session.snapshot.hrv, DaySeries(day: date(9), samples: [
            MinuteSample(minute: 0, value: 61),
            MinuteSample(minute: 330, value: 62),
            MinuteSample(minute: 360, value: 63),
            MinuteSample(minute: 420, value: 66),
        ]))
        XCTAssertEqual(session.snapshot.hrv?.average, 63) // 252 / 4
        XCTAssertEqual(session.snapshot.hrv?.minimum, 61)
        XCTAssertEqual(session.snapshot.hrv?.maximum, 66)
    }

    func testTodayIgnoresHoursThatHaveNotHappened() throws {
        var session = try sessionAtHRV()
        _ = try session.receive(packet([0x39, 0, 4, 30]), on: .small)
        _ = try session.receive(packet([0x39, 1]), on: .small)
        // Byte 14 = hueco 24 = 12:00 (vale); son las 12:40.
        _ = try session.receive(packet([0x39, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 70]), on: .small)
        // Byte 2 = hueco 25 = 12:30 (vale); byte 3 = 13:00 (no ha llegado).
        _ = try session.receive(packet([0x39, 3, 71, 72]), on: .small)
        XCTAssertEqual(session.snapshot.hrv?.samples, [MinuteSample(minute: 720, value: 70), MinuteSample(minute: 750, value: 71)])
    }

    func testNoHRVInTheWholeWeek() throws {
        let session = try sessionAtHeartRate()
        XCTAssertNil(session.snapshot.hrv)
    }

    // MARK: Pulso

    func testHeartRateSeries() throws {
        var session = try sessionAtHeartRate()
        _ = try session.receive(packet([0x15, 0, 3, 5]), on: .small)
        // Paquete 1: la fecha va en los bytes 2-5 y no es pulso. 9 valores desde el byte 6: 00:00 = 58 y 00:40 = 59.
        _ = try session.receive(packet([0x15, 1, 1, 2, 3, 4, 58, 0, 0, 0, 0, 0, 0, 0, 59]), on: .small)
        // Paquete 2: 00:45 = 60.
        XCTAssertEqual(try session.receive(packet([0x15, 2, 60]), on: .small), .next)
        XCTAssertEqual(session.snapshot.heartRate, DaySeries(day: date(10), samples: [
            MinuteSample(minute: 0, value: 58), MinuteSample(minute: 40, value: 59), MinuteSample(minute: 45, value: 60),
        ]))
        XCTAssertEqual(session.request, .sleep)
    }

    // MARK: Sueño

    /// Dos noches. Hace 1 día: 23:30 → 07:00. Hoy: 01:00 → 08:00. El CRC (0xAC34) se calculó aparte, en Python.
    private let sleepReply: [UInt8] = [
        0xBC, 0x27, 0x1D, 0x00, 0x34, 0xAC, 0x02,
        0x01, 0x0E, 0x82, 0x05, 0xA4, 0x01, 0x02, 0xC8, 0x03, 0x64, 0x04, 0x5A, 0x05, 0x0A, 0x02, 0x32,
        0x00, 0x0A, 0x3C, 0x00, 0xE0, 0x01, 0x02, 0xF0, 0x03, 0x78, 0x04, 0x3C,
    ]

    func testSleepArrivesInPiecesAndKeepsLastNight() throws {
        var session = try sessionAtSleep()
        XCTAssertEqual(try session.receive(Array(sleepReply[0..<4]), on: .large), .waiting)
        XCTAssertEqual(try session.receive(Array(sleepReply[4..<20]), on: .large), .waiting)
        XCTAssertEqual(try session.receive(Array(sleepReply[20...]), on: .large), .finished)
        let night = try XCTUnwrap(session.snapshot.sleep)
        XCTAssertEqual(night.day, date(10))
        XCTAssertEqual(night.start, 60)
        XCTAssertEqual(night.end, 480)
        XCTAssertEqual(night.totalMinutes, 420)
        XCTAssertEqual(night.minutes(in: .light), 240)
        XCTAssertEqual(night.minutes(in: .deep), 120)
        XCTAssertEqual(night.minutes(in: .rem), 60)
        XCTAssertEqual(night.minutes(in: .awake), 0)
        XCTAssertNil(session.request)
    }

    func testNightThatStartsBeforeMidnight() throws {
        let night = try XCTUnwrap(try decodeSleep(Array(sleepReply[6...])).first)
        XCTAssertEqual(night.daysAgo, 1)
        XCTAssertEqual(night.start, 1410)
        XCTAssertEqual(night.end, 420)
        // 30 minutos hasta medianoche + 420.
        XCTAssertEqual(SleepNight(day: now, start: night.start, end: night.end, stages: night.stages).totalMinutes, 450)
    }

    func testCorruptSleepIsRejected() throws {
        var session = try sessionAtSleep()
        var corrupt = sleepReply
        corrupt[14] ^= 0x01
        XCTAssertThrowsError(try session.receive(corrupt, on: .large)) { XCTAssertEqual($0 as? BandError, .badChecksum) }
    }

    func testTruncatedNightIsRejected() {
        // Anuncia 14 bytes y solo hay 4.
        XCTAssertThrowsError(try decodeSleep([1, 0, 14, 60, 0, 224, 1])) { XCTAssertEqual($0 as? BandError, .malformed) }
    }

    func testCRCReferenceVector() {
        // Vector publicado de CRC-16/MODBUS.
        XCTAssertEqual(crc16(Array("123456789".utf8)), 0x4B37)
    }

    // MARK: Cortes y ruido

    func testLostPacketThrowsAndStepCanRestart() throws {
        var session = try sessionAtHRV()
        _ = try session.receive(packet([0x39, 0, 4, 30]), on: .small)
        _ = try session.receive(packet([0x39, 1, 0, 50]), on: .small)
        XCTAssertThrowsError(try session.receive(packet([0x39, 3, 51]), on: .small)) { XCTAssertEqual($0 as? BandError, .missingPacket) }

        session.restartStep()
        XCTAssertEqual(session.request, .hrv(daysAgo: 0))
        XCTAssertEqual(session.snapshot.battery, 80)
        // Un resto de la petición anterior no se cuela en la nueva.
        XCTAssertEqual(try session.receive(packet([0x39, 3, 51]), on: .small), .waiting)
        _ = try session.receive(packet([0x39, 0, 2, 30]), on: .small)
        XCTAssertEqual(try session.receive(packet([0x39, 1, 0, 52]), on: .small), .next)
        XCTAssertEqual(session.snapshot.hrv?.samples, [MinuteSample(minute: 0, value: 52)])
    }

    func testBadChecksumRejectedAndUnrelatedPacketsIgnored() throws {
        var session = newSession()
        var bad = packet([0x03, 80])
        bad[15] ^= 0x01
        XCTAssertThrowsError(try session.receive(bad, on: .small)) { XCTAssertEqual($0 as? BandError, .badChecksum) }
        XCTAssertEqual(try session.receive(packet([0x73, 1]), on: .small), .waiting)
        XCTAssertEqual(try session.receive(packet([0x03, 80]), on: .large), .waiting)
        XCTAssertEqual(try session.receive([0x03], on: .small), .waiting)
        XCTAssertEqual(session.request, .battery)
    }
}
