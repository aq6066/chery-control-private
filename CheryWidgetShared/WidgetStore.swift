import Foundation
import Darwin

struct WidgetVehicleRecord: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var platform: String
    var range = "—"
    var fuel = "—"
    var locked: Bool?
    // Engine state from the app snapshot; optional so old caches decode.
    var engineRunning: Bool?
    // Specific unclosed parts from the app snapshot, e.g. "左前车窗、尾箱未关".
    // Optional so caches written before these fields existed still decode.
    var unclosedDetail: String?
    // True when some door/window/trunk state was not reported; the widget
    // must not claim everything is closed in that case.
    var closureUnknown: Bool?
    // 12V battery voltage from the aftermarket box (bytes[14]/10),
    // synced by the app for the lock-screen widget. Optional for old caches.
    var batteryVoltage: Double?
    var batteryVoltageUpdatedAt: Date?
    var reportTime = "等待刷新"
    var refreshedAt: Date?
    var message = ""
    var shortVIN: String { String(id.suffix(4)) }
}
/// Widget display settings, edited in the app (我的 → 桌面小组件) and read
/// by the static widgets from the shared cache. StaticConfiguration has no
/// long-press configuration intent, which is what broke under LCSign's
/// fixed-identifier profile (AppIntentConfiguration never delivered a
/// timeline); interactive buttons still work via Button(intent:).
/// All fields optional so caches written before settings existed decode.
/// Raw strings only: this file also builds in the macOS test target where
/// the AppEnum types (WidgetCommand/WidgetSticker) are excluded.
struct WidgetDisplaySettings: Codable, Equatable, Sendable {
    /// nil = follow the app's currently selected vehicle.
    var vehicleID: String?
    /// nil = default button set; empty = no buttons.
    var buttons: [String]?
    var sticker: String?
    var stickerCode: String?
    var standaloneVIN: String?
    var standaloneName: String?
    var standaloneService: String?
    var standaloneButtons: [String]?
    var standaloneSticker: String?
    var standaloneStickerCode: String?
    // Appearance, edited in-app (reference-style settings page) and read
    // by both static widgets. Raw strings / optionals for old caches.
    var theme: String?            // system | light | dark
    var layout: String?           // garage | minimal | cockpit
    var backgroundOpacity: Double? // 0.3...1
    var showUpdateTime: Bool?
    var showRefreshButton: Bool?
    var showDivider: Bool?
    var density: String?          // compact | standard | roomy
    var themeStyle: String { ["light", "dark"].contains(theme ?? "") ? theme! : "system" }
    var layoutStyle: String { ["minimal", "cockpit"].contains(layout ?? "") ? layout! : "garage" }
    var densityStyle: String { ["compact", "roomy"].contains(density ?? "") ? density! : "standard" }
    var opacityValue: Double { min(max(backgroundOpacity ?? 1, 0.3), 1) }
    var showsUpdateTime: Bool { showUpdateTime ?? true }
    var showsRefreshButton: Bool { showRefreshButton ?? true }
    var showsDivider: Bool { showDivider ?? true }
    /// Restore appearance + action slots; keep vehicle choice and the
    /// standalone VIN/name so resetting looks never unbinds a vehicle.
    mutating func resetAppearance() {
        theme = nil; layout = nil; backgroundOpacity = nil
        showUpdateTime = nil; showRefreshButton = nil; showDivider = nil
        density = nil; buttons = nil; standaloneButtons = nil
        sticker = nil; stickerCode = nil
        standaloneSticker = nil; standaloneStickerCode = nil
    }
    static let defaultButtons = ["bluetoothUnlock", "bluetoothLock", "lock", "windowClose", "airOn", "findCar"]
    static let defaultStandaloneButtons = ["lock", "windowClose", "airOn", "findCar"]
}
struct WidgetCache: Codable, Equatable, Sendable {
    var vehicles: [WidgetVehicleRecord] = []
    var loggedIn = false
    var message = "请先打开 App 登录"
    /// App's currently selected vehicle; the shared widget follows it
    /// unless settings.vehicleID pins another vehicle.
    var currentVehicleID: String?
    /// Last time the app published vehicle state (容器与同步 status).
    var lastSyncedAt: Date?
    var settings: WidgetDisplaySettings?
    var displaySettings: WidgetDisplaySettings { settings ?? WidgetDisplaySettings() }
    func vehicle(id: String?) -> WidgetVehicleRecord? {
        guard loggedIn, let id else { return nil }
        return vehicles.first { $0.id == id }
    }
    /// Shared-widget vehicle: pinned choice, else current, else first.
    func sharedVehicle() -> WidgetVehicleRecord? {
        guard loggedIn else { return nil }
        if let pinned = vehicle(id: displaySettings.vehicleID) { return pinned }
        if let current = vehicle(id: currentVehicleID) { return current }
        return vehicles.first
    }
}

/// No credentials are stored here. Atomic snapshots are shared via App Group.
struct WidgetStore: Sendable {
    static let kind = "CheryVehicleWidget"
    static let standaloneKind = "CheryStandaloneVehicleWidget"
    static let lockScreenKind = "CheryLockScreenWidget"
    let directory: URL?
    init(directory: URL? = nil) {
        #if os(iOS)
        // Runtime-resolved from both embedded provisioning profiles so any
        // signing certificate that grants a common App Group works.
        self.directory = directory ?? AppGroupResolver.sharedContainerURL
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
    // Home-page custom vehicle photo, shared so the widget shows the same
    // car as Studio3DCarView instead of the default studio image. Keyed by
    // VIN (the photo store's key); widget record ids may carry a platform
    // prefix ("zhiyun:<VIN>"), stripped here.
    static func vin(fromVehicleID id: String) -> String {
        String(id.split(separator: ":").last ?? "")
    }
    private func carImageURL(vin: String) -> URL? {
        let safe = vin.filter { $0.isLetter || $0.isNumber }
        guard !safe.isEmpty, let directory else { return nil }
        return directory.appendingPathComponent("widget-car-\(safe).png")
    }
    func carImageData(vin: String) -> Data? {
        guard let url = carImageURL(vin: vin) else { return nil }
        return try? Data(contentsOf: url)
    }
    func writeCarImage(_ data: Data?, vin: String) {
        guard let url = carImageURL(vin: vin) else { return }
        if let data {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
    /// How many shared car thumbnails are cached (容器与同步 status).
    func cachedCarImageCount(vins: [String]) -> Int {
        vins.filter { carImageData(vin: $0) != nil }.count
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
