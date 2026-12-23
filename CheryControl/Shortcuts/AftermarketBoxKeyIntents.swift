import AppIntents
import Foundation

/// 后装蓝牙钥匙盒子快捷指令。共享车况小组件的蓝牙按钮不直接用这两个
/// Intent（它们只在主 App target，小组件扩展引用不到），而是走
/// CheryWidgetShared 的 WidgetControlIntent 分支，最终同样调下面的
/// performBoxKeyCommand——两条路都在主 App 进程执行，扩展进程不碰蓝牙。
/// 执行时确保蓝牙服务在跑，等连上盒子（最多约 8 秒）再发帧。

@MainActor
func performBoxKeyCommand(_ command: AftermarketBoxKeyService.Command,
                          reason: AftermarketBoxKeyService.SendReason = .manual) async -> String {
    await performBoxKeyCommandResult(command, reason: reason).text
}

/// 同上，但带是否已发送，供组合场景按宏失败策略决定停不停后续步骤。
@MainActor
func performBoxKeyCommandResult(_ command: AftermarketBoxKeyService.Command,
                                reason: AftermarketBoxKeyService.SendReason = .manual) async -> (sent: Bool, text: String) {
    let service = AftermarketBoxKeyService.shared
    service.ensureCentral()
    service.start()
    for _ in 0..<16 {
        if service.isConnected { break }
        try? await Task.sleep(for: .seconds(0.5))
    }
    guard service.isConnected else {
        return (false, "未连上蓝牙钥匙盒子，\(command.title)未发送。请靠近车辆后重试。")
    }
    service.send(command, reason: reason)
    return (true, "已通过蓝牙钥匙盒子发送\(command.title)指令。")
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
