import Foundation

/// 首页控车按钮目录：长按首页按钮进入编辑模式后可增删、拖动排序，
/// 选择与顺序持久化到 UserDefaults，重启保留。
public enum HomeControlButton: String, CaseIterable, Identifiable, Sendable {
    case remoteLockToggle
    case remoteEngineToggle
    case bluetoothUnlock
    case bluetoothLock
    case climate
    case windowVent
    case windowClose
    case windowOpen
    case findCar
    case tailgateOpen
    case tailgateClose
    case airOn
    case airOff
    case location

    public var id: String { rawValue }

    /// 编辑列表与添加菜单里的固定名称（首页卡片上锁/发动机为状态切换文案）。
    public var title: String {
        switch self {
        case .remoteLockToggle: return "远程上锁/解锁"
        case .remoteEngineToggle: return "远程启动/熄火"
        case .bluetoothUnlock: return "蓝牙开锁"
        case .bluetoothLock: return "蓝牙关锁"
        case .climate: return "空调调温"
        case .windowVent: return "车窗通风"
        case .windowClose: return "一键关窗"
        case .windowOpen: return "一键开窗"
        case .findCar: return "闪灯鸣笛"
        case .tailgateOpen: return "远程打开尾门"
        case .tailgateClose: return "远程关闭尾门"
        case .airOn: return "开启空调"
        case .airOff: return "关闭空调"
        case .location: return "车辆位置"
        }
    }

    public var icon: String {
        switch self {
        case .remoteLockToggle: return "lock.fill"
        case .remoteEngineToggle: return "power"
        case .bluetoothUnlock: return "lock.open.fill"
        case .bluetoothLock: return "lock.fill"
        case .climate: return "thermometer.snowflake"
        case .windowVent: return "wind"
        case .windowClose: return "arrow.up.to.line"
        case .windowOpen: return "arrow.down.to.line"
        case .findCar: return "speaker.wave.3.fill"
        case .tailgateOpen, .tailgateClose: return "car.rear"
        case .airOn, .airOff: return "fan.fill"
        case .location: return "location.fill"
        }
    }

    /// 对应的远程动作（用于渠道兼容判定）；蓝牙/空调调温/位置无远程动作返回 nil。
    public var vehicleAction: VehicleAction? {
        switch self {
        case .remoteLockToggle: return .lock
        case .remoteEngineToggle: return .engineStart
        case .windowVent: return .windowVent
        case .windowClose: return .windowClose
        case .windowOpen: return .windowOpen
        case .findCar: return .findCar
        case .tailgateOpen: return .tailgateOpen
        case .tailgateClose: return .tailgateClose
        case .airOn: return .airOn
        case .airOff: return .airOff
        case .bluetoothUnlock, .bluetoothLock, .climate, .location: return nil
        }
    }

    /// 蓝牙按钮不随远程忙碌禁用（与原首页一致）。
    public var isBluetooth: Bool { self == .bluetoothUnlock || self == .bluetoothLock }

    /// 未编辑过时的默认排布（与原首页一致：前四个大卡，其余网格）。
    public static let defaultButtons: [HomeControlButton] = [
        .remoteLockToggle, .remoteEngineToggle, .bluetoothUnlock, .bluetoothLock,
        .climate, .windowVent, .windowClose, .findCar, .tailgateOpen, .location,
    ]
}

public enum HomeControlButtonStore {
    public static let defaultsKey = "home.controlButtons.v1"

    /// 读取已保存的按钮顺序；从未保存过返回默认排布。
    /// 未知 rawValue（旧版本残留）丢弃，重复项去重；保存为空数组表示用户删光了，照样尊重。
    public static func load(defaults: UserDefaults = .standard) -> [HomeControlButton] {
        guard let raw = defaults.array(forKey: defaultsKey) as? [String] else {
            return HomeControlButton.defaultButtons
        }
        return sanitize(raw.compactMap(HomeControlButton.init(rawValue:)))
    }

    public static func save(_ buttons: [HomeControlButton], defaults: UserDefaults = .standard) {
        defaults.set(sanitize(buttons).map(\.rawValue), forKey: defaultsKey)
    }

    public static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    static func sanitize(_ buttons: [HomeControlButton]) -> [HomeControlButton] {
        var seen = Set<HomeControlButton>()
        return buttons.filter { seen.insert($0).inserted }
    }
}
