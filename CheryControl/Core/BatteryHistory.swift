import Foundation
import Combine

/// 电瓶电压历史：盒子 0x2C 状态帧约每秒一帧，全量存会爆。
/// 节流去重后落盘：电压变化 ≥0.1V 且距上条 ≥5 秒记一条；
/// 大幅跳变（≥0.3V，如启动瞬间跌落）放宽到 ≥1 秒，尽量抓住跌落谷底；
/// 电压不变时每 5 分钟记一条心跳，静置趋势才有时间轴。
/// 只保留过去 7 天、最多 10000 条，过期自动清理。只在蓝牙连着盒子时有数据（人在车边），
/// 断开期间无记录，分析结论须按这个口径理解。
struct BatterySample: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var voltage: Double
}

enum BatteryAnalysis {
    struct Stats: Equatable {
        var count: Int
        var latest: BatterySample?
        var minimum: BatterySample?
        var maximum: BatterySample?
        var average: Double?
        /// 静置电压中位数：11.5–13.0V 样本（排除充电 >13.0 与启动跌落 <11.5）。
        var restingMedian: Double?
        var restingCount: Int
        /// 最近一条静置样本。
        var latestResting: BatterySample?
        /// 每日启动前静置样本：当天首次充电样本之前的第一条静置样本。
        /// 这是久停后、未被表面电荷抬高的真实静置电压，一天一条。
        var preStartResting: [BatterySample]
        var preStartRestingMedian: Double?
        /// 充电电压中位数：≥13.2V 样本（发动机发动、发电机工作）。
        var chargingMedian: Double?
        var chargingCount: Int
        /// 启动跌落事件（见 crankEvents）。
        var crankEvents: [CrankEvent]
        /// 静置中位数前后半段差（后-前），样本跨度够长才有值。
        var restingTrendDelta: Double?
    }

    struct CrankEvent: Identifiable, Equatable {
        var id: Date { date }
        var date: Date
        /// 跌落前电压（60 秒内最高）。
        var beforeVoltage: Double
        /// 跌落谷底。
        var minimumVoltage: Double
        /// 跌落后 2 分钟内是否升到充电电压（≥13.2V），即启动成功迹象。
        var recoveredToCharging: Bool
        var drop: Double { beforeVoltage - minimumVoltage }
    }

    static func stats(samples: [BatterySample]) -> Stats {
        let sorted = samples.sorted { $0.date < $1.date }
        let resting = sorted.filter { (11.5 ... 13.0).contains($0.voltage) }
        let charging = sorted.filter { $0.voltage >= 13.2 }
        let preStart = preStartResting(samples: sorted)
        return Stats(
            count: sorted.count,
            latest: sorted.last,
            minimum: sorted.min { $0.voltage < $1.voltage },
            maximum: sorted.max { $0.voltage < $1.voltage },
            average: sorted.isEmpty ? nil
                : sorted.reduce(0) { $0 + $1.voltage } / Double(sorted.count),
            restingMedian: median(resting.map(\.voltage)),
            restingCount: resting.count,
            latestResting: resting.last,
            preStartResting: preStart,
            preStartRestingMedian: median(preStart.map(\.voltage)),
            chargingMedian: median(charging.map(\.voltage)),
            chargingCount: charging.count,
            crankEvents: crankEvents(samples: sorted),
            restingTrendDelta: restingTrend(resting: resting))
    }

