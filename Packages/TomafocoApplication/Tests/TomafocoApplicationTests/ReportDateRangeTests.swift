import XCTest
import TomafocoDomain
@testable import TomafocoApplication

/// RF-10.8: período personalizado — dias inteiros, inclusivo nas duas pontas.
final class ReportDateRangeTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    /// 2026-07-20 00:00 UTC.
    private let day0 = Date(timeIntervalSince1970: 1_784_505_600)

    private func at(day: Int, hour: Double = 0) -> Date {
        day0.addingTimeInterval(Double(day) * 86_400 + hour * 3_600)
    }

    func test_interval_cobreDiasInteirosIgnorandoAHora() {
        let interval = ReportDateRange.interval(from: at(day: 0, hour: 15), to: at(day: 2, hour: 8), calendar: calendar)
        XCTAssertEqual(interval.start, at(day: 0))
        XCTAssertTrue(interval.contains(at(day: 0)))
        XCTAssertTrue(interval.contains(at(day: 2, hour: 23.99)))
        XCTAssertFalse(interval.contains(at(day: 3)), "meia-noite seguinte fica fora")
        XCTAssertFalse(interval.contains(at(day: -1, hour: 23.99)))
    }

    func test_interval_mesmoDia_cobreODiaTodo() {
        let interval = ReportDateRange.interval(from: at(day: 5, hour: 10), to: at(day: 5, hour: 9), calendar: calendar)
        XCTAssertTrue(interval.contains(at(day: 5)))
        XCTAssertTrue(interval.contains(at(day: 5, hour: 23.5)))
        XCTAssertFalse(interval.contains(at(day: 6)))
    }

    func test_interval_datasInvertidas_saoTrocadas() {
        let interval = ReportDateRange.interval(from: at(day: 4), to: at(day: 1), calendar: calendar)
        XCTAssertEqual(interval.start, at(day: 1))
        XCTAssertTrue(interval.contains(at(day: 4, hour: 12)))
        XCTAssertFalse(interval.contains(at(day: 5)))
    }

    func test_interval_aplicadoNoReportBuilder_recortaAsSessoes() {
        func record(day: Int) -> SessionRecord {
            SessionRecord(sessionID: UUID(), phase: .focus, startedAt: at(day: day, hour: 9),
                          endedAt: at(day: day, hour: 9.5), outcome: .completed, cycleNumber: 1, taskIDs: [])
        }
        let records = (0...5).map(record(day:))
        let report = ReportBuilder.build(
            records: records, tasks: [],
            interval: ReportDateRange.interval(from: at(day: 1), to: at(day: 3), calendar: calendar),
            now: at(day: 10), calendar: calendar)
        XCTAssertEqual(report.dailyTotals.map(\.day), [at(day: 1), at(day: 2), at(day: 3)])
        XCTAssertEqual(report.summary.completedFocusCount, 3)
    }
}
