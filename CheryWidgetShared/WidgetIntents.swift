#if !WIDGETS_DISABLED
import Foundation
import AppIntents
import WidgetKit

// ForegroundContinuableIntent executes in the containing app process in the
// background; the widget extension never reads or copies authentication tokens.
struct WidgetControlIntent: AppIntent {
    static var title: LocalizedStringResource = "组件控制车辆"
    static var openAppWhenRun = false
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆标识") var vehicleID: String
    @Parameter(title: "操作") var command: WidgetCommand
    init() {}
    init(vehicleID: String, command: WidgetCommand) { self.vehicleID = vehicleID; self.command = command }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        var feedback = ""
        #if WIDGET_EXTENSION
        try requireAppProcess()
        #else
        let store = WidgetStore()
        // 蓝牙盒子命令不走云端 VehicleAction：本 Intent 在主 App 进程执行
        // （ForegroundContinuableIntent，扩展侧 perform 只抛错），直接调
        // 蓝牙服务等连接后发帧；认证由上面的 authenticationPolicy 保证。
        if command == .bluetoothUnlock || command == .bluetoothLock {
            feedback = await performBoxKeyCommand(command == .bluetoothUnlock ? .unlock : .lock, reason: .widget)
            store.setMessage(feedback, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: command.title, message: feedback, vin: vehicleID)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
            return .result(dialog: IntentDialog(stringLiteral: feedback))
        }
        guard let action = VehicleAction(rawValue: command.rawValue) else { throw WidgetExecutionError() }
        do {
            if AppModel.shared.confirmAllActions || command == .tailgateOpen || (vehicleID.hasPrefix("zhiyun:") && command == .airOff) {  // 远程开尾门必确认防误触
                let warning = vehicleID.hasPrefix("zhiyun:") && command == .airOff ? "关闭智云空调可能同时关闭发动机。" : ""
                let dialog: IntentDialog = "\(warning)确定对 VIN 尾号 \(String(vehicleID.suffix(4))) 的车辆执行\(command.title)？"
                if #available(iOS 18.0, *) { try await requestConfirmation(dialog: dialog) }
                else { try await requestConfirmation(result: .result(dialog: dialog)) }
            }
            store.setMessage("正在提交\(command.title)…", vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: "正在处理" + command.title, message: "正在核对账号及车辆并提交请求，尚未确认受理或执行结果，请勿重复点击。", vin: vehicleID)
            let message = try await AppModel.shared.shortcutControl(id: vehicleID, action: action, temperature: AppModel.shared.airTemperature, minutes: AppModel.shared.airMinutes)
            feedback = message
            store.setMessage(message, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: command.title + "已受理 · 等待回执", message: message, vin: vehicleID)
            // Only query the original ticket. Never submit or replay a control here.
            do { feedback = try await AppModel.shared.shortcutReceipt(expectedVIN: vehicleID, wait: true) }
            catch {
                let detail = ErrorFormatter.message(for: error)
                feedback = AppModel.shared.pendingTicket == nil ? detail : "原指令结果仍待确认，勿重复发送。" + detail
            }
            store.setMessage(feedback, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: command.title + "回执", message: feedback, vin: vehicleID)
        } catch {
            let detail = ErrorFormatter.message(for: error)
            store.setMessage(detail, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: command.title + "提示", message: detail, vin: vehicleID)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
            throw error
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
        #endif
        return .result(dialog: IntentDialog(stringLiteral: feedback))
    }
}
struct WidgetRefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新组件车况"
    static var openAppWhenRun = false
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆标识") var vehicleID: String
    init() {}
    init(vehicleID: String) { self.vehicleID = vehicleID }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        var feedback = ""
        #if WIDGET_EXTENSION
        try requireAppProcess()
        #else
        do {
            let (car, state) = try await AppModel.shared.shortcutState(id: vehicleID)
            feedback = VehicleShortcutPolicy.summary(state, car: car)
            WidgetStore().setMessage("已读取云端快照，请留意上报时间", vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: "组件车况查询结果", message: feedback, vin: vehicleID)
        } catch {
            let detail = ErrorFormatter.message(for: error)
            WidgetStore().setMessage(detail, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: "组件查询提示", message: detail, vin: vehicleID)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
            throw error
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
        #endif
        return .result(dialog: IntentDialog(stringLiteral: feedback))
    }
}
struct WidgetReceiptIntent: AppIntent {
    static var title: LocalizedStringResource = "查询组件车控回执"
    static var openAppWhenRun = false
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "车辆标识") var vehicleID: String
    init() {}
    init(vehicleID: String) { self.vehicleID = vehicleID }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        var feedback = ""
        #if WIDGET_EXTENSION
        try requireAppProcess()
        #else
        do {
            let message = try await AppModel.shared.shortcutReceipt(expectedVIN: vehicleID)
            feedback = message
            WidgetStore().setMessage(message, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: "组件车控回执", message: message, vin: vehicleID)
        } catch {
            let detail = ErrorFormatter.message(for: error)
            WidgetStore().setMessage(detail, vehicleID: vehicleID)
            await WidgetFeedback.shared.send(title: "组件查询提示", message: detail, vin: vehicleID)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
            throw error
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
        #endif
        return .result(dialog: IntentDialog(stringLiteral: feedback))
    }
}
private struct WidgetExecutionError: LocalizedError {
    var errorDescription: String? { "后台控制未能连接主 App，请打开一次 App 后重试。" }
}

#if !WIDGET_EXTENSION
// This marker is intentionally confined to the containing app target.
extension WidgetControlIntent: ForegroundContinuableIntent {}
extension WidgetRefreshIntent: ForegroundContinuableIntent {}
extension WidgetReceiptIntent: ForegroundContinuableIntent {}
#endif

private func requireAppProcess() throws { throw WidgetExecutionError() }

#endif