    /// 每日启动前静置：按自然日分组，取当天首次充电（≥13.2V）之前的第一条
    /// 静置样本（11.5–13.0V）。熄火后立刻采到的样本带表面电荷、偏高，
    /// 车内久坐带负载的样本偏低，都不进这个指标；久停后走近连上盒子、
    /// 还没启动时采到的第一条最接近真实静置电压。
    static func preStartResting(samples: [BatterySample],
                                calendar: Calendar = .current) -> [BatterySample] {
        let sorted = samples.sorted { $0.date < $1.date }
        var result: [BatterySample] = []
        var currentDay: Date?
        var dayDone = false
        for sample in sorted {
            let day = calendar.startOfDay(for: sample.date)
            if day != currentDay {
                currentDay = day
                dayDone = false
            }
            if dayDone { continue }
            if sample.voltage >= 13.2 || sample.voltage < 11.5 {
                // 当天先出现充电或启动跌落样本：启动前没采到静置，这天不计。
                dayDone = true
            } else if (11.5 ... 13.0).contains(sample.voltage) {
                result.append(sample)
                dayDone = true
            }
        }
        return result
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[mid - 1] + sorted[mid]) / 2
            : sorted[mid]
    }

    /// 启动跌落：电压跌到 <11.5V，且此前 60 秒内有 ≥12.0V（静置正常）；
    /// 3 分钟内的连续低点合并为一次事件，取谷底。
    static func crankEvents(samples: [BatterySample]) -> [CrankEvent] {
        let sorted = samples.sorted { $0.date < $1.date }
        var events: [CrankEvent] = []
        for (index, sample) in sorted.enumerated() where sample.voltage < 11.5 {
            let before = sorted[..<index].filter {
                sample.date.timeIntervalSince($0.date) <= 60 && $0.voltage >= 12.0
            }
            guard let beforeVoltage = before.map(\.voltage).max() else { continue }
            if let last = events.last,
               sample.date.timeIntervalSince(last.date) <= 180 {
                if sample.voltage < last.minimumVoltage {
                    events[events.count - 1] = CrankEvent(
                        date: sample.date,
                        beforeVoltage: max(last.beforeVoltage, beforeVoltage),
                        minimumVoltage: sample.voltage,
                        recoveredToCharging: last.recoveredToCharging)
                }
                continue
            }
            events.append(CrankEvent(date: sample.date,
                                     beforeVoltage: beforeVoltage,
                                     minimumVoltage: sample.voltage,
                                     recoveredToCharging: false))
        }
        // 回填启动成功迹象：谷底后 2 分钟内升到 ≥13.2V。
        return events.map { event in
            var event = event
            event.recoveredToCharging = sorted.contains {
                $0.date > event.date
                    && $0.date.timeIntervalSince(event.date) <= 120
                    && $0.voltage >= 13.2
            }
            return event
        }
    }

    /// 静置趋势：静置样本按时间对半分，前后中位数之差。
    /// 跨度不足 1 天或样本太少不下结论。
    static func restingTrend(resting: [BatterySample]) -> Double? {
        guard resting.count >= 10,
              let first = resting.first, let last = resting.last,
              last.date.timeIntervalSince(first.date) >= 86_400 else { return nil }
        let mid = resting.count / 2
        guard let early = median(resting[..<mid].map(\.voltage)),
              let late = median(resting[mid...].map(\.voltage)) else { return nil }
        return late - early
    }

    enum HealthLevel: Equatable {
        case good, fair, low, critical, unknown
    }

    struct HealthHint: Identifiable, Equatable {
        var id: String { title }
        var level: HealthLevel
        var title: String
        var detail: String
    }

    /// 健康提示（经验口径，非专业检测）：盒子电压分辨率 0.1V，
    /// 且只在连着盒子时采样，静置值可能带车载负载。
    static func healthHints(stats: Stats) -> [HealthHint] {
        var hints: [HealthHint] = []
        // 有至少 2 天的启动前静置样本时优先用它判定：全体静置中位数混了
        // 熄火后表面电荷（偏高）与车内负载（偏低），会掩盖真实亏电。
        let usePreStart = stats.preStartResting.count >= 2
        if let resting = usePreStart ? stats.preStartRestingMedian : stats.restingMedian {
            let text = usePreStart
                ? String(format: "启动前静置电压中位数 %.1f V（%d 天）",
                         resting, stats.preStartResting.count)
                : String(format: "静置电压中位数 %.1f V（%d 条）", resting, stats.restingCount)
            switch resting {
            case 12.4...:
                hints.append(.init(level: .good, title: "静置电压正常", detail: text))
            case 12.2 ..< 12.4:
                hints.append(.init(level: .fair, title: "静置电压略低",
                                   detail: text + "，电量不算满，长途跑一跑或充一次电再看"))
            case 12.0 ..< 12.2:
                hints.append(.init(level: .low, title: "静置电压偏低",
                                   detail: text + "，建议充电并留意是否亏电"))
            default:
                hints.append(.init(level: .critical, title: "静置电压过低",
                                   detail: text + "，有启动困难风险，建议尽快充电或检测电瓶"))
            }
        } else {
            hints.append(.init(level: .unknown, title: "静置样本不足",
                               detail: "熄火后在车边多连一会儿盒子，攒些静置电压再分析"))
        }
        if let worst = stats.crankEvents.min(by: { $0.minimumVoltage < $1.minimumVoltage }) {
            let text = String(format: "共 %d 次启动跌落，最低 %.1f V（跌 %.1f V）",
                              stats.crankEvents.count, worst.minimumVoltage, worst.drop)
            switch worst.minimumVoltage {
            case 10.0...:
                hints.append(.init(level: .good, title: "启动跌落正常", detail: text))
            case 9.5 ..< 10.0:
                hints.append(.init(level: .fair, title: "启动跌落偏深",
                                   detail: text + "，冷天或久停后留意启动是否吃力"))
            default:
                hints.append(.init(level: .low, title: "启动跌落过深",
                                   detail: text + "，电瓶内阻可能偏大，建议做一次专业检测"))
            }
        }
        if let charging = stats.chargingMedian {
            let text = String(format: "充电电压中位数 %.1f V（%d 条）", charging, stats.chargingCount)
            if charging > 15.2 {
                hints.append(.init(level: .fair, title: "充电电压偏高",
                                   detail: text + "，持续偏高建议检查发电机调节"))
            } else {
                hints.append(.init(level: .good, title: "充电电压正常", detail: text))
            }
        }
        if let delta = stats.restingTrendDelta, delta <= -0.2 {
            hints.append(.init(level: .low, title: "静置电压在下滑",
                               detail: String(format: "后半段静置中位数比前半段低 %.1f V，留意亏电或电瓶老化", -delta)))
        }
        return hints
    }

    /// 图表降采样：分桶保留每桶最低/最高点，启动跌落谷底不被抹掉。
    static func downsampled(_ samples: [BatterySample], maxPoints: Int = 300) -> [BatterySample] {
        let sorted = samples.sorted { $0.date < $1.date }
        guard sorted.count > maxPoints, maxPoints >= 4 else { return sorted }
        let bucketCount = maxPoints / 2
        let bucketSize = Double(sorted.count) / Double(bucketCount)
        var result: [BatterySample] = []
        for bucket in 0 ..< bucketCount {
            let start = Int(Double(bucket) * bucketSize)
            let end = min(sorted.count, Int(Double(bucket + 1) * bucketSize))
            guard start < end else { continue }
            let slice = sorted[start ..< end]
            let extremes = [slice.min { $0.voltage < $1.voltage },
                            slice.max { $0.voltage < $1.voltage }]
                .compactMap { $0 }
                .sorted { $0.date < $1.date }
            for point in extremes where result.last?.id != point.id {
                result.append(point)
            }
        }
        return result
    }
}

