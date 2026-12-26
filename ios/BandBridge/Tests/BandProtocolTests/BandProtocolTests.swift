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

    private func newSession(since: Date? = nil, at time: Date? = nil) -> ReadingSession {
        ReadingSession(now: time ?? now, since: since, calendar: calendar)
    }

    /// Batería y, de los siete días, ningún paso: a mediodía la fecha de la pulsera se da por buena.
    private func sessionAtHRV() throws -> ReadingSession {
        var session = newSession()
        XCTAssertEqual(try session.receive(packet([0x03, 80]), on: .small), .next)
        for _ in 0...6 { _ = try session.receive(packet([0x43, 0xFF]), on: .small) }
        XCTAssertEqual(session.request, .hrv(daysAgo: 0))
        return session
    }

    private func sessionAtHeartRate() throws -> ReadingSession {
        var session = try sessionAtHRV()
        XCTAssertEqual(try session.receive(packet([0x39, 0xFF]), on: .small), .next)
        return session
    }

    private func sessionAtSleep() throws -> ReadingSession {
        var session = try sessionAtHeartRate()
        XCTAssertEqual(try session.receive(packet([0x15, 0xFF]), on: .small), .next)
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
        XCTAssertEqual(session.request, .hrv(daysAgo: 0))

        XCTAssertEqual(try session.receive(packet([0x39, 0, 3, 30]), on: .small), .waiting)
        // Paquete 1: 12 valores desde el byte 3. Primero (00:00) = 61 y último (05:30) = 62.
        XCTAssertEqual(try session.receive(packet([0x39, 1, 0, 61, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 62]), on: .small), .waiting)
        // Paquete 2: 13 valores desde el byte 2. Primero (06:00) = 63 y tercero (07:00) = 66.
        XCTAssertEqual(try session.receive(packet([0x39, 2, 63, 0, 66]), on: .small), .next)

        XCTAssertEqual(session.snapshot.hrv, DaySeries(day: date(10), samples: [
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
        _ = try session.receive(packet([0x39, 1, 0]), on: .small)
        // Byte 14 = hueco 24 = 12:00 (vale); son las 12:40.
        _ = try session.receive(packet([0x39, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 70]), on: .small)
        // Byte 2 = hueco 25 = 12:30 (vale); byte 3 = 13:00 (no ha llegado).
        _ = try session.receive(packet([0x39, 3, 71, 72]), on: .small)
        XCTAssertEqual(session.snapshot.hrv?.samples, [MinuteSample(minute: 720, value: 70), MinuteSample(minute: 750, value: 71)])
    }

    func testNoHRVInTheWholeWeek() throws {
        var session = newSession()
        try answerEmpty(&session)
        XCTAssertNil(session.snapshot.hrv)
        XCTAssertEqual(session.snapshot.days, [])
        XCTAssertNil(session.snapshot.missedDays)
    }

    // MARK: Pulso

    func testHeartRateSeries() throws {
        var session = try sessionAtHeartRate()
        _ = try session.receive(packet([0x15, 0, 3, 5]), on: .small)
        // Paquete 1: la fecha va en los bytes 2-5 y no es pulso. 9 valores desde el byte 6: 00:00 = 58 y 00:40 = 59.
        _ = try session.receive(packet([0x15, 1, 0, 182, 231, 112, 58, 0, 0, 0, 0, 0, 0, 0, 59]), on: .small)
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
        XCTAssertEqual(try session.receive(Array(sleepReply[20...]), on: .large), .next)
        let night = try XCTUnwrap(session.snapshot.sleep)
        XCTAssertEqual(night.day, date(10))
        XCTAssertEqual(night.start, 60)
        XCTAssertEqual(night.end, 480)
        XCTAssertEqual(night.totalMinutes, 420)
        XCTAssertEqual(night.minutes(in: .light), 240)
        XCTAssertEqual(night.minutes(in: .deep), 120)
        XCTAssertEqual(night.minutes(in: .rem), 60)
        XCTAssertEqual(night.minutes(in: .awake), 0)
        XCTAssertEqual(session.request, .stress)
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

    // MARK: Estrés

    private func sessionAtStress() throws -> ReadingSession {
        var session = try sessionAtSleep()
        XCTAssertEqual(try session.receive(sleepReply, on: .large), .next)
        return session
    }

    /// Los pasos de hoy: lo primero tras la batería.
    private func sessionAtSteps() throws -> ReadingSession {
        var session = newSession()
        XCTAssertEqual(try session.receive(packet([0x03, 80]), on: .small), .next)
        return session
    }

    private func sessionAtSpO2() throws -> ReadingSession {
        var session = try sessionAtStress()
        XCTAssertEqual(try session.receive(packet([0x37, 0xFF]), on: .small), .next)
        return session
    }

    private func sessionAtTemperature() throws -> ReadingSession {
        var session = try sessionAtSpO2()
        XCTAssertEqual(session.skipStep(), .next)
        return session
    }

    func testNewRequestBytes() {
        XCTAssertEqual(BandRequest.stress.bytes, [0x37, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x37])
        // 0x43 + 2 + 0x0F + 0x5F + 0x01 = 0xB4
        XCTAssertEqual(BandRequest.activity(daysAgo: 2).bytes, [0x43, 2, 0x0F, 0, 0x5F, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xB4])
        // Los CRC (0x807E y 0x813E) se calcularon aparte, en Python.
        XCTAssertEqual(BandRequest.spo2.bytes, [0xBC, 0x2A, 1, 0, 0x7E, 0x80, 0x01])
        XCTAssertEqual(BandRequest.temperature(daysBack: 2).bytes, [0xBC, 0x25, 1, 0, 0x3E, 0x81, 0x02])
        // CRC 0x423F, calculado aparte, en Python.
        XCTAssertEqual(BandRequest.temperature(daysBack: 6).bytes, [0xBC, 0x25, 1, 0, 0x3F, 0x42, 0x06])
    }

    func testStressSeriesIsToday() throws {
        var session = try sessionAtStress()
        _ = try session.receive(packet([0x37, 0, 3, 30]), on: .small)
        // Paquete 1: el byte 2 no es un valor. Primero (00:00) = 25.
        _ = try session.receive(packet([0x37, 1, 0, 25]), on: .small)
        // Paquete 2: primero (06:00) = 40.
        XCTAssertEqual(try session.receive(packet([0x37, 2, 40]), on: .small), .next)
        XCTAssertEqual(session.snapshot.stress, DaySeries(day: date(10), samples: [
            MinuteSample(minute: 0, value: 25), MinuteSample(minute: 360, value: 40),
        ]))
        XCTAssertEqual(session.request, .spo2)
    }

    // MARK: Pasos

    func testStepsAddUpTheDay() throws {
        var session = try sessionAtSteps()
        XCTAssertEqual(try session.receive(packet([0x43, 0xF0, 2, 1]), on: .small), .waiting)
        // Cuarto de hora 32 (08:00), paquete 0 de 2. Pasos 0x012C = 300; calorías y distancia son otros números.
        XCTAssertEqual(try session.receive(packet([0x43, 0x30, 0x01, 0x10, 32, 0, 2, 9, 0, 0x2C, 0x01, 7, 0]), on: .small), .waiting)
        // Cuarto de hora 40 (10:00): 45 pasos.
        XCTAssertEqual(try session.receive(packet([0x43, 0x30, 0x01, 0x10, 40, 1, 2, 9, 0, 45, 0, 7, 0]), on: .small), .next)
        XCTAssertEqual(session.snapshot.steps, DaySeries(day: date(10), samples: [
            MinuteSample(minute: 480, value: 300), MinuteSample(minute: 600, value: 45),
        ]))
        XCTAssertEqual(session.snapshot.steps?.total, 345)
        XCTAssertEqual(session.request, .hrv(daysAgo: 0))
    }

    func testStepsOfAPreviousDayAndALostPacket() throws {
        var session = try sessionAtSpO2()
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.skipStep(), .next)
        // Los días anteriores: VFC y pulso vacíos, del 1 al 6.
        for _ in 1...6 { _ = try session.receive(packet([0x39, 0xFF]), on: .small) }
        for _ in 1...6 { _ = try session.receive(packet([0x15, 0xFF]), on: .small) }
        XCTAssertEqual(session.request, .activity(daysAgo: 1))
        _ = try session.receive(packet([0x43, 0xF0, 3, 1]), on: .small)
        XCTAssertThrowsError(try session.receive(packet([0x43, 0x30, 0x01, 0x09, 40, 1, 3]), on: .small)) {
            XCTAssertEqual($0 as? BandError, .missingPacket)
        }
    }

    // MARK: SpO₂

    private func crc(_ bytes: [UInt8]) -> [UInt8] {
        let value = crc16(bytes)
        return [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    /// Respuesta larga. El CRC se comprueba aparte con su vector publicado.
    private func reply(_ type: UInt8, _ content: [UInt8]) -> [UInt8] {
        [0xBC, type, UInt8(content.count), 0] + crc(content) + content
    }

    /// Bloque de un día: los pares van a partir de las 00:00 y el resto queda sin medida.
    private func spo2Day(_ daysAgo: UInt8, _ pairs: [UInt8]) -> [UInt8] {
        [daysAgo] + pairs + [UInt8](repeating: 0, count: 48 - pairs.count)
    }

    func testSpO2KeepsTodayWithBothValuesOfEachHour() throws {
        var session = try sessionAtSpO2()
        let data = reply(0x2A, spo2Day(1, [90, 90]) + spo2Day(0, [97, 99, 0, 0, 95, 95]))
        XCTAssertEqual(try session.receive(Array(data[0..<20]), on: .large), .waiting)
        XCTAssertEqual(try session.receive(Array(data[20...]), on: .large), .next)
        XCTAssertEqual(session.snapshot.spo2, DaySeries(day: date(10), samples: [
            MinuteSample(minute: 0, value: 97), MinuteSample(minute: 0, value: 99),
            MinuteSample(minute: 120, value: 95), MinuteSample(minute: 120, value: 95),
        ]))
        XCTAssertEqual(session.snapshot.spo2?.minimum, 95)
        XCTAssertEqual(session.snapshot.spo2?.maximum, 99)
        XCTAssertEqual(session.snapshot.spo2?.average, 97) // 386 / 4 = 96,5
        XCTAssertEqual(session.request, .temperature(daysBack: 6))
    }

    func testSpO2FallsBackToYesterday() throws {
        var session = try sessionAtSpO2()
        _ = try session.receive(reply(0x2A, spo2Day(1, [96, 96]) + spo2Day(0, [])), on: .large)
        XCTAssertEqual(session.snapshot.spo2?.day, date(9))
    }

    func testReplyOfAnotherTypeIsIgnored() throws {
        var session = try sessionAtSpO2()
        XCTAssertEqual(try session.receive(sleepReply, on: .large), .waiting)
        XCTAssertEqual(try session.receive(reply(0x2A, spo2Day(0, [98, 98])), on: .large), .next)
    }

    func testBrokenSpO2IsRejected() throws {
        var session = try sessionAtSpO2()
        var corrupt = reply(0x2A, spo2Day(0, [98, 98]))
        corrupt[7] ^= 0x01
        XCTAssertThrowsError(try session.receive(corrupt, on: .large)) { XCTAssertEqual($0 as? BandError, .badChecksum) }
        XCTAssertThrowsError(try decodeSpO2([0, 98, 98])) { XCTAssertEqual($0 as? BandError, .malformed) }
    }

    // MARK: Temperatura

    func testTemperatureArrivesDayByDayInTenths() throws {
        var session = try sessionAtTemperature()
        XCTAssertEqual(try session.receive(reply(0x25, [1, 30, 160]), on: .large), .waiting)
        XCTAssertEqual(session.snapshot.temperature?.day, date(9))
        // 165 → 36,5 °C a las 00:00; 0 es «sin medida»; 172 → 37,2 °C a la 01:00.
        XCTAssertEqual(try session.receive(reply(0x25, [0, 30, 165, 0, 172]), on: .large), .next)
        XCTAssertEqual(session.snapshot.temperature, DaySeries(day: date(10), samples: [
            MinuteSample(minute: 0, value: 365), MinuteSample(minute: 60, value: 372),
        ]))
        XCTAssertEqual(session.request, .hrv(daysAgo: 1))
    }

    func testEmptyTodayKeepsYesterdayTemperature() throws {
        var session = try sessionAtTemperature()
        _ = try session.receive(reply(0x25, [1, 30, 160]), on: .large)
        XCTAssertEqual(try session.receive(reply(0x25, [0, 30, 0, 0]), on: .large), .next)
        XCTAssertEqual(session.snapshot.temperature?.day, date(9))
    }

    func testTruncatedTemperatureIsRejected() {
        XCTAssertThrowsError(try decodeTemperature([0])) { XCTAssertEqual($0 as? BandError, .malformed) }
    }

    // MARK: Lo que no responde

    func testRequiredStepsCannotBeSkipped() throws {
        var session = try sessionAtSleep()
        XCTAssertNil(session.skipStep())
        XCTAssertNil(session.finishEarly())
        XCTAssertEqual(session.request, .sleep)
    }

    func testSkippedMetricIsReportedAndTheReadingGoesOn() throws {
        var session = try sessionAtStress()
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.request, .spo2)
        XCTAssertEqual(session.snapshot.unread, [.stress])
    }

    func testFinishEarlyKeepsWhatWasRead() throws {
        var session = try sessionAtStress()
        let snapshot = try XCTUnwrap(session.finishEarly())
        XCTAssertEqual(snapshot.battery, 80)
        XCTAssertNotNil(snapshot.sleep)
        XCTAssertEqual(snapshot.unread, [.stress, .spo2, .temperature])
        XCTAssertFalse(snapshot.isComplete)
        XCTAssertNil(session.request)
    }

    func testPartialTemperatureIsNotReportedAsUnread() throws {
        var session = try sessionAtTemperature()
        _ = try session.receive(reply(0x25, [1, 30, 160]), on: .large)
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.snapshot.unread, [.spo2])
    }

    func testSavedReadingWithoutTheNewFieldsStillOpens() throws {
        let saved = Data(#"{"readAt":0,"battery":50}"#.utf8)
        let snapshot = try JSONDecoder().decode(BandSnapshot.self, from: saved)
        XCTAssertEqual(snapshot.battery, 50)
        XCTAssertNil(snapshot.steps)
        XCTAssertNil(snapshot.unread)
        XCTAssertNil(snapshot.days)
        XCTAssertFalse(snapshot.isComplete)
    }

    // MARK: Varios días

    /// Contesta «sin datos» a todo hasta terminar y devuelve lo que se ha pedido.
    @discardableResult
    private func answerEmpty(_ session: inout ReadingSession) throws -> [BandRequest] {
        var requests: [BandRequest] = []
        while let request = session.request, requests.count < 40 {
            requests.append(request)
            switch request {
            case .sleep: _ = try session.receive(reply(0x27, [0]), on: .large)
            case .spo2: _ = try session.receive(reply(0x2A, []), on: .large)
            case .temperature(let daysBack):
                for daysAgo in stride(from: Int(daysBack), through: 0, by: -1) {
                    _ = try session.receive(reply(0x25, [UInt8(daysAgo), 30]), on: .large)
                }
            default: _ = try session.receive(packet([request.bytes[0], 0xFF]), on: .small)
            }
        }
        return requests
    }

    /// Fecha del día en BCD: enero de 2030, del 4 al 10.
    private func bcd(_ daysAgo: Int) -> [UInt8] {
        [0x30, 0x01, [0x10, 0x09, 0x08, 0x07, 0x06, 0x05, 0x04][daysAgo]]
    }

    /// Una muestra a las 00:00 en lo que pida el paso: VFC 40 + día, pulso 60 + día y 100 + día pasos.
    @discardableResult
    private func answerWithData(_ session: inout ReadingSession) throws -> ReadingSession.Outcome {
        let request = try XCTUnwrap(session.request)
        switch request {
        case .hrv(let daysAgo):
            _ = try session.receive(packet([0x39, 0, 2, 30]), on: .small)
            return try session.receive(packet([0x39, 1, daysAgo, 40 + daysAgo]), on: .small)
        case .heartRate(let midnight):
            let daysAgo = UInt8((1_894_233_600 - midnight) / 86_400)
            _ = try session.receive(packet([0x15, 0, 2, 5]), on: .small)
            return try session.receive(packet([0x15, 1] + Array(request.bytes[1...4]) + [60 + daysAgo]), on: .small)
        case .activity(let daysAgo):
            _ = try session.receive(packet([0x43, 0xF0, 1, 1]), on: .small)
            return try session.receive(packet([0x43] + bcd(Int(daysAgo)) + [0, 0, 1, 0, 0, 100 + daysAgo, 0]), on: .small)
        case .battery: return try session.receive(packet([0x03, 80]), on: .small)
        case .stress: return try session.receive(packet([0x37, 0xFF]), on: .small)
        case .sleep: return try session.receive(reply(0x27, [0]), on: .large)
        case .spo2: return try session.receive(reply(0x2A, []), on: .large)
        case .temperature(let daysBack):
            var outcome = ReadingSession.Outcome.waiting
            for daysAgo in stride(from: Int(daysBack), through: 0, by: -1) {
                outcome = try session.receive(reply(0x25, [UInt8(daysAgo), 30, 160]), on: .large)
            }
            return outcome
        }
    }

    private func readEverything(since: Date?) throws -> (requests: [BandRequest], snapshot: BandSnapshot) {
        var session = newSession(since: since)
        var requests: [BandRequest] = []
        while let request = session.request, requests.count < 40 {
            requests.append(request)
            try answerWithData(&session)
        }
        return (requests, session.snapshot)
    }

    private func hrvDays(_ requests: [BandRequest]) -> [UInt8] {
        requests.compactMap { if case .hrv(let daysAgo) = $0 { return daysAgo } else { return nil } }
    }

    private func stepDays(_ requests: [BandRequest]) -> [UInt8] {
        requests.compactMap { if case .activity(let daysAgo) = $0 { return daysAgo } else { return nil } }
    }

    func testReadsTodayFirstAndThenTheWholeWeek() throws {
        var session = newSession()
        let requests = try answerEmpty(&session)
        // Medianoche del 10 al 4 de enero, contada como UTC.
        let midnights: [UInt32] = [
            1_894_233_600, 1_894_147_200, 1_894_060_800, 1_893_974_400, 1_893_888_000, 1_893_801_600, 1_893_715_200,
        ]
        // Sin pasos en ningún día, se pregunta por los siete antes de seguir.
        var expected: [BandRequest] = [.battery]
        expected += (0...6).map { .activity(daysAgo: $0) }
        expected += [
            .hrv(daysAgo: 0), .heartRate(localMidnight: midnights[0]), .sleep, .stress, .spo2, .temperature(daysBack: 6),
        ]
        expected += (1...6).map { .hrv(daysAgo: $0) }
        expected += midnights.dropFirst().map { .heartRate(localMidnight: $0) }
        expected += (1...6).map { .activity(daysAgo: $0) }
        XCTAssertEqual(requests, expected)
    }

    func testEveryDayKeepsItsOwnData() throws {
        let read = try readEverything(since: nil)
        let days = try XCTUnwrap(read.snapshot.days)
        XCTAssertEqual(days.map(\.day), [date(4), date(5), date(6), date(7), date(8), date(9), date(10)])
        XCTAssertEqual(days.map { $0.hrv.map(\.value) }, [[46], [45], [44], [43], [42], [41], [40]])
        XCTAssertEqual(days.map { $0.heartRate.map(\.value) }, [[66], [65], [64], [63], [62], [61], [60]])
        XCTAssertEqual(days.map { $0.steps.map(\.value) }, [[106], [105], [104], [103], [102], [101], [100]])
        XCTAssertEqual(days.map { $0.temperature.map(\.value) }, [[360], [360], [360], [360], [360], [360], [360]])
        // Lo que se enseña sigue siendo lo más reciente.
        XCTAssertEqual(read.snapshot.hrv, DaySeries(day: date(10), samples: [MinuteSample(minute: 0, value: 40)]))
        XCTAssertEqual(read.snapshot.heartRate?.day, date(10))
        XCTAssertEqual(read.snapshot.steps?.day, date(10))
        XCTAssertEqual(read.snapshot.temperature?.day, date(10))
        XCTAssertTrue(read.snapshot.isComplete)
    }

    func testReadsFromTheLastCompleteReading() throws {
        let cases: [(since: Int, days: [UInt8], temperature: UInt8)] = [
            (10, [0, 1], 2), (9, [0, 1], 2), (8, [0, 1, 2], 2), (7, [0, 1, 2, 3], 6), (1, [0, 1, 2, 3, 4, 5, 6], 6),
            // Una fecha posterior a hoy: el reloj se ha movido y se lee todo.
            (11, [0, 1, 2, 3, 4, 5, 6], 6),
        ]
        for expected in cases {
            let requests = try readEverything(since: date(expected.since)).requests
            XCTAssertEqual(hrvDays(requests), expected.days, "desde el \(expected.since)")
            XCTAssertEqual(stepDays(requests), expected.days, "desde el \(expected.since)")
            XCTAssertEqual(requests.filter { if case .heartRate = $0 { return true } else { return false } }.count, expected.days.count)
            XCTAssertTrue(requests.contains(.temperature(daysBack: expected.temperature)), "desde el \(expected.since)")
        }
    }

    func testLooksFurtherBackOnlyWhileThereIsNothingToShow() throws {
        var session = newSession(since: date(10))
        while session.request != .hrv(daysAgo: 0) { try answerWithData(&session) }
        _ = try session.receive(packet([0x39, 0xFF]), on: .small)
        var requests: [BandRequest] = []
        while let request = session.request, requests.count < 40 {
            requests.append(request)
            if request == .hrv(daysAgo: 1) {
                _ = try session.receive(packet([0x39, 0xFF]), on: .small)
            } else {
                try answerWithData(&session)
            }
        }
        XCTAssertEqual(hrvDays(requests), [1, 2])
        XCTAssertEqual(session.snapshot.hrv?.day, date(8))
    }

    private func sessionAtPreviousDays(since: Date? = nil) throws -> ReadingSession {
        var session = newSession(since: since)
        while session.request != .hrv(daysAgo: 1) { try answerWithData(&session) }
        return session
    }

    func testAFailedPreviousDayIsSkippedAndNoted() throws {
        var session = try sessionAtPreviousDays()
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.request, .hrv(daysAgo: 2))
        while session.request != nil { try answerWithData(&session) }
        XCTAssertEqual(session.snapshot.missedDays, [date(9)])
        XCTAssertNil(session.snapshot.unread)
        XCTAssertFalse(session.snapshot.isComplete)
        XCTAssertEqual(session.snapshot.days?.first { $0.day == date(9) }?.hrv, [])
        XCTAssertEqual(session.snapshot.days?.first { $0.day == date(8) }?.hrv.map(\.value), [42])
    }

    func testFinishEarlyDuringThePreviousDays() throws {
        var session = try sessionAtPreviousDays(since: date(8))
        let snapshot = try XCTUnwrap(session.finishEarly())
        XCTAssertNil(session.request)
        XCTAssertNil(snapshot.unread)
        XCTAssertFalse(snapshot.isComplete)
        // VFC, pulso y pasos de los días 1 y 2; más atrás solo si no hubiera nada que enseñar.
        XCTAssertEqual(snapshot.missedDays, [date(9), date(8)])
        XCTAssertEqual(snapshot.hrv?.day, date(10))
    }

    func testTodayIsStillRequired() throws {
        var session = newSession()
        while session.request != .hrv(daysAgo: 0) { try answerWithData(&session) }
        XCTAssertNil(session.skipStep())
        XCTAssertNil(session.finishEarly())
        try answerWithData(&session)
        XCTAssertNil(session.skipStep())
        XCTAssertNil(session.finishEarly())
    }

    func testWithoutTodayStepsThePreviousOnesAreNotAsked() throws {
        var session = newSession()
        var requests: [BandRequest] = []
        while let request = session.request, requests.count < 40 {
            requests.append(request)
            if request == .activity(daysAgo: 0) {
                _ = session.skipStep()
            } else {
                try answerWithData(&session)
            }
        }
        // Ayer se pide igual, por la fecha; de ahí para atrás, no.
        XCTAssertEqual(stepDays(requests), [0, 1])
        XCTAssertEqual(session.snapshot.unread, [.steps])
        XCTAssertFalse(session.snapshot.isComplete)
    }

    func testStressAloneDoesNotMakeTheReadingIncomplete() throws {
        var session = newSession()
        while let request = session.request {
            if request == .stress {
                _ = session.skipStep()
            } else {
                try answerWithData(&session)
            }
        }
        XCTAssertEqual(session.snapshot.unread, [.stress])
        XCTAssertTrue(session.snapshot.isComplete)
    }

    func testTemperatureDaysThatNeverArriveAreNoted() throws {
        var session = try sessionAtTemperature()
        _ = try session.receive(reply(0x25, [1, 30, 160]), on: .large)
        _ = try session.receive(reply(0x25, [0, 30, 165]), on: .large)
        XCTAssertEqual(session.snapshot.missedDays, [date(8), date(7), date(6), date(5), date(4)])
    }

    /// Aunque la última lectura completa sea de hoy, ayer también se espera.
    func testYesterdayTemperatureIsExpectedEvenAfterReadingToday() throws {
        var session = newSession(since: date(10))
        while session.request != .temperature(daysBack: 2) { try answerWithData(&session) }
        _ = try session.receive(reply(0x25, [0, 30, 160]), on: .large)
        XCTAssertEqual(session.snapshot.missedDays, [date(9)])
    }

    func testTemperatureCutHalfwayNotesWhatIsMissing() throws {
        var session = newSession(since: date(8))
        while session.request != .temperature(daysBack: 2) { try answerWithData(&session) }
        _ = try session.receive(reply(0x25, [2, 30, 160]), on: .large)
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.snapshot.missedDays, [date(10), date(9)])
        XCTAssertNil(session.snapshot.unread)
    }

    func testEveryNightIsKeptAndTheLongestOfADayWins() throws {
        var session = try sessionAtSleep()
        // Hoy, de 01:00 a 08:00; ayer, dos: de 23:30 a 07:00 y una siesta de 15:00 a 16:00.
        let content: [UInt8] = [
            3,
            1, 4, 0x82, 0x05, 0xA4, 0x01,
            1, 4, 0x84, 0x03, 0xC0, 0x03,
            0, 4, 0x3C, 0x00, 0xE0, 0x01,
        ]
        XCTAssertEqual(try session.receive(reply(0x27, content), on: .large), .next)
        XCTAssertEqual(session.snapshot.days?.map(\.day), [date(9), date(10)])
        XCTAssertEqual(session.snapshot.days?.map { $0.sleep?.start }, [1410, 60])
        XCTAssertEqual(session.snapshot.sleep?.day, date(10))
    }

    // MARK: Respuestas rezagadas de otro día

    func testHRVOfAnotherDayIsDiscarded() throws {
        var session = try sessionAtPreviousDays()
        _ = try session.receive(packet([0x39, 0, 3, 30]), on: .small)
        XCTAssertEqual(try session.receive(packet([0x39, 1, 0, 99]), on: .small), .waiting)
        XCTAssertEqual(try session.receive(packet([0x39, 2, 98]), on: .small), .waiting)
        XCTAssertEqual(try answerWithData(&session), .next)
        XCTAssertEqual(session.snapshot.days?.first { $0.day == date(9) }?.hrv.map(\.value), [41])
    }

    func testHeartRateOfAnotherDayIsDiscarded() throws {
        var session = try sessionAtHeartRate()
        _ = try session.receive(packet([0x15, 0, 2, 5]), on: .small)
        // Medianoche de ayer: 1.894.147.200.
        XCTAssertEqual(try session.receive(packet([0x15, 1, 128, 100, 230, 112, 99]), on: .small), .waiting)
        XCTAssertNil(session.snapshot.heartRate)
        XCTAssertEqual(try answerWithData(&session), .next)
        XCTAssertEqual(session.snapshot.heartRate?.samples, [MinuteSample(minute: 0, value: 60)])
    }

    func testStepsOfAnotherDayAreDiscarded() throws {
        var session = try sessionAtPreviousDays()
        while session.request != .activity(daysAgo: 1) { try answerWithData(&session) }
        _ = try session.receive(packet([0x43, 0xF0, 1, 1]), on: .small)
        XCTAssertEqual(try session.receive(packet([0x43, 0x30, 0x01, 0x07, 0, 0, 1, 0, 0, 99, 0]), on: .small), .waiting)
        XCTAssertEqual(try answerWithData(&session), .next)
        XCTAssertEqual(session.snapshot.days?.first { $0.day == date(9) }?.steps.map(\.value), [101])
    }

    // MARK: La fecha de la pulsera

    /// Un tramo de 100 pasos fechado el día de enero que se diga, en BCD.
    private func receiveSteps(_ session: inout ReadingSession, dated day: UInt8) throws -> ReadingSession.Outcome {
        _ = try session.receive(packet([0x43, 0xF0, 1, 1]), on: .small)
        return try session.receive(packet([0x43, 0x30, 0x01, day, 0, 0, 1, 0, 0, 100, 0]), on: .small)
    }

    private func sessionAtClock(_ day: Int, hour: Int, minute: Int) throws -> ReadingSession {
        let time = calendar.date(from: DateComponents(year: 2030, month: 1, day: day, hour: hour, minute: minute))!
        var session = newSession(at: time)
        XCTAssertEqual(try session.receive(packet([0x03, 80]), on: .small), .next)
        return session
    }

    /// El móvil marca las 00:02 del 10 y la pulsera las 23:57 del 9.
    func testWithTheBandStillOnYesterdayNothingDatedIsRead() throws {
        var session = try sessionAtClock(10, hour: 0, minute: 2)
        XCTAssertEqual(try receiveSteps(&session, dated: 0x09), .finished)
        XCTAssertNil(session.request)
        XCTAssertEqual(session.snapshot.clockMismatch, true)
        XCTAssertEqual(session.snapshot.days, [])
        XCTAssertNil(session.snapshot.steps)
        XCTAssertNil(session.snapshot.sleep)
        XCTAssertFalse(session.snapshot.isComplete)
    }

    func testEarlyInTheMorningYesterdaysStepsGiveTheDate() throws {
        var session = try sessionAtClock(10, hour: 7, minute: 0)
        XCTAssertEqual(try session.receive(packet([0x43, 0xFF]), on: .small), .next)
        XCTAssertEqual(session.request, .activity(daysAgo: 1))
        XCTAssertEqual(try receiveSteps(&session, dated: 0x09), .next)
        XCTAssertEqual(session.request, .hrv(daysAgo: 0))
        XCTAssertNil(session.snapshot.clockMismatch)
        XCTAssertEqual(session.snapshot.steps?.day, date(9))
    }

    func testAWrongDateInYesterdaysStepsAlsoStopsTheReading() throws {
        var session = try sessionAtClock(10, hour: 7, minute: 0)
        _ = try session.receive(packet([0x43, 0xFF]), on: .small)
        XCTAssertEqual(try receiveSteps(&session, dated: 0x08), .finished)
        XCTAssertEqual(session.snapshot.clockMismatch, true)
    }

    func testWithoutAnyStepsTheDateIsOnlyDoubtedAroundMidnight() throws {
        for (hour, minute, mismatch) in [(12, 0, false), (23, 50, true), (0, 10, true), (0, 20, false)] {
            var session = try sessionAtClock(10, hour: hour, minute: minute)
            for _ in 0...6 { _ = try session.receive(packet([0x43, 0xFF]), on: .small) }
            XCTAssertEqual(session.snapshot.clockMismatch == true, mismatch, "\(hour):\(minute)")
            XCTAssertEqual(session.request == nil, mismatch, "\(hour):\(minute)")
        }
    }

    func testAFailedStepsRequestTriesYesterdayForTheDate() throws {
        var session = try sessionAtSteps()
        XCTAssertNil(session.finishEarly())
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.request, .activity(daysAgo: 1))
        XCTAssertEqual(session.snapshot.unread, [.steps])
        XCTAssertEqual(session.skipStep(), .next)
        XCTAssertEqual(session.request, .hrv(daysAgo: 0))
    }

    func testAHeaderAnnouncingNoStepsIsAnEmptyDay() throws {
        var session = try sessionAtSteps()
        XCTAssertEqual(try session.receive(packet([0x43, 0xF0, 0, 1]), on: .small), .next)
        XCTAssertEqual(session.request, .activity(daysAgo: 1))
    }

    // MARK: Lecturas que acaban en error

    func testWhatWasReadSurvivesAFailureInTodaysData() throws {
        var session = newSession()
        XCTAssertNil(session.partial)
        while session.request != .heartRate(localMidnight: 1_894_233_600) { try answerWithData(&session) }
        XCTAssertNil(session.finishEarly())
        let partial = try XCTUnwrap(session.partial)
        XCTAssertEqual(partial.days?.map { $0.hrv.map(\.value) }, [[40]])
        XCTAssertEqual(partial.interrupted, true)
        XCTAssertFalse(partial.isComplete)
    }

    // MARK: Reconexión

    func testReconnectionWaitsMoreAfterEachShortOrFailedConnection() {
        var policy = ReconnectPolicy()
        XCTAssertEqual(policy.delay, 0)
        var delays: [TimeInterval] = []
        for connectedFor in [nil, 5, 59, nil, nil, nil] as [TimeInterval?] {
            policy.dropped(connectedFor: connectedFor, byApp: false)
            delays.append(policy.delay)
        }
        // Crece y se queda en el tope: nunca deja de intentarlo.
        XCTAssertEqual(delays, [5, 30, 120, 600, 600, 600])
    }

    func testAStableConnectionOrAResetStartAgain() {
        var policy = ReconnectPolicy()
        policy.dropped(connectedFor: nil, byApp: false)
        policy.dropped(connectedFor: 60, byApp: false)
        XCTAssertEqual(policy.delay, 0)
        policy.dropped(connectedFor: nil, byApp: false)
        policy.reset()
        XCTAssertEqual(policy.delay, 0)
    }

    func testOurOwnDisconnectionsDoNotCount() {
        var policy = ReconnectPolicy()
        policy.dropped(connectedFor: nil, byApp: true)
        XCTAssertEqual(policy.delay, 0)
        policy.dropped(connectedFor: nil, byApp: false)
        policy.dropped(connectedFor: nil, byApp: true)
        XCTAssertEqual(policy.delay, 5)
    }

    func testOnlySmallNoticesFromTheBandWakeTheApp() {
        XCTAssertTrue(BandNotice.matches(packet([0x73, 1]), on: .small))
        XCTAssertFalse(BandNotice.matches(packet([0x73, 1]), on: .large))
        XCTAssertFalse(BandNotice.matches(packet([0x03, 80]), on: .small))
        XCTAssertFalse(BandNotice.matches([], on: .small))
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
