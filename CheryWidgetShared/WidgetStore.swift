import Foundation
import Darwin

struct WidgetVehicleRecord: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var platform: String
    var range = "—"
    var fuel = "—"
    var locked: Bool?
    var reportTime = "等待刷新"
    var refreshedAt: Date?
    var message = ""
    var shortVIN: String { String(id.suffix(4)) }
}
struct WidgetCache: Codable, Equatable, Sendable {
    var vehicles: [WidgetVehicleRecord] = []
    var loggedIn = false
    var message = "请先打开 App 登录"
    func vehicle(id: String?) -> WidgetVehicleRecord? {
        guard loggedIn, let id else { return nil }
        return vehicles.first { $0.id == id }
    }
}

/// No credentials are stored here. Atomic snapshots are shared via App Group.
struct WidgetStore: Sendable {
    static let kind = "CheryVehicleWidget"
    let directory: URL?
    init(directory: URL? = nil) {
        #if os(iOS)
        let group = Bundle.main.object(forInfoDictionaryKey: "CheryWidgetAppGroup") as? String ?? "group.f6ec5d42554c0b3a.1"
        self.directory = directory ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        #else
        self.directory = directory
        #endif
    }
    var available: Bool {
        guard let directory else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let probe = directory.appendingPathComponent("probe-" + UUID().uuidString)
            try Data().write(to: probe, options: .atomic)
            try FileManager.default.removeItem(at: probe)
            return true
        } catch { return false }
    }
    func selectionVehicles() throws -> [WidgetVehicleRecord] {
        guard let directory else { throw WidgetStoreError("组件共享容器不可用，请检查主 App 和组件的 App Group 签名。") }
        let file = directory.appendingPathComponent("widget-cache.json")
        let cache: WidgetCache
        do { cache = try JSONDecoder().decode(WidgetCache.self, from: Data(contentsOf: file)) }
        catch { throw WidgetStoreError("组件无法读取车辆，请在 App 设置 → 桌面小组件中重新同步；仍失败时检查两者的 App Group 是否一致。") }
        guard cache.loggedIn else { throw WidgetStoreError("请先在 App 登录，再到设置 → 桌面小组件同步车辆。") }
        guard !cache.vehicles.isEmpty else { throw WidgetStoreError("尚无可用的组件车辆，请在 App 刷新车辆列表并检查车辆平台是否支持。") }
        return cache.vehicles
    }
    func load() -> WidgetCache {
        guard let directory else { return WidgetCache(message: "共享容器不可用，请检查 App Group 签名") }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("widget-cache.json")),
              let cache = try? JSONDecoder().decode(WidgetCache.self, from: data) else { return WidgetCache() }
        return cache
    }
    @discardableResult func update(_ edit: (inout WidgetCache) -> Void) -> Bool {
        guard let directory else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fd = open(directory.appendingPathComponent("widget-cache.lock").path, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            guard flock(fd, LOCK_EX) == 0 else { return false }
            defer { flock(fd, LOCK_UN) }
            var cache = load(); edit(&cache)
            let file = directory.appendingPathComponent("widget-cache.json")
            try JSONEncoder().encode(cache).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #if os(iOS)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
            #endif
            var url = directory; var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return true
        } catch { return false }
    }
    func setMessage(_ message: String, vehicleID: String) {
        update { cache in
            if let index = cache.vehicles.firstIndex(where: { $0.id == vehicleID }) { cache.vehicles[index].message = String(message.prefix(240)) }
            else { cache.message = String(message.prefix(240)) }
        }
    }
}

struct WidgetStoreError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Standalone widget configuration holds only a VIN and a local display label.
/// Authentication and account membership are always checked by the app process.
enum StandaloneWidgetConfiguration {
    static func vehicle(vin: String, name: String, provider: String = "chery") -> WidgetVehicleRecord? {
        let id = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard id.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else { return nil }
        guard ["chery", "zhiyun"].contains(provider) else { return nil }
        let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        return WidgetVehicleRecord(id: provider == "zhiyun" ? "zhiyun:" + id : id, name: label.isEmpty ? "我的奇瑞" : label, platform: provider == "zhiyun" ? "zhiyun" : "", reportTime: "未共享车况", message: "独立控制 · VIN 尾号 \(id.suffix(4))")
    }
}
