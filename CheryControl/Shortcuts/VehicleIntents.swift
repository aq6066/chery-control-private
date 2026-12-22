import AppIntents
import Foundation

struct ShortcutVehicle: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "奇瑞车辆"
    static var defaultQuery = ShortcutVehicleQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "VIN 尾号 \(String(id.suffix(4)))")
    }
    init(_ car: Vehicle) { id = car.controlID; name = car.name }
}
struct ShortcutVehicleQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [ShortcutVehicle] {
        try await AppModel.shared.shortcutVehicles().filter { identifiers.contains($0.controlID) }.map(ShortcutVehicle.init)
    }
    @MainActor func suggestedEntities() async throws -> [ShortcutVehicle] {
        try await AppModel.shared.shortcutVehicles().map(ShortcutVehicle.init)
    }
    @MainActor func entities(matching string: String) async throws -> [ShortcutVehicle] {
        try await AppModel.shared.shortcutVehicles().filter {
            $0.name.localizedCaseInsensitiveContains(string) || $0.shortVIN == string
        }.map(ShortcutVehicle.init)
    }
}

extension VehicleAction: AppEnum {
    public static var typeDisplayRepresentation: TypeDisplayRepresentation { "车控操作" }
    public static var caseDisplayRepresentations: [VehicleAction: DisplayRepresentation] {
        [.lock: "锁车", .unlock: "解锁", .findCar: "鸣笛闪灯", .engineStart: "启动发动机", .engineStop: "熄火",
         .windowClose: "关窗", .windowVent: "车窗通风", .windowOpen: "开窗", .tailgateOpen: "打开尾门",
         .tailgateClose: "关闭尾门", .airOn: "开启空调", .airOff: "关闭空调"]
    }
}

enum ShortcutStateField: String, AppEnum {
    case range, fuel, battery, electricRange, odometer, lock, engine, air, windows, reportTime
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "车况数据项"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .battery: "动力电池百分比", .electricRange: "纯电续航公里数", .range: "续航公里数", .fuel: "油量百分比", .odometer: "总里程公里数", .lock: "锁车状态",
        .engine: "发动机状态", .air: "空调状态", .windows: "车窗状态", .reportTime: "上报时间"]
    func value(in state: VehicleSnapshot) -> String {
        switch self {
        case .battery: return state.batteryPercent
        case .electricRange: return state.electricRangeKm
        case .range: return state.rangeKm
        case .fuel: return state.fuelPercent
        case .odometer: return state.odometerKm
        case .lock: return state.isLocked.map { $0 ? "已锁车" : "未锁车" } ?? "未知"
        case .engine: return state.isEngineRunning.map { $0 ? "运行中" : "已停止" } ?? "未知"
        case .air: return state.isAirOn.map { $0 ? "已开启" : "已关闭" } ?? "未知"
        case .windows: return state.windowState ?? "未知"
        case .reportTime: return state.updatedAt
        }
    }
}

