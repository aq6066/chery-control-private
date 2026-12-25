import Foundation
import Combine

/// 最近操作记录：控车 / 蓝牙开关锁 / 感应触发 / 刷新等，只保留过去 3 天，过期自动清理。
@MainActor
final class OperationHistory: ObservableObject {
    static let shared = OperationHistory()

    enum Category: String, Codable {
        case control = "控车"
        case bluetooth = "蓝牙"
        case proximity = "感应"
        case refresh = "刷新"
        case other = "其他"

        var icon: String {
            switch self {
            case .control: return "car.fill"
            case .bluetooth: return "antenna.radiowaves.left.and.right"
            case .proximity: return "sensor.tag.radiowaves.forward"
            case .refresh: return "arrow.clockwise"
            case .other: return "clock"
            }
        }
    }

    enum Result: String, Codable {
        case success = "成功"
        case failure = "失败"
        case pending = "待确认"
        case info = "已记录"
    }

    struct Entry: Identifiable, Codable, Equatable {
        var id = UUID()
        var date: Date
        var category: Category
        var title: String
        var detail: String
        var result: Result
    }

    @Published private(set) var entries: [Entry] = []

    private static let key = "chery.operationHistory.v1"
    /// 只保留过去 3 天。
    static let retentionDays = 3
    /// 安全上限，防异常刷屏把存储撑爆；正常 3 天内远达不到。
    private static let limit = 1000

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        }
        pruneExpired()
    }

    /// 清理 3 天前的记录；有删除才落盘。启动、记新记录、打开列表页时调用。
    func pruneExpired(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-TimeInterval(Self.retentionDays) * 24 * 60 * 60)
        let kept = entries.filter { $0.date >= cutoff }
        guard kept.count != entries.count else { return }
        entries = kept
        persist()
    }

    func record(_ category: Category, title: String, detail: String = "", result: Result) {
        entries.insert(Entry(date: Date(), category: category, title: title,
                             detail: detail, result: result), at: 0)
        let cutoff = Date().addingTimeInterval(-TimeInterval(Self.retentionDays) * 24 * 60 * 60)
        entries = entries.filter { $0.date >= cutoff }
        if entries.count > Self.limit { entries = Array(entries.prefix(Self.limit)) }
        persist()
    }

    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
