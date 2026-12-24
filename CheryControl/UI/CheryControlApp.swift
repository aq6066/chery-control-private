import SwiftUI
import AppIntents
import UIKit

@main struct CheryControlApp: App {
    @UIApplicationDelegateAdaptor(CheryApplicationDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @StateObject private var theme = AppThemeStore()
    @AppStorage("chery.colorScheme") private var colorSchemeMode = "system"

    init() {
        // 通知委托统一由车况提醒层担任（前台静默/点击路由），
        // 小组件结果通知的投递不受影响。
        VehicleAlertNotifier.shared.configure()
        // 崩殂取证从启动第一秒就挂上。
        //
        // 以前是在「加载并初始化 SDK」里面才挂，结果崩溃发生在更早的路径上时
        // 什么都不留，只能靠猜。信号 + 异常两个钩子都写 ingeek-probe.log，
        // 界面「崩溃取证」里能直接看，导出蓝牙钥匙记录时也会附在末尾。
        #if BLUETOOTH_KEYS_ENABLED
        IngeekVendorBridge.installCrashGuard()
        #endif
        // 后装盒子：启动即创建带状态恢复的 CBCentralManager（系统回收后蓝牙事件
        // 可拉起 App 走 willRestoreState）；感应开启时立即直连/扫描。
        // 用户上滑杀掉 App 后系统不恢复，感应必停——iOS 限制。
        Task { @MainActor in
            // Restore-capable central must exist early; scanning can wait
            // until the first frame is on screen.
            AftermarketBoxKeyService.shared.ensureCentral()
            if UserDefaults.standard.bool(forKey: "aftermarket.proximity.enabled") {
                try? await Task.sleep(for: .seconds(1))
                AftermarketBoxKeyService.shared.start()
            }
        }
        // 每个会话记一条启动记录：用户来反馈时，至少能知道日志是哪一版、什么时候的。
        Task.detached(priority: .utility) {
            DiagnosticLog.shared.record("app.launch", [
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            ])
        }
    }

    private var preferredScheme: ColorScheme? {
        switch colorSchemeMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private func applyWindowAppearance(_ mode: String) {
        let style: UIUserInterfaceStyle = mode == "light" ? .light : mode == "dark" ? .dark : .unspecified
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(theme)
                .environment(\.appAccent, theme.color)
                .preferredColorScheme(preferredScheme)
                .onAppear { applyWindowAppearance(colorSchemeMode) }
                .onChange(of: colorSchemeMode) { _, next in applyWindowAppearance(next) }
                .task {
                    // Non-critical: let the home page render first.
                    try? await Task.sleep(for: .seconds(1.5))
                    WatchPhoneBridge.shared.publish(model: model)
                    CheryAppShortcuts.updateAppShortcutParameters()
                    // 只读审计一次，落盘到 Documents/keychain-audit.txt。
                    // 目的是不依赖界面：装好后直接开一次 App 就有结果可捞。
                    await Task.detached(priority: .utility) {
                        _ = KeychainAudit.writeToDisk()
                    }.value
                }
        }
    }
}