struct GetVehicleStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "查询车辆状态"
    static var description = IntentDescription("读取云端车况快照及上报时间，实际车况请以车辆为准。")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆") var vehicle: ShortcutVehicle
    static var parameterSummary: some ParameterSummary { Summary("查询 \(\.$vehicle) 的车况") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let (car, state) = try await AppModel.shared.shortcutState(id: vehicle.id)
        let text = VehicleShortcutPolicy.summary(state, car: car)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct ReadVehicleValueIntent: AppIntent {
    static var title: LocalizedStringResource = "读取车况数据"
    static var description = IntentDescription("输出一个车况字段，方便后续快捷指令使用；数值不含单位，未知时输出“—”或“未知”。")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆") var vehicle: ShortcutVehicle
    @Parameter(title: "数据项", default: .range) var field: ShortcutStateField
    static var parameterSummary: some ParameterSummary { Summary("读取 \(\.$vehicle) 的 \(\.$field)") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let (car, state) = try await AppModel.shared.shortcutState(id: vehicle.id)
        if car.isPureElectric {
            if field == .range { return .result(value: state.electricRangeKm) }
            if field == .engine { return .result(value: "不适用") }
            if field == .fuel { return .result(value: "—") }
        }
        return .result(value: field.value(in: state))
    }
}

struct ControlVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "控制车辆"
    static var description = IntentDescription("控制所选车辆。提交成功仅表示受理，请用“查询车控回执”确认最终结果。不会自动重发。空调参数仅在开启空调时使用。STSP 不支持设置运行时长。")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆") var vehicle: ShortcutVehicle
    @Parameter(title: "操作", default: .lock) var action: VehicleAction
    @Parameter(title: "空调温度（℃）", default: 24, inclusiveRange: (16, 30)) var temperature: Int
    @Parameter(title: "空调时长（分钟）", default: 10, inclusiveRange: (5, 30)) var minutes: Int
    static var parameterSummary: some ParameterSummary {
        Summary("对 \(\.$vehicle) 执行 \(\.$action)") {
            \.$temperature
            \.$minutes
        }
    }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        if AppModel.shared.confirmAllActions || (vehicle.id.hasPrefix("zhiyun:") && action == .airOff) {
            let warning = vehicle.id.hasPrefix("zhiyun:") && action == .airOff ? "关闭智云空调可能同时关闭发动机。" : ""
            let accepted = try await $action.requestConfirmation(for: action, dialog: "\(warning)确定对 VIN 尾号 \(String(vehicle.id.suffix(4))) 的车辆执行\(action.title)？")
            guard accepted else { throw CancellationError() }
        }
        let text = try await AppModel.shared.shortcutControl(id: vehicle.id, action: action, temperature: temperature, minutes: minutes)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct QueryVehicleReceiptIntent: AppIntent {
    static var title: LocalizedStringResource = "查询车控回执"
    static var description = IntentDescription("只查询本机未确认的原指令，不重新发送车控。没有回执编号的指令请在 App 中处理。")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await AppModel.shared.shortcutReceipt()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct GetVehicleLocationIntent: AppIntent {
    static var title: LocalizedStringResource = "获取车辆位置"
    static var description = IntentDescription("查询 NTSP 车辆最近上报位置，输出 Apple 地图链接。DTSP 暂不支持。")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆") var vehicle: ShortcutVehicle
    static var parameterSummary: some ParameterSummary { Summary("获取 \(\.$vehicle) 的位置") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<URL> & ProvidesDialog {
        let location = try await AppModel.shared.shortcutLocation(id: vehicle.id)
        var url = URLComponents(string: "https://maps.apple.com/")!
        url.queryItems = [URLQueryItem(name: "ll", value: "\(location.latitude),\(location.longitude)"), URLQueryItem(name: "q", value: "车辆最近上报位置")]
        return .result(value: url.url!, dialog: "已取得车辆最近上报的位置，实际位置请以车辆为准。")
    }
}

struct CheryAppShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .teal
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetVehicleStatusIntent(), phrases: ["用\(.applicationName)查询车况", "\(.applicationName)车辆状态"], shortTitle: "查询车况", systemImageName: "car.side.fill")
        AppShortcut(intent: ControlVehicleIntent(), phrases: ["用\(.applicationName)\(\.$action)", "用\(.applicationName)执行\(\.$action)"], shortTitle: "控制车辆", systemImageName: "car.side")
        AppShortcut(intent: QueryVehicleReceiptIntent(), phrases: ["用\(.applicationName)查询车控回执"], shortTitle: "查询回执", systemImageName: "clock.arrow.circlepath")
        AppShortcut(intent: BoxKeyUnlockIntent(), phrases: ["用\(.applicationName)蓝牙开锁"], shortTitle: "蓝牙开锁", systemImageName: "lock.open.fill")
        AppShortcut(intent: BoxKeyLockIntent(), phrases: ["用\(.applicationName)蓝牙关锁"], shortTitle: "蓝牙关锁", systemImageName: "lock.fill")
    }
}
