#if !WIDGETS_DISABLED
import AppIntents

struct WidgetVehicleEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "组件车辆"
    static var defaultQuery = WidgetVehicleQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "VIN 尾号 \(String(id.suffix(4)))") }
}
struct WidgetVehicleQuery: EntityStringQuery {
    func suggestedEntities() async throws -> [WidgetVehicleEntity] {
        return try WidgetStore().selectionVehicles().map { WidgetVehicleEntity(id: $0.id, name: $0.name) }
    }
    func entities(for identifiers: [String]) async throws -> [WidgetVehicleEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }
    func entities(matching string: String) async throws -> [WidgetVehicleEntity] {
        try await suggestedEntities().filter { $0.name.localizedCaseInsensitiveContains(string) || $0.id.suffix(4) == string }
    }
}
struct ConfigureVehicleWidget: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "选择组件车辆"
    static var description = IntentDescription("先在 App 登录并刷新车辆列表，再选择组件控制的车辆。")
    @Parameter(title: "车辆") var vehicle: WidgetVehicleEntity?
    @Parameter(title: "显示按钮", default: [.bluetoothUnlock, .bluetoothLock, .lock, .windowClose, .airOn, .findCar]) var buttons: [WidgetCommand]
    @Parameter(title: "按钮布局码（可选，覆盖按钮选择）", default: "") var buttonLayout: String
    @Parameter(title: "车辆贴纸", default: .none) var sticker: WidgetSticker
    @Parameter(title: "自定义 PNG 贴纸码", default: "") var stickerCode: String

}

enum WidgetCommand: String, AppEnum, CaseIterable {
    case refresh, receipt
    case lock, unlock, findCar, engineStart, engineStop, windowClose, windowVent, windowOpen, tailgateOpen, tailgateClose, airOn, airOff
    // 后装蓝牙钥匙盒子（仅共享车况组件；执行走主 App 进程，见 WidgetIntents）
    case bluetoothUnlock, bluetoothLock
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "组件车控"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .refresh: "刷新车况", .receipt: "查询回执", .lock: "锁车", .unlock: "解锁", .findCar: "寻车", .engineStart: "启动", .engineStop: "熄火",
        .windowClose: "关窗", .windowVent: "通风", .windowOpen: "开窗", .tailgateOpen: "开尾门", .tailgateClose: "关尾门", .airOn: "开空调", .airOff: "关空调",
        .bluetoothUnlock: "蓝牙开锁", .bluetoothLock: "蓝牙关锁"]
    var title: String {
        switch self {
        case .refresh: return "刷新"; case .receipt: return "回执"
        case .lock: return "锁车"; case .unlock: return "解锁"; case .findCar: return "寻车"
        case .engineStart: return "启动"; case .engineStop: return "熄火"; case .windowClose: return "关窗"
        case .windowVent: return "通风"; case .windowOpen: return "开窗"; case .tailgateOpen: return "开尾门"
        case .tailgateClose: return "关尾门"; case .airOn: return "开空调"; case .airOff: return "关空调"
        case .bluetoothUnlock: return "蓝牙开锁"; case .bluetoothLock: return "蓝牙关锁"
        }
    }
    var icon: String {
        switch self {
        case .refresh: return "arrow.clockwise"; case .receipt: return "doc.text.magnifyingglass"
        case .lock: return "lock.fill"; case .unlock: return "lock.open.fill"
        case .findCar: return "light.beacon.max.fill"; case .engineStart, .engineStop: return "power"
        case .windowClose: return "arrow.up.to.line"; case .windowOpen: return "arrow.down.to.line"; case .windowVent: return "wind"
        case .tailgateOpen, .tailgateClose: return "car.side"; case .airOn, .airOff: return "fan.fill"
        case .bluetoothUnlock: return "lock.open.fill"; case .bluetoothLock: return "lock.fill"
        }
    }
}

enum WidgetService: String, AppEnum {
    case chery, zhiyun
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "车辆服务"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [.chery: "奇瑞汽车", .zhiyun: "智云互联"]
}
struct ConfigureStandaloneWidget: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "配置独立车控组件"
    static var description = IntentDescription("不依赖 App Group。在 App 账号页复制完整 VIN，粘贴到这里。执行时会校验车辆是否属于当前登录账号。")
    @Parameter(title: "车辆服务", default: .chery) var service: WidgetService
    @Parameter(title: "完整 VIN（17 位）", default: "") var vin: String
    @Parameter(title: "显示名称", default: "我的奇瑞") var name: String
    @Parameter(title: "显示按钮", default: [.lock, .windowClose, .airOn, .findCar]) var buttons: [WidgetCommand]
    @Parameter(title: "按钮布局码（可选，覆盖按钮选择）", default: "") var buttonLayout: String
    @Parameter(title: "车辆贴纸", default: .none) var sticker: WidgetSticker
    @Parameter(title: "自定义 PNG 贴纸码", default: "") var stickerCode: String

}

enum WidgetSticker: String, AppEnum {
    case none, car, suv, custom
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "车辆贴纸"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .none: "不显示", .car: "轿车", .suv: "SUV", .custom: "自定义 PNG"]
}

#endif