@MainActor
final class BatteryHistory: ObservableObject {
    static let shared = BatteryHistory()

    @Published private(set) var samples: [BatterySample] = []

    private static let key = "chery.batteryHistory.v1"
    private static let seededKey = "chery.batteryHistory.seeded"
    private static let limit = 10_000
    nonisolated static let retention: TimeInterval = 7 * 86_400

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([BatterySample].self, from: data) {
            samples = decoded.sorted { $0.date < $1.date }
        }
        // 首次启用时把已持久化的上次电压种一条，页面不至于全空；只种一次，清空后不复活。
        if samples.isEmpty, !UserDefaults.standard.bool(forKey: Self.seededKey) {
            UserDefaults.standard.set(true, forKey: Self.seededKey)
            let voltage = UserDefaults.standard.double(forKey: "aftermarket.battery.voltage")
            let at = UserDefaults.standard.double(forKey: "aftermarket.battery.updatedAt")
            if voltage > 0, at > 0 {
                samples = [BatterySample(date: Date(timeIntervalSince1970: at), voltage: voltage)]
                persist()
            }
        }
        prune()
    }

    /// 盒子每帧调用；内部节流去重（规则见文件头）。
    func record(voltage: Double, at date: Date = Date()) {
        guard (5.0 ... 20.0).contains(voltage) else { return }
        if let last = samples.last {
            let elapsed = date.timeIntervalSince(last.date)
            let delta = abs(voltage - last.voltage)
            let shouldRecord = (delta >= 0.3 && elapsed >= 1)
                || (delta >= 0.05 && elapsed >= 5)
                || elapsed >= 300
            guard shouldRecord else { return }
        }
        samples.append(BatterySample(date: date, voltage: voltage))
        prune()
        persist()
    }

    func clear() {
        samples = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    /// 日志导出文本（分享用，格式同蓝牙钥匙感应日志）：带统计与健康提示，方便发出来分析。
    var logExportText: String {
        // 导出文本会在页面构建时被 ShareLink 预先求值，不能在这里改 @Published 状态，
        // 否则视图更新中途变更数据可能把导航顶回去；只按保留期过滤出副本。
        let samples = samples.filter { $0.date >= Date().addingTimeInterval(-Self.retention) }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stats = BatteryAnalysis.stats(samples: samples)
        func v(_ value: Double?) -> String {
            value.map { String(format: "%.1f V", $0) } ?? "未知"
        }
        var lines = [
            "电瓶电压历史记录（过去 7 天）",
            "导出时间：\(formatter.string(from: Date()))",
            "样本数：\(stats.count) 条\(samples.first.map { "，\(formatter.string(from: $0.date)) 起" } ?? "")",
            "最新：\(v(stats.latest?.voltage))\(stats.latest.map { "（\(formatter.string(from: $0.date))）" } ?? "")",
            "最低：\(v(stats.minimum?.voltage))，最高：\(v(stats.maximum?.voltage))，平均：\(v(stats.average))",
            "静置中位数：\(v(stats.restingMedian))（\(stats.restingCount) 条），充电中位数：\(v(stats.chargingMedian))（\(stats.chargingCount) 条）",
            "启动前静置：\(stats.preStartResting.isEmpty ? "暂无" : stats.preStartResting.map { "\(formatter.string(from: $0.date)) \(String(format: "%.1f V", $0.voltage))" }.joined(separator: "；"))",
            "启动跌落：\(stats.crankEvents.count) 次\(stats.crankEvents.min(by: { $0.minimumVoltage < $1.minimumVoltage }).map { "，最低 \(String(format: "%.1f V", $0.minimumVoltage))" } ?? "")",
        ]
        lines += BatteryAnalysis.healthHints(stats: stats).map { "健康提示：\($0.title)——\($0.detail)" }
        lines.append("----")
        lines += samples.map {
            "\(formatter.string(from: $0.date)) 电瓶电压：\(String(format: "%.1f V", $0.voltage))"
        }
        return lines.joined(separator: "\n")
    }

    func exportCSV() -> String {
        let samples = samples.filter { $0.date >= Date().addingTimeInterval(-Self.retention) }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines = ["时间,电压(V)"]
        lines += samples.map { "\(formatter.string(from: $0.date)),\(String(format: "%.1f", $0.voltage))" }
        return lines.joined(separator: "\n")
    }

    /// 清理 7 天前过期数据（启动、记录、打开页面、导出时都会跑）。
    func pruneExpired() {
        let before = samples.count
        let cutoff = Date().addingTimeInterval(-Self.retention)
        samples.removeAll { $0.date < cutoff }
        if samples.count > Self.limit {
            samples = Array(samples.suffix(Self.limit))
        }
        if samples.count != before { persist() }
    }

    private func prune() { pruneExpired() }

    private func persist() {
        if let data = try? JSONEncoder().encode(samples) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
