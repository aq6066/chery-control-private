#if !WIDGETS_DISABLED
import AppIntents

// No WidgetConfigurationIntent here on purpose: both widgets use
// StaticConfiguration (see CheryVehicleWidget.swift). Under LCSign's
// fixed-identifier profile the configuration intent never resolved and
// the widgets stayed on the system placeholder skeleton. Vehicle,
// buttons and sticker are chosen in the app instead and shared through
// WidgetDisplaySettings in the App Group cache. WidgetCommand stays an
// AppEnum because the interactive Button(intent:) actions take it as a
// parameter.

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
    /// Parse a stored raw-value list, dropping unknown/duplicate entries.
    static func list(from rawValues: [String]?) -> [WidgetCommand]? {
        guard let rawValues else { return nil }
        var seen = Set<String>()
        return rawValues.compactMap { raw in
            guard seen.insert(raw).inserted else { return nil }
            return WidgetCommand(rawValue: raw)
        }
    }
}

enum WidgetService: String, CaseIterable {
    case chery, zhiyun
    var title: String { self == .chery ? "奇瑞汽车" : "智云互联" }
}

enum WidgetSticker: String, CaseIterable {
    case none, car, suv, custom
    var title: String {
        switch self {
        case .none: return "不显示"; case .car: return "轿车"
        case .suv: return "SUV"; case .custom: return "自定义 PNG"
        }
    }
}

#endif
