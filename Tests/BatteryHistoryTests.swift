import XCTest
@testable import CheryCore

final class BatteryHistoryTests: XCTestCase {
    private func sample(_ seconds: TimeInterval, _ voltage: Double) -> BatterySample {
        BatterySample(date: Date(timeIntervalSince1970: 1_800_000_000 + seconds),
                      voltage: voltage)
    }

    func testStatsRestingAndCharging() {
        let stats = BatteryAnalysis.stats(samples: [
            sample(0, 12.5), sample(300, 12.4), sample(600, 12.6),
            sample(900, 14.5), sample(1200, 15.0),
        ])
        XCTAssertEqual(stats.count, 5)
        XCTAssertEqual(stats.minimum?.voltage, 12.4)
        XCTAssertEqual(stats.maximum?.voltage, 15.0)
        XCTAssertEqual(stats.restingMedian, 12.5)
        XCTAssertEqual(stats.chargingMedian, 14.75)
        XCTAssertEqual(stats.latestResting?.voltage, 12.6)
    }

    func testCrankEventMergedAndRecovered() {
        let events = BatteryAnalysis.crankEvents(samples: [
            sample(0, 12.5),
            sample(30, 10.8),
            sample(35, 10.2),
            sample(90, 14.6),
        ])
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.minimumVoltage, 10.2)
        XCTAssertEqual(events.first?.beforeVoltage, 12.5)
        XCTAssertEqual(events.first?.recoveredToCharging, true)
    }

    func testCrankRequiresRestingBefore() {
        // 一直低压没有跌落前正常值，不算启动跌落事件。
        let events = BatteryAnalysis.crankEvents(samples: [
            sample(0, 11.0), sample(30, 10.5),
        ])
        XCTAssertTrue(events.isEmpty)
    }

    func testHealthHintsLowResting() {
        let stats = BatteryAnalysis.stats(samples: [
            sample(0, 11.9), sample(300, 11.9), sample(600, 12.0),
        ])
        let hints = BatteryAnalysis.healthHints(stats: stats)
        XCTAssertEqual(hints.first?.level, .critical)
    }

    func testDownsampleKeepsMinimum() {
        var samples: [BatterySample] = (0 ..< 1000).map { sample(TimeInterval($0), 12.5) }
        samples[500] = sample(500, 9.8)
        let down = BatteryAnalysis.downsampled(samples, maxPoints: 100)
        XCTAssertLessThanOrEqual(down.count, 100)
        XCTAssertEqual(down.map(\.voltage).min(), 9.8)
    }

    func testPreStartRestingPicksFirstBeforeChargingEachDay() {
        // 基准时间 2027-01-15 08:00 UTC 附近；用固定时区日历避免跨日歧义。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ base: Date, _ seconds: TimeInterval, _ voltage: Double) -> BatterySample {
            BatterySample(date: base.addingTimeInterval(seconds), voltage: voltage)
        }
        let samples = [
            at(day1, 0, 12.3),        // 第 1 天启动前静置，应选中
            at(day1, 60, 10.4),       // 启动跌落
            at(day1, 300, 14.6),      // 充电
            at(day1, 3600, 12.9),     // 熄火后表面电荷，不应选中
            at(day1, 86_400, 14.5),   // 第 2 天先充电，启动前没采到，不计
            at(day1, 86_700, 12.8),
            at(day1, 172_800, 12.2),  // 第 3 天启动前静置，应选中
            at(day1, 173_100, 14.4),
        ]
        let preStart = BatteryAnalysis.preStartResting(samples: samples, calendar: calendar)
        XCTAssertEqual(preStart.map(\.voltage), [12.3, 12.2])
    }

    func testRetentionIsSevenDays() {
        XCTAssertEqual(BatteryHistory.retention, 7 * 86_400)
    }
}
