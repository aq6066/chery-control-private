import AppIntents
import Foundation

/// 后装蓝牙钥匙盒子快捷指令（桌面小组件当前被 WIDGETS_DISABLED 排除、
/// 主 App 用 NoWidgets entitlements 且未嵌入小组件扩展，故只做 App Intents；
/// 用户可把快捷指令添加到主屏幕，效果接近小组件按钮）。
/// 执行时确保蓝牙服务在跑，等连上盒子（最多约 8 秒）再发帧。

@MainActor
private func performBoxKeyCommand(_ command: AftermarketBoxKeyService.Command) async -> String {
    let service = AftermarketBoxKeyService.shared
    service.ensureCentral()
    service.start()
    for _ in 0..<16 {
        if service.isConnected { break }
        try? await Task.sleep(for: .seconds(0.5))
    }
    guard service.isConnected else {
        return "未连上蓝牙钥匙盒子，\(command.title)未发送。请靠近车辆后重试。"
    }
    service.send(command)
    return "已通过蓝牙钥匙盒子发送\(command.title)指令。"
}

struct BoxKeyUnlockIntent: AppIntent {
    static var title: LocalizedStringResource = "蓝牙开锁"
    static var description = IntentDescription("通过后装蓝牙钥匙盒子开锁。需在车辆蓝牙范围内；未连上盒子时不会发送。")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await performBoxKeyCommand(.unlock)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct BoxKeyLockIntent: AppIntent {
    static var title: LocalizedStringResource = "蓝牙关锁"
    static var description = IntentDescription("通过后装蓝牙钥匙盒子关锁。需在车辆蓝牙范围内；未连上盒子时不会发送。")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await performBoxKeyCommand(.lock)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
