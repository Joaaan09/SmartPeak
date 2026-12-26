import BandProtocol
import TodayKit
import XCTest

/// Todos los datos son inventados. Los valores esperados están calculados a mano, no con el código que se prueba.
final class AlertsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2030, month: 1, day: day, hour: hour, minute: minute))!
    }

    // MARK: Cuándo leer

    func testReadsOnlyIfTheLastOneIsOld() {
        let now = date(10, hour: 12)
        func should(read: TimeInterval?, attempt: TimeInterval?) -> Bool {
            ReadPolicy.shouldRead(
                lastRead: read.map { now.addingTimeInterval(-$0) }, lastAttempt: attempt.map { now.addingTimeInterval(-$0) }, now: now,
                calendar: calendar
            )
        }
        XCTAssertTrue(should(read: nil, attempt: nil))
        XCTAssertFalse(should(read: 1799, attempt: nil))
        XCTAssertTrue(should(read: 1800, attempt: 1800))
    }

    func testAFailedAttemptIsNotRepeatedStraightAway() {
        let now = date(10, hour: 12)
        let old = now.addingTimeInterval(-7200)
        XCTAssertFalse(ReadPolicy.shouldRead(lastRead: old, lastAttempt: now, now: now, calendar: calendar))
        XCTAssertFalse(ReadPolicy.shouldRead(lastRead: nil, lastAttempt: now.addingTimeInterval(-299), now: now, calendar: calendar))
        XCTAssertTrue(ReadPolicy.shouldRead(lastRead: old, lastAttempt: now.addingTimeInterval(-300), now: now, calendar: calendar))
    }

    func testAClockMovedBackDoesNotStopTheReadings() {
        let now = date(10, hour: 12)
        let future = date(11)
        XCTAssertTrue(ReadPolicy.shouldRead(lastRead: future, lastAttempt: future, now: now, calendar: calendar))
    }

    func testNothingIsReadAloneAroundMidnight() {
        func should(_ when: Date) -> Bool {
            ReadPolicy.shouldRead(lastRead: nil, lastAttempt: nil, now: when, calendar: calendar)
        }
        XCTAssertTrue(should(date(10, hour: 23, minute: 44)))
        XCTAssertFalse(should(date(10, hour: 23, minute: 45)))
        XCTAssertFalse(should(date(10, hour: 0, minute: 14)))
        XCTAssertTrue(should(date(10, hour: 0, minute: 15)))
    }

    func testTheAttemptCountsFromTheEndToo() {
        let before = date(10, hour: 9)
        let now = date(10, hour: 12)
        XCTAssertEqual(ReadPolicy.attemptDate(previous: nil, wasReading: false, isReading: true, now: now), now)
        XCTAssertEqual(ReadPolicy.attemptDate(previous: before, wasReading: true, isReading: false, now: now), now)
        XCTAssertEqual(ReadPolicy.attemptDate(previous: before, wasReading: true, isReading: true, now: now), before)
        XCTAssertEqual(ReadPolicy.attemptDate(previous: before, wasReading: false, isReading: false, now: now), before)
    }

    func testPermissionIsAskedAfterAnyReadingWithTheAppInFront() {
        var incomplete = BandSnapshot(readAt: date(10))
        incomplete.unread = [.spo2]
        XCTAssertTrue(AlertState.shouldAskPermission(after: incomplete, isActive: true))
        XCTAssertFalse(AlertState.shouldAskPermission(after: incomplete, isActive: false))
        XCTAssertFalse(AlertState.shouldAskPermission(after: nil, isActive: true))
    }

    // MARK: Firma

    func testTheExpiryIsReadFromInsideTheSignedProfile() {
        var profile = Data([0x30, 0x82, 0x00, 0xFF])
        profile.append(Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>ExpirationDate</key><date>2030-01-17T10:00:00Z</date></dict></plist>
        """.utf8))
        profile.append(Data([0xA0, 0x00]))
        // Las 10:00 UTC son las 11:00 en Madrid.
        XCTAssertEqual(SigningProfile.expirationDate(in: profile), date(17, hour: 11))
        XCTAssertNil(SigningProfile.expirationDate(in: Data([0x30, 0x82])))
        XCTAssertNil(SigningProfile.expirationDate(in: Data()))
    }

    private func signature(_ state: inout AlertState, expires: Date, now: Date, canNotify: Bool = true) -> [Date?]? {
        let actions = state.update(
            reading: nil, stepsGoal: 10_000, signingExpires: expires, canNotify: canNotify, now: now, calendar: calendar
        )
        return actions.isEmpty ? nil : actions.map { $0.notice?.date }
    }

    func testTheSignatureIsAnnouncedADayBeforeAndOnlyOnce() {
        var state = AlertState()
        XCTAssertEqual(signature(&state, expires: date(17, hour: 11), now: date(10)), [date(16, hour: 11)])
        // Se vuelve a programar al arrancar.
        XCTAssertEqual(signature(&state, expires: date(17, hour: 11), now: date(12)), [date(16, hour: 11)])
        // Ya ha saltado: no se repite.
        XCTAssertNil(signature(&state, expires: date(17, hour: 11), now: date(16, hour: 12)))
    }

    func testWithLessThanADayLeftItWarnsNowOnce() {
        var state = AlertState()
        XCTAssertEqual(signature(&state, expires: date(17, hour: 11), now: date(16, hour: 20)), [nil])
        XCTAssertNil(signature(&state, expires: date(17, hour: 11), now: date(16, hour: 21)))
        // Otra firma, otro aviso.
        XCTAssertEqual(signature(&state, expires: date(24, hour: 11), now: date(17)), [date(23, hour: 11)])
    }

    func testNoSignatureNoticeWithoutPermissionOrOnceExpired() {
        var state = AlertState()
        XCTAssertNil(signature(&state, expires: date(17), now: date(16, hour: 12), canNotify: false))
        XCTAssertNil(signature(&state, expires: date(17), now: date(17, hour: 1)))
        XCTAssertEqual(signature(&state, expires: date(17), now: date(16, hour: 12)), [nil])
    }

    // MARK: Batería

    private enum Expected: Equatable {
        case nothing, cancel, now, at(Date)
    }

    private func record(_ log: inout BatteryLog, _ level: Int, _ when: Date, canNotify: Bool = true) -> Expected {
        guard let action = log.record(level: level, at: when, canNotify: canNotify) else { return .nothing }
        XCTAssertEqual(action.kind, .battery)
        guard let notice = action.notice else { return .cancel }
        return notice.date.map(Expected.at) ?? .now
    }

    func testLowBatteryWarnsOncePerDischarge() {
        var log = BatteryLog()
        XCTAssertEqual(record(&log, 21, date(1)), .cancel)
        XCTAssertEqual(record(&log, 20, date(1, hour: 1)), .now)
        XCTAssertEqual(record(&log, 18, date(1, hour: 2)), .nothing)
        // Un baile de la medida no es una carga.
        XCTAssertEqual(record(&log, 22, date(1, hour: 3)), .nothing)
        // Cargada: empieza otro ciclo.
        XCTAssertEqual(record(&log, 90, date(1, hour: 5)), .cancel)
        XCTAssertEqual(record(&log, 19, date(5)), .now)
    }

    func testASlowChargeAlsoStartsANewCycle() {
        var log = BatteryLog()
        XCTAssertEqual(record(&log, 15, date(1)), .now)
        XCTAssertEqual(record(&log, 18, date(1, hour: 1)), .nothing)
        XCTAssertEqual(record(&log, 21, date(1, hour: 2)), .cancel)
    }

    func testTheWarningIsScheduledFromTheDrainRate() {
        var log = BatteryLog()
        XCTAssertEqual(record(&log, 80, date(1)), .cancel)
        // 4 puntos; 10 puntos pero solo 5 horas: aún no se sabe el ritmo.
        XCTAssertEqual(record(&log, 76, date(1, hour: 4)), .cancel)
        XCTAssertEqual(record(&log, 70, date(1, hour: 5)), .cancel)
        var slow = BatteryLog()
        _ = record(&slow, 80, date(1))
        // 12 horas, pero solo 4 puntos.
        XCTAssertEqual(record(&slow, 76, date(1, hour: 12)), .cancel)
        // 20 puntos en 24 h; de 60 a 20 quedan 40: 48 h más.
        XCTAssertEqual(record(&log, 60, date(2)), .at(date(4)))
    }

    func testAfterTheScheduledWarningThereIsNoSecondOne() {
        var log = BatteryLog()
        _ = record(&log, 80, date(1))
        XCTAssertEqual(record(&log, 60, date(2)), .at(date(4)))
        XCTAssertEqual(record(&log, 25, date(4, hour: 1)), .nothing)
        XCTAssertEqual(record(&log, 18, date(4, hour: 9)), .nothing)
    }

    func testWithoutPermissionTheWarningIsNotSpent() {
        var log = BatteryLog()
        XCTAssertEqual(record(&log, 15, date(1), canNotify: false), .nothing)
        XCTAssertEqual(record(&log, 14, date(1, hour: 1)), .now)
    }

    func testTheBatteryLogSurvivesBeingSaved() throws {
        var log = BatteryLog()
        _ = record(&log, 15, date(1))
        var opened = try JSONDecoder().decode(BatteryLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(record(&opened, 14, date(1, hour: 1)), .nothing)
    }

    // MARK: Pasos

    private func reading(day: Int, steps: Int) -> BandSnapshot {
        var snapshot = BandSnapshot(readAt: date(day, hour: 20))
        snapshot.steps = DaySeries(day: date(day), samples: [MinuteSample(minute: 480, value: steps)])
        return snapshot
    }

    private func steps(_ state: inout AlertState, _ snapshot: BandSnapshot, goal: Int = 8000, now: Date, canNotify: Bool = true) -> [String] {
        state.update(reading: snapshot, stepsGoal: goal, signingExpires: nil, canNotify: canNotify, now: now, calendar: calendar)
            .compactMap { $0.kind == .steps ? $0.notice?.body : nil }
    }

    func testTheStepsGoalIsAnnouncedOnceADay() {
        var state = AlertState()
        XCTAssertEqual(steps(&state, reading(day: 10, steps: 7999), now: date(10, hour: 20)), [])
        XCTAssertEqual(steps(&state, reading(day: 10, steps: 8000), now: date(10, hour: 21)), ["Hoy llevas 8000 pasos."])
        XCTAssertEqual(steps(&state, reading(day: 10, steps: 9000), now: date(10, hour: 22)), [])
        XCTAssertEqual(steps(&state, reading(day: 11, steps: 8500), now: date(11, hour: 20)), ["Hoy llevas 8500 pasos."])
    }

    func testYesterdayStepsOrNoPermissionDoNotAnnounce() {
        var state = AlertState()
        XCTAssertEqual(steps(&state, reading(day: 9, steps: 9000), now: date(10, hour: 1)), [])
        XCTAssertEqual(steps(&state, reading(day: 10, steps: 9000), now: date(10, hour: 20), canNotify: false), [])
        XCTAssertEqual(steps(&state, reading(day: 10, steps: 9000), now: date(10, hour: 21)).count, 1)
    }

    func testTheGoalChangesTheRingAndItsLabel() {
        let series = DaySeries(day: date(10), samples: [MinuteSample(minute: 0, value: 4000)])
        XCTAssertEqual(StepsSummary(series: series, goal: 8000)?.goalProgress, 0.5)
        var snapshot = BandSnapshot(readAt: date(10))
        snapshot.steps = series
        XCTAssertEqual(TodaySummary(snapshot: snapshot, stepsGoal: 5000).steps?.goalProgress, 0.8)
        XCTAssertEqual(TodayFormat.goal(10_000), "10 k")
        XCTAssertEqual(TodayFormat.goal(7500), "7,5 k")
    }
}
