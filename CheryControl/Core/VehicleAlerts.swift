import Foundation

/// 车况提醒判定（借鉴第三方 App 的「刷新后统一提醒集」思路，自行实现）。
/// 只做纯判定：输入一次刷新后的快照，输出当前成立的提醒与可确认已恢复的
/// 类型；通知投递、去重持久化在 UI 层 VehicleAlertNotifier。
public enum VehicleAlertKind: String, CaseIterable, Sendable {
    case unlocked
    case engineRunning
    case windowsOpen
    case doorsOpen
    case trunkOpen
    case tyreLow
    case batteryLow
}

public struct VehicleAlert: Equatable, Sendable {
    public let kind: VehicleAlertKind
    public let detail: String
    public init(kind: VehicleAlertKind, detail: String) {
        self.kind = kind
        self.detail = detail
    }
}

public struct VehicleAlertEvaluation: Equatable, Sendable {
    /// 当前成立的提醒（按固定顺序）。
    public let active: [VehicleAlert]
    /// 本次数据能确认已恢复的类型；数据未知（未上报）的类型不在内，
    /// 调用方应保留其已通知状态，避免未知被误判为恢复后反复通知。
    public let recovered: Set<VehicleAlertKind>
}

public enum VehicleAlerts {
    /// 胎压低于此值（kPa）视为低压；云端 warning 标记同样触发。
    public static let tyreLowThresholdKPa = 200.0
    /// 电瓶电压低于此值（V，熄火静置口径）视为低压。
    public static let batteryLowThresholdV = 12.0
    /// 电压读数超过此年龄不再参与判定（盒子断开后的旧值不误报）。
    public static let batteryVoltageMaxAge: TimeInterval = 30 * 60

    public static func evaluate(snapshot: VehicleSnapshot,
                                batteryVoltage: Double?,
                                batteryVoltageUpdatedAt: Date?,
                                now: Date = Date()) -> VehicleAlertEvaluation {
        var active: [VehicleAlert] = []
        var recovered: Set<VehicleAlertKind> = []

        switch snapshot.isLocked {
        case false: active.append(.init(kind: .unlocked, detail: "车门未锁"))
        case true: recovered.insert(.unlocked)
        case nil: break
        }

        switch snapshot.isEngineRunning {
        case true: active.append(.init(kind: .engineRunning, detail: "发动机未熄火"))
        case false: recovered.insert(.engineRunning)
        case nil: break
        }

        let closure = VehicleClosureStatus(snapshot: snapshot)
        for (kind, closureKind) in [
            (VehicleAlertKind.windowsOpen, VehicleClosureReading.Kind.window),
            (.doorsOpen, .door),
            (.trunkOpen, .trunk),
        ] {
            let readings = closure.readings.filter { $0.kind == closureKind }
            let unclosed = readings.filter { $0.state == .notClosed }
            if !unclosed.isEmpty {
                let names = unclosed.map(\.title).joined(separator: "、")
                active.append(.init(kind: kind, detail: "\(names)未关"))
            } else if !readings.isEmpty, readings.allSatisfy({ $0.state == .closed }) {
                recovered.insert(kind)
            }
        }

        let lowTyres = snapshot.tyres.filter {
            $0.warning == true || ($0.pressureKPa.map { $0 < tyreLowThresholdKPa } ?? false)
        }
        if !lowTyres.isEmpty {
            let detail = lowTyres.map { tyre in
                tyre.pressureKPa.map { "\(tyre.title) \(String(format: "%.1f", $0 / 100)) bar" }
                    ?? "\(tyre.title)胎压异常"
            }.joined(separator: "、")
            active.append(.init(kind: .tyreLow, detail: "胎压低：\(detail)"))
        } else if snapshot.tyres.contains(where: { $0.pressureKPa != nil }) {
            recovered.insert(.tyreLow)
        }

        if let batteryVoltage, let batteryVoltageUpdatedAt,
           now.timeIntervalSince(batteryVoltageUpdatedAt) <= batteryVoltageMaxAge,
           snapshot.isEngineRunning != true {
            if batteryVoltage < batteryLowThresholdV {
                active.append(.init(kind: .batteryLow,
                                    detail: String(format: "电瓶电压低：%.1f V", batteryVoltage)))
            } else {
                recovered.insert(.batteryLow)
            }
        }

        return VehicleAlertEvaluation(active: active, recovered: recovered)
    }
}
