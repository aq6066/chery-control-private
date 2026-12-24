import Combine
import Foundation
import UserNotifications

/// 点击车况提醒通知后的路由：切到「爱车」Tab 并打开首页「状态」分段。
@MainActor
final class VehicleAlertRouter: ObservableObject {
    static let shared = VehicleAlertRouter()
    @Published private(set) var statusRequestCount = 0
    private init() {}
    func openStatus() { statusRequestCount += 1 }
}

/// 车况提醒同步层（借鉴第三方 App 的通知逻辑，自行实现）：
/// 每次车况刷新成功后统一算提醒集，与持久化的已通知集合（按 VIN+类型）
/// 比对，只通知新增问题；问题恢复后从集合移除并撤掉/更新通知中心里的
/// 合并通知；多条问题合并成一条；通知权限只请求一次；前台收到静默
/// （只进通知列表不弹横幅）；点击路由到首页状态页。
/// 与感应关锁未确认、离车守护两类事件通知并存，互不替代。
@MainActor
final class VehicleAlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = VehicleAlertNotifier()

    private let center = UNUserNotificationCenter.current()
    private let notifiedKey = "vehicleAlerts.notifiedByVIN"
    private let permissionRequestedKey = "vehicleAlerts.permissionRequested"
    static let routeValue = "vehicle_status"

    private override init() { super.init() }

    func configure() { center.delegate = self }

    // MARK: - 同步

    func sync(vin: String, vehicleName: String, snapshot: VehicleSnapshot,
              batteryVoltage: Double?, batteryVoltageUpdatedAt: Date?) {
        let evaluation = VehicleAlerts.evaluate(snapshot: snapshot,
                                                batteryVoltage: batteryVoltage,
                                                batteryVoltageUpdatedAt: batteryVoltageUpdatedAt)
        var store = loadStore()
        var notified = Set(store[vin] ?? [])
        let activeKinds = Set(evaluation.active.map { $0.kind.rawValue })
        let newKinds = activeKinds.subtracting(notified)
        let recoveredKinds = Set(evaluation.recovered.map(\.rawValue)).intersection(notified)

        // 已通知集合更新为：仍成立的 + 数据未知暂时保留的；已恢复的移除，
        // 下次再出现会重新通知。
        notified = notified.intersection(activeKinds.union(
            Set(VehicleAlertKind.allCases.map(\.rawValue))
                .subtracting(activeKinds)
                .subtracting(Set(evaluation.recovered.map(\.rawValue)))))
        notified.formUnion(activeKinds)
        if notified.isEmpty { store.removeValue(forKey: vin) } else { store[vin] = Array(notified) }
        saveStore(store)

        let identifier = Self.identifier(vin: vin)
        if evaluation.active.isEmpty {
            if !recoveredKinds.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
                center.removeDeliveredNotifications(withIdentifiers: [identifier])
            }
            return
        }
        // 无新增且无恢复：问题持续存在，不重复通知。
        guard !newKinds.isEmpty || !recoveredKinds.isEmpty else { return }
        Task {
            await post(vin: vin, vehicleName: vehicleName, alerts: evaluation.active,
                       identifier: identifier, playSound: !newKinds.isEmpty)
        }
    }

    /// 登出/会话过期：撤掉全部车况提醒并清空去重记录。
    func clearAll() {
        let identifiers = loadStore().keys.map { Self.identifier(vin: $0) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        UserDefaults.standard.removeObject(forKey: notifiedKey)
    }

    private static func identifier(vin: String) -> String { "vehicle-alert-\(vin)" }

    private func post(vin: String, vehicleName: String, alerts: [VehicleAlert],
                      identifier: String, playSound: Bool) async {
        guard await ensureAuthorization() else { return }
        let content = UNMutableNotificationContent()
        content.title = alerts.count == 1 ? "车辆提醒" : "\(alerts.count) 条车辆提醒"
        content.subtitle = "\(vehicleName) · 尾号 \(vin.suffix(4))"
        content.body = alerts.map(\.detail).joined(separator: "；")
        content.sound = playSound ? .default : nil
        content.threadIdentifier = "vehicle-alert-\(vin.suffix(4))"
        content.userInfo = ["route": Self.routeValue, "vin": vin]
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    /// 权限只请求一次：问过之后无论结果都不再弹授权框。
    private func ensureAuthorization() async -> Bool {
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined,
           !UserDefaults.standard.bool(forKey: permissionRequestedKey) {
            UserDefaults.standard.set(true, forKey: permissionRequestedKey)
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        return [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
    }

    // MARK: - 持久化去重（VIN -> 已通知类型）

    private func loadStore() -> [String: [String]] {
        UserDefaults.standard.dictionary(forKey: notifiedKey) as? [String: [String]] ?? [:]
    }

    private func saveStore(_ store: [String: [String]]) {
        UserDefaults.standard.set(store, forKey: notifiedKey)
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// 前台静默：车况提醒在 App 内已可见，只进通知列表不弹横幅；
    /// 其他通知（小组件结果、感应关锁未确认等）保持横幅。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.content.userInfo["route"] as? String == Self.routeValue {
            completionHandler([.list])
        } else {
            completionHandler([.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.content.userInfo["route"] as? String == Self.routeValue {
            Task { @MainActor in VehicleAlertRouter.shared.openStatus() }
        }
        completionHandler()
    }
}
