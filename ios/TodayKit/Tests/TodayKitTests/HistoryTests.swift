import BandProtocol
import TodayKit
import XCTest

/// Todos los datos son inventados. Los valores esperados están calculados a mano, no con el código que se prueba.
final class HistoryTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2030, month: 1, day: day, hour: hour))!
    }

    private func samples(_ values: [(Int, Int)]) -> [MinuteSample] {
        values.map { MinuteSample(minute: $0.0, value: $0.1) }
    }

    private func night(minutes: Int, day: Int = 10) -> SleepNight {
        SleepNight(day: date(day), start: 0, end: minutes, stages: [SleepStage(phase: .light, minutes: minutes)])
    }

    private func snapshot(readAt: Date? = nil, _ days: [BandDay]) -> BandSnapshot {
        var snapshot = BandSnapshot(readAt: readAt ?? date(10, hour: 12))
        snapshot.days = days
        return snapshot
    }

    private func day(_ day: Int, _ change: (inout BandDay) -> Void = { _ in }) -> BandDay {
        var record = BandDay(day: date(day))
        change(&record)
        return record
    }

    private func history(_ snapshots: BandSnapshot...) -> History {
        var history = History()
        for snapshot in snapshots { history.merge(snapshot, calendar: calendar) }
        return history
    }

    private func full() -> BandDay {
        day(10) {
            $0.hrv = samples([(0, 40), (30, 41)])
            $0.heartRate = samples([(0, 60)])
            $0.stress = samples([(0, 30)])
            $0.steps = samples([(480, 200)])
            $0.spo2 = samples([(0, 95), (0, 98)])
            $0.temperature = samples([(0, 362)])
            $0.sleep = night(minutes: 420)
        }
    }

    func testKeyIsTheLocalDay() {
        // Las 00:00 del 10 en Madrid son todavía el 9 en UTC.
        XCTAssertEqual(History.key(for: date(10), calendar: calendar), "2030-01-10")
        XCTAssertEqual(History.key(for: date(9, hour: 23), calendar: calendar), "2030-01-09")
    }

    func testOneRecordPerDay() {
        let history = history(snapshot([day(9) { $0.hrv = samples([(0, 39)]) }, full()]))
        XCTAssertEqual(history.days.keys.sorted(), ["2030-01-09", "2030-01-10"])
        XCTAssertEqual(history.days["2030-01-10"], full())
    }

    func testAnEmptyReplyDeletesNothing() {
        let history = history(snapshot([full()]), snapshot([day(10)]), snapshot([]))
        XCTAssertEqual(history.days["2030-01-10"], full())
    }

    func testAPartialReplyKeepsWhatItDoesNotBringAndWinsWhereItDoes() {
        let history = history(snapshot([full()]), snapshot([day(10) {
            $0.hrv = samples([(60, 43), (30, 44)])
            $0.spo2 = samples([(0, 91), (0, 99)])
            $0.steps = samples([(480, 250)])
        }]))
        let merged = history.days["2030-01-10"]
        XCTAssertEqual(merged?.hrv, samples([(0, 40), (30, 44), (60, 43)]))
        // SpO₂ trae dos muestras por minuto: se sustituyen las dos.
        XCTAssertEqual(merged?.spo2, samples([(0, 91), (0, 99)]))
        XCTAssertEqual(merged?.steps, samples([(480, 250)]))
        XCTAssertEqual(merged?.heartRate, samples([(0, 60)]))
        XCTAssertEqual(merged?.stress, samples([(0, 30)]))
        XCTAssertEqual(merged?.temperature, samples([(0, 362)]))
        XCTAssertEqual(merged?.sleep, night(minutes: 420))
    }

    func testReadingTwiceDoesNotDuplicate() {
        let once = history(snapshot([full()]))
        XCTAssertEqual(history(snapshot([full()]), snapshot([full()])), once)
        XCTAssertEqual(once.days["2030-01-10"]?.spo2.count, 2)
    }

    func testANightOnlyReplacesAnotherIfItIsAsLongOrLonger() {
        func merged(_ minutes: Int, _ stages: SleepPhase) -> SleepNight? {
            let new = SleepNight(day: date(10), start: 0, end: minutes, stages: [SleepStage(phase: stages, minutes: minutes)])
            return history(snapshot([full()]), snapshot([day(10) { $0.sleep = new }])).days["2030-01-10"]?.sleep
        }
        XCTAssertEqual(merged(419, .deep)?.end, 420)
        XCTAssertEqual(merged(419, .deep)?.stages.first?.phase, .light)
        XCTAssertEqual(merged(420, .deep)?.stages.first?.phase, .deep)
        XCTAssertEqual(merged(450, .deep)?.end, 450)
    }

    private func night(_ day: Int, start: Int, end: Int) -> SleepNight {
        SleepNight(day: date(day), start: start, end: end, stages: [SleepStage(phase: .light, minutes: end - start)])
    }

    private func nightDay(_ day: Int, start: Int, end: Int) -> BandDay {
        self.day(day) { $0.sleep = night(day, start: start, end: end) }
    }

    private func sleepStarts(_ history: History) -> [String: Int] {
        history.days.compactMapValues { $0.sleep?.start }
    }

    func testYesterdaysNightIsNotAcceptedAgainAsTodays() {
        // La del 9 llega fechada como la del 10.
        var saved = history(snapshot([nightDay(9, start: 0, end: 480)]))
        saved.merge(snapshot([nightDay(10, start: 0, end: 480)]), calendar: calendar)
        XCTAssertEqual(sleepStarts(saved), ["2030-01-09": 0])
        // Y la de verdad, aunque sea más corta, entra.
        saved.merge(snapshot([nightDay(10, start: 60, end: 360)]), calendar: calendar)
        XCTAssertEqual(sleepStarts(saved), ["2030-01-09": 0, "2030-01-10": 60])
    }

    func testACopyAlreadySavedCanBeCorrected() throws {
        // Guardado mal: la noche del 9 está en el 9 y en el 10.
        let data = Data("""
        {"version":1,"days":{
        "2030-01-09":{"day":915836400,"sleep":{"day":915836400,"start":0,"end":480}},
        "2030-01-10":{"day":915922800,"sleep":{"day":915922800,"start":0,"end":480}}}}
        """.utf8)
        var saved = try History(data: data)
        var shorter = BandDay(day: date(10))
        shorter.sleep = SleepNight(day: date(10), start: 60, end: 360, stages: [])
        saved.merge(snapshot([shorter]), calendar: calendar)
        XCTAssertEqual(sleepStarts(saved), ["2030-01-09": 0, "2030-01-10": 60])
    }

    func testANightSavedALaterDayMovesWhereItBelongs() {
        // La del 9 quedó solo en el 10; una lectura buena la trae en el 9.
        let saved = history(snapshot([nightDay(10, start: 0, end: 480)]), snapshot([nightDay(9, start: 0, end: 480)]))
        XCTAssertEqual(sleepStarts(saved), ["2030-01-09": 0])
        XCTAssertNil(saved.days["2030-01-10"])
    }

    /// Un archivo de la versión 1 con lo mínimo: tiene que seguir abriendo aunque los tipos ganen campos.
    func testAVersionOneFileWithMissingKeysStillOpens() throws {
        let data = Data("""
        {"version":1,"days":{"2030-01-10":{"day":915922800,"hrv":[{"minute":0,"value":40}],
        "sleep":{"day":915922800,"start":0,"end":400}}}}
        """.utf8)
        let history = try History(data: data)
        XCTAssertEqual(history.days["2030-01-10"], day(10) {
            $0.hrv = samples([(0, 40)])
            $0.sleep = SleepNight(day: date(10), start: 0, end: 400, stages: [])
        })
        XCTAssertNil(history.lastCompleteRead)
        XCTAssertEqual(try History(data: Data(#"{"version":1}"#.utf8)), History())
    }

    func testAPartialReadingIsKeptWithoutMovingTheStartOfTheNextOne() {
        var partial = snapshot(readAt: date(11, hour: 8), [day(11) { $0.hrv = samples([(0, 44)]) }])
        partial.interrupted = true
        let saved = history(snapshot([full()]), partial)
        XCTAssertEqual(saved.days["2030-01-11"]?.hrv, samples([(0, 44)]))
        XCTAssertEqual(saved.lastCompleteRead, date(10, hour: 12))
    }

    func testAReadingWithTheBandOnAnotherDayDoesNotCount() {
        var wrong = snapshot([])
        wrong.clockMismatch = true
        XCTAssertNil(history(wrong).lastCompleteRead)
    }

    func testAsideFilesAreRecognised() {
        // 1.000 segundos desde 1970.
        XCTAssertEqual(History.asideName(at: Date(timeIntervalSince1970: 1000)), "historico-apartado-1000.json")
        XCTAssertTrue(History.hasAside(in: ["historico.json", "historico-apartado-1000.json"]))
        XCTAssertFalse(History.hasAside(in: ["historico.json", "ultima-lectura.json"]))
    }

    func testADayWithNothingIsNotSaved() {
        XCTAssertEqual(history(snapshot([day(9)])).days, [:])
    }

    func testOnlyACompleteReadingMovesTheStartOfTheNextOne() {
        var incomplete = snapshot(readAt: date(11, hour: 8), [full()])
        incomplete.missedDays = [date(9)]
        var unread = snapshot(readAt: date(11, hour: 9), [full()])
        unread.unread = [.spo2]
        XCTAssertNil(history(incomplete, unread).lastCompleteRead)
        XCTAssertEqual(history(snapshot([full()]), incomplete, unread).lastCompleteRead, date(10, hour: 12))
    }

    func testAReadingSavedBeforeTheHistoryComesInAsItsDays() {
        var old = BandSnapshot(
            readAt: date(10, hour: 12),
            hrv: DaySeries(day: date(10), samples: samples([(0, 40)])),
            heartRate: DaySeries(day: date(9), samples: samples([(0, 61)])),
            sleep: night(minutes: 400)
        )
        old.steps = DaySeries(day: date(10), samples: samples([(480, 90)]))
        old.stress = DaySeries(day: date(10), samples: samples([(0, 31)]))
        old.spo2 = DaySeries(day: date(10), samples: samples([(0, 97)]))
        old.temperature = DaySeries(day: date(9), samples: samples([(0, 361)]))
        let history = history(old)
        XCTAssertEqual(history.days["2030-01-10"], day(10) {
            $0.hrv = samples([(0, 40)])
            $0.steps = samples([(480, 90)])
            $0.stress = samples([(0, 31)])
            $0.spo2 = samples([(0, 97)])
            $0.sleep = night(minutes: 400)
        })
        XCTAssertEqual(history.days["2030-01-09"], day(9) {
            $0.heartRate = samples([(0, 61)])
            $0.temperature = samples([(0, 361)])
        })
        XCTAssertEqual(history.days.count, 2)
        // No se sabe si aquella lectura fue completa: la siguiente lee toda la semana.
        XCTAssertNil(history.lastCompleteRead)
    }

    func testSavedAndOpenedAgain() throws {
        let saved = history(snapshot([full()]))
        XCTAssertEqual(try History(data: saved.encoded()), saved)
        XCTAssertEqual(saved.version, 1)
    }

    func testOnlyAMissingFileStartsFromScratch() throws {
        struct Locked: Error {}
        let saved = history(snapshot([full()]))
        let data = try saved.encoded()
        XCTAssertEqual(History.open(fileExists: false, read: { throw Locked() }), .ready(History()))
        XCTAssertEqual(History.open(fileExists: true, read: { data }), .ready(saved))
        XCTAssertEqual(History.open(fileExists: true, read: { throw Locked() }), .unavailable)
        XCTAssertEqual(History.open(fileExists: true, read: { Data("x".utf8) }), .broken)
        XCTAssertEqual(History.open(fileExists: true, read: { Data() }), .broken)
    }

    func testAnUnknownVersionOrABrokenFileIsNotOpened() {
        XCTAssertThrowsError(try History(data: Data(#"{"version":2,"days":{}}"#.utf8))) {
            XCTAssertEqual($0 as? History.Failure, .unknownVersion(2))
        }
        XCTAssertThrowsError(try History(data: Data(#"{"version":1,"days":"#.utf8)))
        XCTAssertThrowsError(try History(data: Data()))
    }
}
