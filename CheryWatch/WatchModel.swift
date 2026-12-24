import SwiftUI
import WatchConnectivity
import WatchKit
import WidgetKit

struct WatchConfirmation {
    var button: WatchButton
    var request: WatchRequest
    var vehicleName: String
    var suffix: String
    var notice: String
}
@MainActor final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published var state: WatchVehicleState?
    @Published var message = "请在 iPhone 登录并选择车辆"
    @Published var busy = false
    @Published var reachable = false
    @Published var pending: WatchRequest?
    @Published var feedback: WatchFeedback?
    private(set) var isPreview = false
    private var configuration = ""
    private var operation: UUID?
    private var receiptAttempts = 0
    private let defaults = UserDefaults.standard
    override init() {
        super.init()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--watch-preview") {
            isPreview = true; reachable = true
            state = WatchVehicleState(vehicleID: "preview", name: "瑞虎 8 PRO", suffix: "7890", reportTime: "2026-12-03 08:20:00", receivedAt: Date(),
                details: ["已锁车", "空调关闭", "车窗：已关闭", "油量 68%", "续航 520 km", "电量 82%", "左前胎压 240 kPa"],
                buttons: [WatchButton(id: "lock", title: "锁车", icon: "lock.fill"), WatchButton(id: "airOn", title: "开启空调", icon: "fan.fill"), WatchButton(id: "airOff", title: "关闭空调", icon: "fan.fill"), WatchButton(id: "findCar", title: "鸣笛闪灯", icon: "light.beacon.max.fill")], notice: "24℃ · 10分钟", dashboard: WatchDashboard(range: "520", electricRange: "96", fuel: "68", battery: "82", pureElectric: false, locked: true, airOn: false, windows: "已关闭"))
            if ProcessInfo.processInfo.arguments.contains("--watch-preview-six") {
                state?.buttons += [WatchButton(id: "unlock", title: "解锁", icon: "lock.open.fill"), WatchButton(id: "windowClose", title: "关窗", icon: "arrow.up.to.line")]
            }
            if ProcessInfo.processInfo.arguments.contains("--watch-preview-electric") {
                state?.dashboard = WatchDashboard(range: "—", electricRange: "420", fuel: "—", battery: "82", pureElectric: true, locked: nil, airOn: nil, windows: nil)
                state?.details = ["门锁未知", "空调未知", "车窗：未知", "电量 82%", "纯电续航 420 km"]
            }
            if ProcessInfo.processInfo.arguments.contains("--watch-preview-longname") { state?.name = "我的奇瑞风云长名称测试车辆" }
            if ProcessInfo.processInfo.arguments.contains("--watch-preview-empty") { state = nil }
            message = "演示数据 · 不连接车辆"
            if ProcessInfo.processInfo.arguments.contains("--watch-preview-offline") { reachable = false }
            if ProcessInfo.processInfo.arguments.contains("--watch-screen=feedback") {
                let request = WatchRequest(id: UUID(), kind: "command", vehicleID: "preview7890", action: "airOn", createdAt: Date(), configuration: "")
                if ProcessInfo.processInfo.arguments.contains("--watch-preview-pending") {
                    pending = request
                    feedback = WatchFeedback(kind: .pending, message: "车辆结果尚未确认。请查询原回执，勿重复发送。", action: "开启空调", suffix: "7890")
                } else if ProcessInfo.processInfo.arguments.contains("--watch-preview-offline") { showOfflineFeedback() }
                else if ProcessInfo.processInfo.arguments.contains("--watch-preview-failure") {
                    feedback = WatchFeedback(kind: .failure, message: "车辆未满足执行条件。请检查车门和车辆状态。", action: "开启空调", suffix: "7890")
                }
                else { feedback = WatchFeedback(kind: .success, message: "车辆已确认执行。", action: "开启空调", suffix: "7890") }
            }
            return
        }
        #endif
        if let data = defaults.data(forKey: "watch.context"), let reply = try? JSONDecoder().decode(WatchReply.self, from: data) { applyContext(reply) }
        if let data = defaults.data(forKey: "watch.pending") { pending = try? JSONDecoder().decode(WatchRequest.self, from: data) }
        if let pending {
            message = "有未确认操作，请查询原回执，勿重复发送。"
            updateFeedback(.pending, message: message, request: pending)
        }
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }
    private func applyContext(_ reply: WatchReply) {
        state = reply.state
        configuration = reply.state == nil ? "" : reply.message
        if let data = try? JSONEncoder().encode(reply) { defaults.set(data, forKey: "watch.context") }
        // Only the app writes the complication cache. No command data is shared.
        let shared = UserDefaults(suiteName: "group.cn.local.CheryControl.w.watch")
        if let state, let data = try? JSONEncoder().encode(state) { shared?.set(data, forKey: "watch.state") }
        else { shared?.removeObject(forKey: "watch.state") }
        WidgetCenter.shared.reloadAllTimelines()
    }
    func sync(refresh: Bool = false) {
        send(WatchRequest(id: UUID(), kind: refresh ? "refresh" : "sync", vehicleID: state?.vehicleID ?? "", createdAt: Date(), configuration: configuration))
    }
    func proposal(_ button: WatchButton) -> WatchConfirmation? {
        guard let state else { return nil }
        return WatchConfirmation(button: button, request: WatchRequest(id: UUID(), kind: "command", vehicleID: state.vehicleID, action: button.id, createdAt: Date(), configuration: configuration), vehicleName: state.name, suffix: state.suffix, notice: state.notice)
    }
    func command(_ proposal: WatchConfirmation) {
        if let pending {
            updateFeedback(.pending, message: "已有一条未确认指令，请先查询原回执。", request: pending); return
        }
        guard let state,
              proposal.request.permitsCommand(now: Date(), vehicleID: state.vehicleID, configuration: configuration, actions: state.buttons.map(\.id)) else {
            message = "车辆或配置已变化，请重新确认。"
            updateFeedback(.failure, message: message, request: proposal.request); return
        }
        send(proposal.request)
    }
    func receipt() {
        guard var request = pending else { return }
        request.kind = "receipt"; send(request)
    }
    func acknowledge() {
        pending = nil; feedback = nil; if !isPreview { defaults.removeObject(forKey: "watch.pending") }
        message = "请同步车况后再操作。"; sync()
    }
    func showOfflineFeedback() {
        feedback = WatchFeedback(kind: .offline, message: "靠近 iPhone 并打开瑞行车控，再重新连接。", action: "", suffix: "")
    }
    private func updateFeedback(_ kind: WatchFeedbackKind, message: String, request: WatchRequest) {
        let title = ["lock": "锁车", "unlock": "解锁", "airOn": "开启空调", "airOff": "关闭空调", "windowClose": "关窗", "findCar": "鸣笛寻车"][request.action ?? ""] ?? "控车操作"
        feedback = WatchFeedback(kind: kind, message: message, action: title, suffix: String(request.vehicleID.suffix(4)))
    }
    private func send(_ request: WatchRequest) {
        guard !busy else { return }
        #if DEBUG
        if isPreview { simulate(request); return }
        #endif
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            reachable = false; message = "iPhone 当前不可达，请打开手机 App 后重试。"
            if let pending { updateFeedback(.pending, message: "手机连接已断开，原操作结果未知。请连接后查询原回执。", request: pending) }
            else if request.kind == "command" || feedback?.kind == .offline { showOfflineFeedback() }
            WKInterfaceDevice.current().play(.failure); return
        }
        if request.kind == "command" {
            pending = request
            receiptAttempts = 0
            defaults.set(try? JSONEncoder().encode(request), forKey: "watch.pending")
        }
        busy = true; message = request.kind == "command" ? "正在发送…" : "正在连接手机…"
        if request.kind == "command" { updateFeedback(.sending, message: "正在通过 iPhone 发送，请稍候。", request: request) }
        if request.kind == "receipt" { updateFeedback(.pending, message: "正在查询原指令回执…", request: request) }
        let token = UUID(); operation = token
        // A communication timeout is not a vehicle failure. Keep the original ID.
        Task { try? await Task.sleep(for: .seconds(25)); if self.operation == token { self.finishError(token) } }
        WCSession.default.sendMessage(WatchWire.pack(request), replyHandler: { dictionary in
            let reply = WatchWire.unpack(WatchReply.self, dictionary)
            Task { @MainActor in
                guard self.operation == token else { return }
                self.operation = nil; self.busy = false
                guard let reply else {
                    self.message = "回复无法识别，请在手机查询结果。"
                    if let pending = self.pending { self.updateFeedback(.pending, message: self.message, request: pending) }
                    return
                }
                if reply.status == "ready" {
                    self.applyContext(reply); self.message = reply.state == nil ? reply.message : "已同步，车况以云端上报时间为准。"
                    if self.feedback?.kind == .offline {
                        self.feedback = WatchFeedback(kind: reply.state == nil ? .setup : .connected, message: reply.state == nil ? reply.message : "已连接 iPhone，可以返回控车。", action: "", suffix: "")
                    }
                }
                else {
                    self.message = reply.message
                    if ["command", "receipt"].contains(request.kind) {
                        self.updateFeedback(reply.status == "success" ? .success : reply.status == "failure" ? .failure : .pending, message: reply.message, request: request)
                    }
                    if ["success", "failure"].contains(reply.status), ["command", "receipt"].contains(request.kind) {
                        self.pending = nil; self.defaults.removeObject(forKey: "watch.pending")
                    }
                }
                WKInterfaceDevice.current().play(reply.status == "success" ? .success : reply.status == "failure" ? .failure : .click)
                if reply.status == "pending", ["command", "receipt"].contains(request.kind), self.pending?.id == request.id, self.receiptAttempts < 3 {
                    self.receiptAttempts += 1
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        if self.pending?.id == request.id, !self.busy { self.receipt() }
                    }
                }
            }
        }, errorHandler: { _ in Task { @MainActor in self.finishError(token) } })
    }
    private func finishError(_ token: UUID) {
        guard operation == token else { return }
        operation = nil; busy = false
        message = pending == nil ? "连接未完成，请稍后同步。" : "通信未完成，执行结果待确认。请查询原回执，勿重复发送。"
        if let pending { updateFeedback(.pending, message: message, request: pending) }
        WKInterfaceDevice.current().play(.failure)
    }
    #if DEBUG
    // Local interaction previews never activate WCSession, write a command journal, or reach a car.
    private func simulate(_ request: WatchRequest) {
        guard reachable else { showOfflineFeedback(); return }
        if request.kind == "sync" || request.kind == "refresh" {
            message = "演示数据 · 不连接车辆"; return
        }
        busy = true
        pending = request
        updateFeedback(request.kind == "command" ? .sending : .pending, message: "演示流程，不发送真实指令。", request: request)
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            busy = false
            if ProcessInfo.processInfo.arguments.contains("--watch-preview-pending") {
                updateFeedback(.pending, message: "车辆结果尚未确认。请查询原回执，勿重复发送。", request: request)
            } else if ProcessInfo.processInfo.arguments.contains("--watch-preview-failure") {
                pending = nil
                updateFeedback(.failure, message: "车辆未满足执行条件。请检查车门和车辆状态。", request: request)
            } else {
                pending = nil
                updateFeedback(.success, message: "车辆已确认执行。", request: request)
            }
        }
    }
    #endif
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = WatchWire.unpack(WatchReply.self, session.receivedApplicationContext)
        let connected = session.isReachable
        Task { @MainActor in self.reachable = connected; if let context { self.applyContext(context) }; self.sync() }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let connected = session.isReachable
        Task { @MainActor in self.reachable = connected }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let reply = WatchWire.unpack(WatchReply.self, applicationContext) else { return }
        Task { @MainActor in self.applyContext(reply) }
    }
}
