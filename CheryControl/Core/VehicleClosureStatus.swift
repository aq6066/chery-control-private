import Foundation
import CheryVehicleSDK

public struct VehicleClosureReading: Equatable, Sendable, Identifiable {
    public enum State: String, Sendable { case closed, notClosed, unknown }
    public enum Kind: String, Sendable { case window, door, trunk }
    public let id: String
    public let title: String
    public let kind: Kind
    public let state: State
    public var label: String {
        switch state { case .closed: return "已关闭"; case .notClosed: return "未关闭"; case .unknown: return "状态待确认" }
    }
    static func textState(_ value: JSON, cheryContact: Bool) -> State? {
        switch value {
        case .bool(let open): return open ? .notClosed : .closed
        case .null: return nil
        default: break
        }
        let raw = value.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw.isEmpty { return nil }
        // Chery door contact fields are distinct from window telemetry (1/2),
        // doorLock, trunkLock, and liftgateOperateState. Never decode command state here.
        if cheryContact {
            if raw == "0" { return .closed }
            if raw == "1" { return .notClosed }
        }
        switch raw {
        case "closed", "close", "已关闭", "关闭": return .closed
        case "open", "opened", "未关闭", "已打开", "打开", "ajar": return .notClosed
        default: return .unknown
        }
    }
    public static func from(_ json: JSON, chery: Bool = true) -> [Self] {
        var readings = VehicleWindowReading.Position.allCases.map { position -> Self in
            let state: State
            if chery {
                let raw = json[position.rawValue + "WindowState"].text
                switch VehicleWindowReading.parse(raw) {
                case .closed: state = .closed
                case .notClosed, .open, .vent: state = .notClosed
                case .unknown: state = .unknown
                }
            } else {
                let value = json[position.rawValue + "WindowState"]
                state = value.text == "2" ? .closed : (textState(value, cheryContact: false) ?? .unknown)
            }
            return Self(id: position.rawValue + "Window", title: position.title + "车窗", kind: .window, state: state)
        }
        // The aggregate field is only a fallback when no per-window field was returned.
        if chery && VehicleWindowReading.readings(json).isEmpty {
            let raw = json["windowStatus"].text
            let combined: State = raw == "0" ? .closed : ["1", "2"].contains(raw) ? .notClosed : .unknown
            readings = readings.map { Self(id: $0.id, title: $0.title, kind: .window, state: combined) }
        }
        for position in VehicleWindowReading.Position.allCases {
            readings.append(Self(id: position.rawValue + "Door", title: position.title + "车门", kind: .door,
                                 state: !chery && json[position.rawValue + "Door"].text == "0" ? .closed : (textState(json[position.rawValue + "Door"], cheryContact: chery) ?? .unknown)))
        }
        let trunk: State? = !chery && json["trunkDoor"].text == "0" ? .closed : textState(json["trunkDoor"], cheryContact: chery)
        // Other manufacturers' liftgateState numeric enumerations are not verified;
        // unambiguous textual feedback can be used, but 0xFF/255/missing stays unknown.
        let liftgate = textState(json["liftgateState"], cheryContact: false)
        let explicit = [trunk, liftgate].compactMap { $0 }.filter { $0 != .unknown }
        let state = Set(explicit.map(\.rawValue)).count > 1 ? State.unknown : (explicit.first ?? .unknown)
        readings.append(Self(id: "trunk", title: "尾箱", kind: .trunk, state: state))
        return readings
    }
}

public struct VehicleClosureStatus: Equatable, Sendable {
    public let readings: [VehicleClosureReading]
    public var hasUnclosed: Bool { readings.contains { $0.state == .notClosed } }
    /// 未关的具体部位，如「左前车门、尾箱未关」
    public var unclosedDetail: String {
        let names = readings.filter { $0.state == .notClosed }.map(\.title)
        return names.isEmpty ? "" : names.joined(separator: "、") + "未关"
    }
    public var hasUnknown: Bool { readings.isEmpty || readings.contains { $0.state == .unknown } }
    public var title: String {
        let kinds = Set(readings.filter { $0.state == .notClosed }.map { $0.kind.rawValue })
        if kinds == [VehicleClosureReading.Kind.window.rawValue] { return "车窗未关" }
        if kinds == [VehicleClosureReading.Kind.trunk.rawValue] { return "尾箱未关" }
        if kinds == [VehicleClosureReading.Kind.door.rawValue] { return "车门未关" }
        if !kinds.isEmpty { return "门窗未关" }
        let unknownKinds = Set(readings.filter { $0.state == .unknown }.map { $0.kind.rawValue })
        if unknownKinds == [VehicleClosureReading.Kind.window.rawValue] { return "车窗状态待确认" }
        if unknownKinds == [VehicleClosureReading.Kind.door.rawValue] { return "车门状态待确认" }
        if unknownKinds == [VehicleClosureReading.Kind.trunk.rawValue] { return "尾箱状态待确认" }
        return hasUnknown ? "门窗状态待确认" : "门窗已关"
    }
    public init(snapshot: VehicleSnapshot) {
        if !snapshot.closureReadings.isEmpty { readings = snapshot.closureReadings; return }
        let windows = snapshot.windowState
        let state: VehicleClosureReading.State = windows == "已关闭" ? .closed : ["已打开", "未关闭", "部分开启", "通风中"].contains(windows ?? "") ? .notClosed : .unknown
        readings = [
            .init(id: "windows", title: "车窗", kind: .window, state: state),
            .init(id: "doors", title: "车门", kind: .door, state: .unknown),
            .init(id: "trunk", title: "尾箱", kind: .trunk, state: .unknown)
        ]
    }
}
