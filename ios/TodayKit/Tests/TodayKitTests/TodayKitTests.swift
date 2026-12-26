import BandProtocol
import TodayKit
import XCTest

/// Todos los datos son inventados. Los valores esperados están calculados a mano, no con el código que se prueba.
final class TodayKitTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ day: Int, month: Int = 1, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2030, month: month, day: day, hour: hour, minute: minute))!
    }

    private func night(_ stages: [(SleepPhase, Int)]) -> SleepNight {
        SleepNight(day: date(10), start: 1421, end: 435, stages: stages.map { SleepStage(phase: $0.0, minutes: $0.1) })
    }

    private func series(_ minutes: [(Int, Int)]) -> DaySeries {
        DaySeries(day: date(10), samples: minutes.map { MinuteSample(minute: $0.0, value: $0.1) })
    }

    func testSleepDoesNotCountAwakeMinutes() {
        let sleep = SleepSummary(night: night([(.light, 100), (.awake, 20), (.deep, 60), (.light, 50), (.rem, 70)]))
        XCTAssertEqual(sleep?.asleepMinutes, 280)
        XCTAssertEqual(sleep?.phases.map(\.phase), [.deep, .rem, .light, .awake])
        XCTAssertEqual(sleep?.phases.map(\.minutes), [60, 70, 150, 20])
        XCTAssertEqual(sleep?.phases.map(\.share), [0.2, 70.0 / 300, 0.5, 20.0 / 300])
        XCTAssertEqual(sleep?.goalProgress, 280.0 / 480)
    }

    func testSleepProgressStopsAtTheGoal() {
        XCTAssertEqual(SleepSummary(night: night([(.light, 600)]))?.goalProgress, 1)
    }

    func testNightWithoutSleepIsNoData() {
        XCTAssertNil(SleepSummary(night: night([(.awake, 40)])))
        XCTAssertNil(SleepSummary(night: night([])))
    }

    func testSeriesFiguresAndOrder() {
        let summary = SeriesSummary(series: series([(10, 61), (0, 52), (5, 57)]))
        XCTAssertEqual(summary?.samples.map(\.minute), [0, 5, 10])
        XCTAssertEqual(summary?.minimum, 52)
        XCTAssertEqual(summary?.average, 57)
        XCTAssertEqual(summary?.maximum, 61)
        XCTAssertNil(SeriesSummary(series: series([])))
    }

    func testLineBreaksOnlyWhereMoreThanOneMeasureIsMissing() {
        let summary = SeriesSummary(series: series([(0, 50), (5, 51), (15, 52), (30, 53), (35, 54), (90, 55)]))
        XCTAssertEqual(summary?.segments.map { $0.map(\.minute) }, [[0, 5, 15], [30, 35], [90]])
    }

    func testNearestSample() {
        let summary = SeriesSummary(series: series([(0, 50), (60, 51), (120, 52)]))
        XCTAssertEqual(summary?.sample(nearest: 89)?.value, 51)
        XCTAssertEqual(summary?.sample(nearest: 91)?.value, 52)
    }

    func testEmptySnapshotHasNoData() {
        let summary = TodaySummary(snapshot: nil)
        XCTAssertNil(summary.sleep)
        XCTAssertNil(summary.heartRate)
        XCTAssertNil(summary.hrv)
    }

    func testSnapshotKeepsEachMetricApart() {
        let snapshot = BandSnapshot(readAt: date(10), hrv: series([(0, 48)]), heartRate: series([(0, 60)]))
        let summary = TodaySummary(snapshot: snapshot)
        XCTAssertEqual(summary.hrv?.average, 48)
        XCTAssertEqual(summary.heartRate?.average, 60)
        XCTAssertNil(summary.sleep)
    }

    func testLineGoesThroughTheMiddleOfTwoValuesAtTheSameTime() {
        let summary = SeriesSummary(series: series([(0, 94), (0, 99), (60, 97), (60, 97), (240, 95), (240, 98)]))
        XCTAssertEqual(summary?.segments, [
            [MinuteSample(minute: 0, value: 97), MinuteSample(minute: 60, value: 97)],
            [MinuteSample(minute: 240, value: 97)],
        ])
        XCTAssertEqual(summary?.minimum, 94)
        XCTAssertEqual(summary?.maximum, 99)
    }

    func testStepsAreTheSumAndStopAtTheGoal() {
        let steps = StepsSummary(series: series([(480, 1200), (495, 0), (600, 800)]))
        XCTAssertEqual(steps?.total, 2000)
        XCTAssertEqual(steps?.goalProgress, 0.2)
        XCTAssertEqual(StepsSummary(series: series([(0, 12_500)]))?.goalProgress, 1)
        XCTAssertNil(StepsSummary(series: series([])))
    }

    func testEveryExtraMetricReachesItsOwnPlace() {
        var snapshot = BandSnapshot(readAt: date(10))
        snapshot.steps = series([(0, 30)])
        snapshot.spo2 = series([(0, 97)])
        snapshot.temperature = series([(0, 365)])
        snapshot.stress = series([(0, 41)])
        snapshot.unread = [.stress]
        let summary = TodaySummary(snapshot: snapshot)
        XCTAssertEqual(summary.steps?.total, 30)
        XCTAssertEqual(summary.spo2?.average, 97)
        XCTAssertEqual(summary.temperature?.average, 365)
        XCTAssertEqual(summary.stress?.average, 41)
        XCTAssertEqual(summary.unread, [.stress])
    }

    func testDegreesAndCount() {
        XCTAssertEqual(TodayFormat.degrees(365), "36,5")
        XCTAssertEqual(TodayFormat.degrees(370), "37,0")
        XCTAssertEqual(TodayFormat.count(0), "0")
        XCTAssertEqual(TodayFormat.count(8432), "8432")
        XCTAssertEqual(TodayFormat.count(10_000), "10.000")
        XCTAssertEqual(TodayFormat.count(13_005), "13.005")
    }

    func testCardCaption() {
        let now = date(10, hour: 9)
        XCTAssertEqual(TodayFormat.caption("media", day: date(9), unread: false, now: now, calendar: calendar), "media · ayer")
        XCTAssertEqual(TodayFormat.caption("media", day: date(10), unread: true, now: now, calendar: calendar), "media · hoy")
        XCTAssertEqual(TodayFormat.caption("media", day: nil, unread: true, now: now, calendar: calendar), "no se pudo leer")
        XCTAssertEqual(TodayFormat.caption("media", day: nil, unread: false, now: now, calendar: calendar), "sin dato")
    }

    func testDurationAndClock() {
        XCTAssertEqual(TodayFormat.duration(432), "7h 12m")
        XCTAssertEqual(TodayFormat.duration(65), "1h 05m")
        XCTAssertEqual(TodayFormat.duration(22), "0h 22m")
        XCTAssertEqual(TodayFormat.clock(1421), "23:41")
        XCTAssertEqual(TodayFormat.clock(435), "07:15")
    }

    func testDayNames() {
        let now = date(10, hour: 0, minute: 30)
        XCTAssertEqual(TodayFormat.day(date(10), now: now, calendar: calendar), "hoy")
        XCTAssertEqual(TodayFormat.day(date(9), now: now, calendar: calendar), "ayer")
        XCTAssertEqual(TodayFormat.day(date(8), now: now, calendar: calendar), "8 ene")
        XCTAssertEqual(TodayFormat.day(date(23, month: 12), now: now, calendar: calendar), "23 dic")
        XCTAssertEqual(TodayFormat.night(date(10), now: now, calendar: calendar), "anoche")
        XCTAssertEqual(TodayFormat.night(date(9), now: now, calendar: calendar), "ayer")
    }

    func testTimeAgo() {
        let now = date(10, hour: 12)
        XCTAssertEqual(TodayFormat.timeAgo(now.addingTimeInterval(-44), now: now), "ahora mismo")
        XCTAssertEqual(TodayFormat.timeAgo(now.addingTimeInterval(60), now: now), "ahora mismo")
        XCTAssertEqual(TodayFormat.timeAgo(now.addingTimeInterval(-12 * 60), now: now), "hace 12 min")
        XCTAssertEqual(TodayFormat.timeAgo(now.addingTimeInterval(-3 * 3600), now: now), "hace 3 h")
        XCTAssertEqual(TodayFormat.timeAgo(now.addingTimeInterval(-48 * 3600), now: now), "hace 2 d")
    }
}
