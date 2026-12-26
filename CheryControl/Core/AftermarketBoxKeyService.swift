import Foundation
import CoreBluetooth
import Combine
import UIKit
import UserNotifications

/// 后装蓝牙钥匙盒子（51CarKey / Nordic UART Service）控制服务。
/// 协议来源：掌车帝 1.5.3 脱壳 IPA 静态逆向（见 README-BT.md）。
/// 明文 12 字节帧：24 <命令> 08 <8 字节参数> 24，无加密无校验。
/// 认证不强制（2026-12-22 车边实测直发成功）。
/// 后台：状态恢复 + 已知设备直连挂起 + 后台按服务 UUID 扫描（见 README-BT.md）。
@MainActor
final class AftermarketBoxKeyService: NSObject, ObservableObject {

    /// 全局单例：感应模式需在页面未打开时也能后台工作（bluetooth-central）。
    static let shared = AftermarketBoxKeyService()

    enum State: Equatable {
        case bluetoothOff
        case idle
        case scanning
        case connecting(String)
        case connected(String)
        case error(String)

        var label: String {
            switch self {
            case .bluetoothOff: return "蓝牙未开启"
            case .idle: return "未连接"
            case .scanning: return "扫描中…"
            case .connecting(let name): return "连接中：\(name)"
            case .connected(let name): return "已连接：\(name)"
            case .error(let message): return "错误：\(message)"
            }
        }
    }

    enum Command: String, CaseIterable, Identifiable {
        case unlock, lock

        var id: String { rawValue }

        var title: String {
            switch self {
            case .unlock: return "开锁"
            case .lock: return "关锁"
            }
        }

        /// 完整帧字节，与逆向命令表一致。
        var frame: [UInt8] {
            switch self {
            // 2026-12-22 车边实测：2403=开锁、2404=关锁（官方日志标签为准）
            case .unlock:      return Self.frame(command: 0x03)
            case .lock:        return Self.frame(command: 0x04)
            }
        }

        private static func frame(command: UInt8, sub: UInt8 = 0x00) -> [UInt8] {
            [0x24, command, 0x08, sub, 0, 0, 0, 0, 0, 0, 0, 0x24]
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var logLines: [String] = []
    /// 电瓶电压（V）：盒子 0x2C 状态帧 bytes[14] / 10.0。
    /// 2026-12-24 三次车边对照：125→12.5V、124→12.4V、150→15.0V（启动后）。
    /// 持久化上次值与时间，蓝牙断开后界面显示上次值。
    @Published private(set) var batteryVoltage: Double? = {
        let v = UserDefaults.standard.double(forKey: "aftermarket.battery.voltage")
        return v > 0 ? v : nil
    }()
    @Published private(set) var batteryVoltageUpdatedAt: Date? = {
        let t = UserDefaults.standard.double(forKey: "aftermarket.battery.updatedAt")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }()
    @Published var autoReconnect: Bool = true

    // MARK: 感应模式（RSSI 自动开锁/上锁）
    // 默认阈值：掌车帝静态材料未找到档位数值，取开锁 -65 / 上锁 -85 dBm，
    // 须车边用设置页实时 RSSI 校准。滞回（开锁强于上锁）+ 防抖 + 冷却防反复开关。
    @Published var proximityEnabled: Bool = UserDefaults.standard.bool(forKey: "aftermarket.proximity.enabled") {
        didSet { UserDefaults.standard.set(proximityEnabled, forKey: "aftermarket.proximity.enabled")
                 if proximityEnabled { start(); requestNotificationAuthorizationIfNeeded() }
                 resetProximityCounters() }
    }
    /// 滞回最小间隔（dB）：上锁阈值至少比开锁阈值低这么多。
    /// 2026-12-24 用户实测：两阈值都设在 -90 附近时间隔≈0，滞回区消失，
    /// 信号在 -90 多来回抖动就会频繁开关锁切换。设置时自动修正
    /// （拖开锁滑杆时上锁跟随下压、拖上锁滑杆时上锁封顶在开锁-8），
    /// 判定一律用下面的有效值，旧存档间隔不足也兜底。
    static let minThresholdGap: Double = 8
    @Published var unlockThreshold: Double = (UserDefaults.standard.object(forKey: "aftermarket.proximity.unlockRSSI") as? Double) ?? -65 {
        didSet {
            UserDefaults.standard.set(unlockThreshold, forKey: "aftermarket.proximity.unlockRSSI")
            if lockThreshold > unlockThreshold - Self.minThresholdGap {
                lockThreshold = unlockThreshold - Self.minThresholdGap
            }
        }
    }
    @Published var lockThreshold: Double = (UserDefaults.standard.object(forKey: "aftermarket.proximity.lockRSSI") as? Double) ?? -85 {
        didSet {
            // 在 didSet 内赋值不重入 didSet，修正后手动持久化修正值。
            if lockThreshold > unlockThreshold - Self.minThresholdGap {
                lockThreshold = unlockThreshold - Self.minThresholdGap
            }
            UserDefaults.standard.set(lockThreshold, forKey: "aftermarket.proximity.lockRSSI")
        }
    }
    /// 判定用有效阈值：无论存档/滑杆怎么设，上锁恒比开锁低 ≥8 dB。
    var effectiveUnlockThreshold: Double { unlockThreshold }
    var effectiveLockThreshold: Double {
        min(lockThreshold, unlockThreshold - Self.minThresholdGap)
    }
    /// 当前 RSSI（滑动平均后），nil = 未连接/未读到。设置页实时显示供校准。
    @Published private(set) var currentRSSI: Double?
    /// 感应状态机记录的锁状态，避免重复发帧。nil = 未知（首次满足条件即发）。
    /// 持久化：断线/重连/状态恢复/App 被系统回收重拉后不重置，
    /// 否则离车阈值上锁后重连会因状态未知再锁一次（2026-12-22 实测锁两次）。
    @Published private(set) var proximityLocked: Bool? = {
        let d = UserDefaults.standard
        return d.object(forKey: "aftermarket.proximity.locked") == nil
            ? nil : d.bool(forKey: "aftermarket.proximity.locked")
    }() {
        didSet {
            if let proximityLocked {
                UserDefaults.standard.set(proximityLocked, forKey: "aftermarket.proximity.locked")
                UserDefaults.standard.set(Date().timeIntervalSince1970,
                                          forKey: "aftermarket.proximity.lockedAt")
            }
        }
    }

    private var rssiSamples: [Double] = []
    private var rssiTimer: DispatchSourceTimer?
    private var nearCount = 0      // 连续满足开锁条件的采样数
    private var farCount = 0       // 连续满足上锁条件的采样数
    private var weakFarCount = 0   // 连续满足弱信号提前上锁条件的采样数
    /// 弱信号区内信号突然增强过：本次离车停用提前上锁，改走边缘感应
    /// 判定（走远阈值上锁）。信号回到开锁区（人回到车边）或断开后清除。
    private var weakLockEdgeFallback = false
    /// 最近一次观测到的 RSSI（原始采样）与时刻：断开后 cleanup 会清样本，
    /// 离车兜底靠它判断断开前是不是已弱到离车程度。
    private var lastObservedRSSI: Double?
    private var lastObservedRSSIAt: Date = .distantPast
    private var lastProximityActionAt: Date = {
        let t = UserDefaults.standard.double(forKey: "aftermarket.proximity.lastActionAt")
        return t > 0 ? Date(timeIntervalSince1970: t) : .distantPast
    }()
    private var lastProximityCommand: Command? = {
        UserDefaults.standard.string(forKey: "aftermarket.proximity.lastAction")
            .flatMap(Command.init(rawValue:))
    }()
    // 感应判定（采样 0.5 秒；2026-12-24 边缘优化，用户开锁 -90 / 上锁 -100，
    // 信号在 -90 多波动时曾频繁开关锁切换）：
    // 不用反向动作冷却（拿东西快速离车会被推迟、蓝牙先断就漏锁），
    // 改靠中值平滑 + 滞回 + 连续确认抑制抖动：
    // 开锁：最近 5 点中值（跨度 2 秒）≥ 开锁阈值，且 5 点平均不低于
    //   阈值-3（防个别强尖峰把中值顶过线），连续 3 次命中（跨度 1 秒）。
    //   中值对单点尖峰/凹陷不敏感，边缘来回抖凑不满连续命中；
    //   2026-12-24 用户要求走近约 2 秒开锁（原连续 4 次约 2.5 秒），
    //   只减一次确认、保留 5 点中值与平均护栏，边缘防抖不靠确认次数硬撑。
    // 上锁：最近 7 点中值（跨度 3 秒）≤ 上锁阈值，且 7 点平均不高于
    //   阈值+1，连续 2 次命中（跨度 0.5 秒）。2026-12-24 用户要求走远
    //   约 3 秒上锁（原 9 点+5 次约 5 秒）；平均护栏收紧 1 dB 补偿
    //   窗口/确认缩短，7 点中值须至少 4 点弱信号才越线，边缘来回抖
    //   仍凑不满；绕车凹陷另有 5 秒宽限与回升取消兜底。
    // 防误开保留：连续命中、滞回区（间隔强制 ≥8 dB）、已开锁不重发、
    // 同方向 30 秒冷却。
    //
    // 绕车误上锁防护（2026-12-23 用户实测：副驾旁解锁后绕车头到主驾，
    // 车身遮挡使信号短暂变弱，会先闭锁再解锁）三层：
    // ① 开锁宽限期：任一开锁帧发出后 5 秒内不发上锁帧（2026-12-24 用户要求，原 10 秒），覆盖刚解锁就
    //    绕车头/开门上车这段；但宽限期内照常积累走远命中（信号回升即
    //    清零，见③），拿东西立刻走远时宽限期一满、命中已达标就上锁，
    //    不再叠加一轮持续确认。
    // ② 持续弱确认：上锁须 7 点中值 ≤ 上锁阈值连续 2 次命中才发帧。
    // ③ 回升取消：走远命中积累中，5 点中值一旦回升到上锁阈值 + 8 dB
    //    以上，说明人已回到信号较好处（绕到主驾一侧），立即清零上锁
    //    计时，不等 7 点中值慢慢爬回来。阈值间隔强制 ≥8 dB
    //    （见 minThresholdGap），间隔恰为 8 时此层与开锁分支同界。
    private let rssiPollInterval: TimeInterval = 0.5
    private let unlockWindowSamples = 3
    private let unlockDebounceSamples = 2
    private let lockWindowSamples = 7
    private let lockDebounceSamples = 2
    private let lockAvgMargin: Double = 1  // 上锁平均护栏：7 点平均 ≤ 阈值+此值
    // 弱信号提前上锁（2026-12-26 用户实测两次漏锁：离车信号到 -95 左右
    // 蓝牙直接断开，上锁阈值 -100 的 7 点中值还没凑满就没机会发帧；
    // 同日用户定判定口径：持续减弱才提前，突然增强再减弱走边缘判定）：
    // 未上锁、信号持续减弱（最近 11 点跨度 5 秒分三段平均单调走弱、
    // 首尾段差 ≥4 dB）且短窗中值已弱到上锁阈值+5（-100 时即 -95）、
    // 连续 2 次命中（跨度 0.5 秒；中值到线本身已含确认），不等 -100
    // 提前发关锁帧，赶在连接断开前。只是在 -95 附近徘徊（无持续减弱）
    // 不提前，仍走边缘感应判定（7 点中值 ≤ 上锁阈值等，见上）。
    // 弱信号区内信号突然增强（单点跳升 ≥5 dB，或短窗中值 0.5 秒内
    // 回升 ≥4 dB）说明人可能在边缘来回/绕车，本次离车锁存停用提前
    // 上锁、只走边缘判定，直到信号回到开锁区或断开才解除；若因此
    // 断开仍未锁，断开后离车守护远程补锁兜底（见
    // evaluateLeaveGuardAfterRefresh）。
    // 宽限期/发动机守卫/已上锁/冷却与阈值上锁同一套。
    private let weakLockMarginDB: Double = 5
    private let weakLockDebounceSamples = 2
    private let weakLockTrendWindowSamples = 11  // 持续减弱观察窗（跨度 5 秒）
    private let weakLockTrendDeclineDB: Double = 4  // 首尾段平均至少减弱此值
    private let weakLockSuddenRiseDB: Double = 5  // 单点跳升达到此值算突然增强
    private let weakLockMedianReboundDB: Double = 4  // 短窗中值回升达到此值算突然增强
    // 趋势预测提前开锁（2026-12-25 实测：主驾 -60、门外 -70，
    // 开锁阈值 -90 却要到主驾门边约 1 米才触发，信号上报/平滑滞后明显；
    // 闭锁 -100 车尾后 3 米触发属正常，不动上锁侧）：
    // 最近 4 点（跨度 1.5 秒）持续上升 ≥4 dB、最新点已进阈值-5 以内、
    // 3 点中值 ≥ 阈值-4 时，判定正在走近、提前开锁，不等中值爬过阈值。
    // 防抖：须 4 点单调不降（边缘来回抖不满足）、最新点不低于阈值-5
    // （不会在远处误开）、已开锁不重发、同方向冷却与滞回不变。
    private let trendWindowSamples = 4
    private let trendRiseDB: Double = 4
    private let trendMarginDB: Double = 5
    private let proximityCooldown: TimeInterval = 30  // 同方向 30 秒内不重发
    private let unlockGracePeriod: TimeInterval = 5  // 开锁后宽限期，期间不上锁
    private let lockRecoveryMargin: Double = 8  // 短窗回升到上锁阈值+此值取消上锁计时
    private var lastUnlockSentAt: Date = .distantPast  // 最近一次开锁帧发出时刻（宽限期起算）
    private var graceLogShownForUnlockAt: Date?  // 同一次宽限期只记一条日志
    // 感应关锁后确认：延迟 20 秒给车况上云时间，再刷新车辆状态核对 isLocked。
    private let lockConfirmationDelay: TimeInterval = 20
    private var lockConfirmationTask: Task<Void, Never>?
    private var lockConfirmationGeneration = 0  // 同一次关锁只查一次/只通知一次
    // 状态帧看门狗（借鉴简车原厂钥匙会话健康检测）：本连接内收到过 TX 状态帧后才启用，
    // 此后超过 35 秒无状态帧判定假连接并重连。盒子是否周期推帧未实证，
    // 从未收到状态帧的连接不启用，避免盒子只在命令后回帧时误断循环。
    // 仅前台执行断开重连：后台感应中无帧可能是盒子不周期推帧，误杀会打断感应。
    private let txWatchdogTimeout: TimeInterval = 35
    private var lastTXFrameAt: Date?
    private var watchdogReconnectID: UUID?
    private var lastWatchdogReconnectAt: Date = .distantPast
    // 重连失败退避（借鉴简车）：连续失败 5 次转低频待命 60 秒再复检，
    // 防后台无限扫描/连接耗电；回前台、手动扫描/刷新立即取消待命补挂重连。
    // 连接看门狗主动取消重连也计一次失败（见 cancelAndReconnect），
    // 否则前台挂死/发现报错会绕过退避无限循环；就绪成功时清零。
    private let reconnectFailureLimit = 5
    private let reconnectStandbyDuration: TimeInterval = 60
    private var consecutiveConnectFailures = 0
    private var reconnectStandbyUntil: Date?
    private var reconnectStandbyTask: Task<Void, Never>?
    private var lastEngineGuardLogAt: Date = .distantPast
    private var lastLeaveGuardNotifyAt: Date = .distantPast
    // 离车守护误报优化（2026-12-23 用户实测）：断开瞬间快照可能是上锁前的
    // 旧车况（云端未更新），直接判定会误报未关锁。断开后等 5 秒刷新一次
    // 车况，确认仍未锁/未熄火才通知；期间重连上（回到车边）则取消判定。
    private let leaveGuardRefreshDelay: TimeInterval = 5
    private var leaveGuardTask: Task<Void, Never>?
    private var leaveGuardGeneration = 0

    private let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    private let rxUUID = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    private let txUUID = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
    private let randomUUID = CBUUID(string: "6E400004-B5A3-F393-E0A9-E50E24DCCA9E")
    private let namePrefix = "51CarKey"

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    /// 已知盒子（首次连上后记住 identifier）：后台靠 retrieve+connect 挂起等待，
    /// 不依赖扫描——后台 withServices:nil 不投递结果，广播也未必带服务 UUID。
    private var knownPeripheralID: UUID? {
        get { UserDefaults.standard.string(forKey: "aftermarket.peripheralID").flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "aftermarket.peripheralID") }
    }
    private var backgroundObservers: [NSObjectProtocol] = []
    private var rxCharacteristic: CBCharacteristic?
    private var lastCommandAt: Date = .distantPast
    private var userDisconnected = false
    // 连接/服务发现看门狗（2026-12-26 用户截图：系统蓝牙已连盒子，
    // App 却一直「连接中」、当前信号「未连接」）：此前 state 进入
    // connecting 后无人复核——didConnect 后服务/特征发现回调不来、
    // 或 pending connect 挂死，refreshStatus 对 .connecting 只记日志，
    // scanOrReconnect 又因 connecting 直接返回，永久卡死且 RSSI 永不采样。
    // 现：刷新/重连先接管系统已连接的盒子（retrieveConnectedPeripherals），
    // 连接或发现超过时限未就绪则重新发现服务，仍不行取消后重连。
    // 后台 pending connect 是感应挂起等待的正常形态，不吃超时取消，
    // 回前台刷新时再判定。
    private let connectionTimeout: TimeInterval = 15
    private var connectAttemptStartedAt: Date?
    private var discoveryAttempts = 0
    private var connectionWatchdogTask: Task<Void, Never>?
    /// 超时/发现失败主动取消的连接：失败已在取消时计一次，
    /// 其断开/失败回调只消费、不重复计数、不重复安排重连。
    private var intentionalCancelID: UUID?

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    override init() {
        super.init()
        // 旧存档两阈值间隔不足 8 dB（如都设 -90）时启动即修正并持久化，
        // 设置页滑杆显示的就是有效值。init 内赋值不触发 didSet，手动存。
        if lockThreshold > unlockThreshold - Self.minThresholdGap {
            lockThreshold = unlockThreshold - Self.minThresholdGap
            UserDefaults.standard.set(lockThreshold, forKey: "aftermarket.proximity.lockRSSI")
        }
    }

    /// 创建 central（带状态恢复）。App 启动即调用：系统回收 App 后，
    /// 蓝牙事件可凭 restore identifier 把 App 拉起并走 willRestoreState。
    /// 注意：用户上滑杀掉 App 后系统不会恢复，这是 iOS 限制。
    func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "aftermarket-box-key"])
        observeAppState()
    }

    func start() {
        ensureCentral()
        clearReconnectStandby(resetFailures: true)  // 显式启动/手动扫描不吃退避待命
        if central?.state == .poweredOn { scanOrReconnect() }
    }

    private var isConnectingState: Bool {
        if case .connecting = state { return true }
        return false
    }

    /// 记一次连接尝试起点并挂看门狗：时限内未就绪走 recoverStuckConnection。
    private func beginConnectAttempt(_ peripheral: CBPeripheral) {
        connectAttemptStartedAt = Date()
        discoveryAttempts = 0
        state = .connecting(peripheral.name ?? namePrefix)
        scheduleConnectionWatchdog(for: peripheral.identifier)
    }

    private func scheduleConnectionWatchdog(for id: UUID) {
        connectionWatchdogTask?.cancel()
        connectionWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.connectionTimeout ?? 15))
            guard let self, !Task.isCancelled else { return }
            self.connectionWatchdogTask = nil
            self.recoverStuckConnection(id: id)
        }
    }

    /// 连接/发现卡死恢复：先接管系统已连接的盒子；外设实际已连接但
    /// 特征没就绪则重新发现服务（最多 3 次）；pending connect 前台挂死
    /// 则取消后重连。后台不取消挂起等待（感应靠它等设备出现）。
    private func recoverStuckConnection(id: UUID) {
        guard !isConnected, !userDisconnected,
              let peripheral, peripheral.identifier == id else { return }
        // 只接管不同的外设对象；同一对象已连接但发现卡住走下面重试/取消，
        // 否则接管每次重置发现计数、永远取消不了。
        if adoptSystemConnectedPeripheral(allowSamePeripheral: false) { return }
        guard UIApplication.shared.applicationState == .active else { return }
        if peripheral.state == .connected {
            if discoveryAttempts < 3 {
                log("连接看门狗：外设已连接但特征未就绪，重新发现服务（第 \(discoveryAttempts + 1) 次）")
                startDiscovery(peripheral, allServices: discoveryAttempts >= 2)
                scheduleConnectionWatchdog(for: id)
            } else {
                cancelAndReconnect(peripheral, reason: "服务发现多次未就绪")
            }
        } else {
            cancelAndReconnect(peripheral, reason: "连接超过 \(Int(connectionTimeout)) 秒未完成")
        }
    }

    /// 主动取消卡死的连接并重连。延迟 0.6 秒再重连，让取消回调先落地；
    /// 该回调由 intentionalCancelID 消费、不重复安排重连。失败在此计一次：
    /// 此前不计数，前台挂死每 15 秒取消重连、发现报错快速循环都绕过
    /// 5 次待命无限重试。后台 pending connect 不走这里（recoverStuckConnection
    /// 后台直接返回），正常感应挂起等待不受影响；就绪成功时计数清零。
    private func cancelAndReconnect(_ peripheral: CBPeripheral, reason: String) {
        consecutiveConnectFailures += 1
        log("连接看门狗：\(reason)，取消后重连（连续失败第 \(consecutiveConnectFailures) 次）")
        intentionalCancelID = peripheral.identifier
        central?.cancelPeripheralConnection(peripheral)
        cleanupConnection()
        state = .connecting(peripheral.name ?? namePrefix)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            guard let self, !self.isConnected, !self.userDisconnected,
                  self.peripheral == nil else { return }
            self.state = .idle  // 否则 scanOrReconnect 因 connecting 直接返回
            self.scheduleReconnect()
        }
    }

    /// 系统蓝牙已连上盒子（如控制中心显示已连接）但本 App 还卡在
    /// 连接中时，接管该外设对象直接走服务发现，不再等 pending connect。
    @discardableResult
    private func adoptSystemConnectedPeripheral(allowSamePeripheral: Bool = true) -> Bool {
        guard let central, central.state == .poweredOn, !userDisconnected,
              !isConnected else { return false }
        let candidates = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
        let found = candidates.first { $0.identifier == knownPeripheralID }
            ?? candidates.first { ($0.name ?? "").hasPrefix(namePrefix) }
        guard let found, found.state == .connected else { return false }
        if !allowSamePeripheral, peripheral === found { return false }
        if peripheral === found, rxCharacteristic != nil { return false }
        peripheral = found
        found.delegate = self
        knownPeripheralID = found.identifier
        rxCharacteristic = nil
        connectAttemptStartedAt = Date()
        discoveryAttempts = 0
        state = .connecting(found.name ?? namePrefix)
        log("系统已连接盒子 \(found.name ?? namePrefix)，接管连接并发现服务")
        if let cached = cachedCharacteristics(found), markReady(peripheral: found, characteristics: cached) {
            return true
        }
        startDiscovery(found)
        scheduleConnectionWatchdog(for: found.identifier)
        return true
    }

    private func cachedCharacteristics(_ peripheral: CBPeripheral) -> [CBCharacteristic]? {
        peripheral.services?
            .first { $0.uuid == serviceUUID }?
            .characteristics
    }

    private func startDiscovery(_ peripheral: CBPeripheral, allServices: Bool = false) {
        discoveryAttempts += 1
        peripheral.discoverServices(allServices ? nil : [serviceUUID])
    }

    /// 特征就绪统一收口：置已连接、启动 RSSI 采样并立即读一次信号，
    /// 避免「已连接但当前信号未连接」再等下一个采样周期。
    @discardableResult
    private func markReady(peripheral: CBPeripheral, characteristics: [CBCharacteristic]) -> Bool {
        var rx: CBCharacteristic?
        for characteristic in characteristics {
            if characteristic.uuid == rxUUID {
                rx = characteristic
            } else if characteristic.uuid == txUUID {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        guard let rx else { return false }
        rxCharacteristic = rx
        performHandshakeIfNeeded(peripheral: peripheral, characteristics: characteristics)
        clearReconnectStandby(resetFailures: true)  // 连接成功，退避计数清零
        watchdogReconnectID = nil
        intentionalCancelID = nil
        lastTXFrameAt = nil  // 看门狗等本连接第一帧状态帧后才启用
        connectAttemptStartedAt = nil
        connectionWatchdogTask?.cancel()
        connectionWatchdogTask = nil
        state = .connected(peripheral.name ?? namePrefix)
        log("就绪，可发送命令")
        startRSSIPolling()
        peripheral.readRSSI()
        return true
    }

    /// 以 peripheral.state / central 状态为准重新核对连接状态，纠正 stale 显示。
    /// 背景（2026-12-22 用户截图）：页面显示「已连接」但当前信号「未连接」——
    /// state 只在发现特征时置 connected，之后 onAppear/回前台都因 isConnected
    /// 直接返回、readRSSI 报错又被静默吞掉，断线后无人复核。
    /// 页面出现、App 回前台、用户点「刷新状态」时调用。
    func refreshStatus() {
        ensureCentral()
        // 页面出现/回前台/手动刷新都走这里：取消退避待命立即复检补挂。
        if reconnectStandbyUntil != nil {
            log("刷新状态：取消重连待命，立即复检")
            clearReconnectStandby(resetFailures: true)
        }
        guard let central else { return }
        guard central.state == .poweredOn else {
            if state != .bluetoothOff { log("刷新状态：蓝牙不可用，纠正为未连接") }
            cleanupConnection()
            state = .bluetoothOff
            return
        }
        // 系统已连盒子但本 App 卡连接中（2026-12-26 截图）：先接管，
        // 不等可能已挂死的 pending connect / 服务发现回调。
        if !isConnected, !userDisconnected,
           autoReconnect || proximityEnabled || isConnectingState,
           adoptSystemConnectedPeripheral() {
            return
        }
        guard let peripheral else {
            // 无外设对象却显示已连接/连接中：stale，纠正后按设置重连。
            if isConnected {
                log("刷新状态：无外设对象但显示已连接，纠正为未连接")
                stopRSSIPolling()
                state = .idle
            }
            if (autoReconnect || proximityEnabled), !userDisconnected { scanOrReconnect() }
            return
        }
        switch peripheral.state {
        case .connected:
            if rxCharacteristic == nil {
                // 连着但特征没就绪（如状态恢复后）：重新发现服务，别显示已连接。
                // 有缓存特征直接就绪；发现再挂住由看门狗超时恢复。
                state = .connecting(peripheral.name ?? namePrefix)
                if connectAttemptStartedAt == nil { connectAttemptStartedAt = Date() }
                if let cached = cachedCharacteristics(peripheral),
                   markReady(peripheral: peripheral, characteristics: cached) {
                    log("刷新状态：外设已连接且特征已缓存，直接就绪")
                } else {
                    startDiscovery(peripheral)
                    scheduleConnectionWatchdog(for: peripheral.identifier)
                    log("刷新状态：外设已连接但特征未就绪，重新发现服务")
                }
            } else {
                state = .connected(peripheral.name ?? namePrefix)
                startRSSIPolling()
                peripheral.readRSSI()
                log("刷新状态：确认已连接 \(peripheral.name ?? namePrefix)")
            }
        case .connecting:
            state = .connecting(peripheral.name ?? namePrefix)
            let elapsed = connectAttemptStartedAt.map { Date().timeIntervalSince($0) } ?? 0
            if connectAttemptStartedAt == nil {
                connectAttemptStartedAt = Date()
                scheduleConnectionWatchdog(for: peripheral.identifier)
                log("刷新状态：连接中")
            } else if elapsed > connectionTimeout,
                      UIApplication.shared.applicationState == .active {
                // 前台连接挂死：手动刷新/回前台立即恢复，不再只记日志。
                log("刷新状态：连接已持续 \(Int(elapsed)) 秒未完成，触发恢复")
                recoverStuckConnection(id: peripheral.identifier)
            } else {
                // 后台连接看门狗触发后任务置 nil 不重挂（后台不取消挂起等待），
                // 回前台通知时 applicationState 可能仍是 inactive、走不到上面的
                // 立即恢复：此处补挂看门狗，确保回前台后仍有复核、不静默失效。
                // 已有看门狗在跑则不重置计时，避免反复刷新推迟超时。
                if connectionWatchdogTask == nil {
                    scheduleConnectionWatchdog(for: peripheral.identifier)
                    log("刷新状态：连接中（已 \(Int(elapsed)) 秒），补挂连接看门狗")
                } else {
                    log("刷新状态：连接中（已 \(Int(elapsed)) 秒）")
                }
            }
        case .disconnecting, .disconnected:
            let wasConnected = isConnected
            cleanupConnection()
            state = .idle
            log("刷新状态：实际已断开\(wasConnected ? "（此前显示已连接，已纠正）" : "")")
            if (autoReconnect || proximityEnabled), !userDisconnected { scanOrReconnect() }
        @unknown default:
            log("刷新状态：未知外设状态 \(peripheral.state.rawValue)")
        }
    }

    /// 优先直连已知盒子（后台可用：connect 挂起等待设备出现，出现即唤醒 App），
    /// 没有已知设备才扫描。
    func scanOrReconnect() {
        guard let central, central.state == .poweredOn else {
            state = .bluetoothOff
            return
        }
        if isConnected { return }
        if isConnectingState {
            // 已在直连挂起，避免重复 connect；但前台挂死超过时限要恢复，
            // 不能因 connecting 永久直接返回（2026-12-26 卡连接中）。
            if let peripheral,
               let startedAt = connectAttemptStartedAt,
               Date().timeIntervalSince(startedAt) > connectionTimeout,
               UIApplication.shared.applicationState == .active {
                recoverStuckConnection(id: peripheral.identifier)
            }
            return
        }
        if let until = reconnectStandbyUntil {
            if until > Date() { state = .idle; return }  // 退避待命中，定时复检
            reconnectStandbyUntil = nil
        }
        userDisconnected = false
        if adoptSystemConnectedPeripheral() { return }
        if let id = knownPeripheralID,
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            peripheral = known
            known.delegate = self
            beginConnectAttempt(known)
            log("直连已知盒子（后台挂起等待出现）…")
            central.connect(known, options: [CBConnectPeripheralOptionNotifyOnConnectionKey: true,
                                              CBConnectPeripheralOptionNotifyOnDisconnectionKey: true])
            return
        }
        scan()
    }

    /// 断线/连接失败后的重连入口：连续失败达上限先待命，不无限重试。
    private func scheduleReconnect() {
        guard !userDisconnected, autoReconnect || proximityEnabled else {
            state = .idle
            return
        }
        if consecutiveConnectFailures >= reconnectFailureLimit {
            enterReconnectStandby()
            return
        }
        scanOrReconnect()
    }

    private func enterReconnectStandby() {
        guard reconnectStandbyTask == nil else { state = .idle; return }
        reconnectStandbyUntil = Date().addingTimeInterval(reconnectStandbyDuration)
        state = .idle
        log("重连连续失败 \(consecutiveConnectFailures) 次，转入低频待命，\(Int(reconnectStandbyDuration)) 秒后复检（回前台或手动刷新可立即重试）")
        reconnectStandbyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.reconnectStandbyDuration ?? 60))
            guard let self, !Task.isCancelled else { return }
            self.reconnectStandbyTask = nil
            self.reconnectStandbyUntil = nil
            // 待命后只放行一次复检：再失败立即回待命，成功在就绪时清零。
            self.consecutiveConnectFailures = self.reconnectFailureLimit - 1
            self.log("重连待命结束，复检一次")
            self.scheduleReconnect()
        }
    }

    private func clearReconnectStandby(resetFailures: Bool) {
        reconnectStandbyTask?.cancel()
        reconnectStandbyTask = nil
        reconnectStandbyUntil = nil
        if resetFailures { consecutiveConnectFailures = 0 }
    }

    func scan() {
        guard let central, central.state == .poweredOn else {
            state = .bluetoothOff
            return
        }
        userDisconnected = false
        state = .scanning
        // 后台扫描必须指定服务 UUID，withServices:nil 在后台不投递结果；
        // 前台全扫靠名字过滤（此前扫不到也可能是调试工具占连接，广播是否带
        // 服务 UUID 未实证，故前台保留 nil 路径）。
        let inBackground = UIApplication.shared.applicationState == .background
        log(inBackground ? "后台按服务 UUID 扫描…" : "开始扫描 \(namePrefix) 设备…")
        central.scanForPeripherals(withServices: inBackground ? [serviceUUID] : nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    /// 进后台：若感应开启且未连接，切到后台可用的直连挂起/服务 UUID 扫描。
    /// 回前台：无条件刷新状态（此前因 isConnected 直接返回，stale「已连接」
    /// 永远纠正不了，2026-12-22 用户截图），刷新内部按设置决定是否重连。
    private func observeAppState() {
        let center = NotificationCenter.default
        backgroundObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.proximityEnabled, !self.userDisconnected, !self.isConnected,
                      self.central?.state == .poweredOn else { return }
                self.central?.stopScan()
                self.scanOrReconnect()
            }
        })
        backgroundObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshStatus() }
        })
    }

    func disconnect() {
        userDisconnected = true
        clearReconnectStandby(resetFailures: true)
        watchdogReconnectID = nil
        intentionalCancelID = nil  // 防残留标记吞掉下一次真实断开/失败回调
        connectionWatchdogTask?.cancel()
        connectionWatchdogTask = nil
        connectAttemptStartedAt = nil
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        cleanupConnection()
        state = .idle
        log("已断开")
    }

    enum SendReason: String {
        case manual = "手动"
        case widget = "小组件"
        case macro = "组合场景"
        case allFeatures = "全部功能"
        case proximityThreshold = "感应阈值"
        case lockRetry = "关锁未确认补发"
    }

    /// 远程锁车/解锁成功后同步感应状态机：否则远程锁车后 proximityLocked
    /// 仍是旧的已开锁，走近判定会以「已是开锁状态」跳过、不发开锁帧，
    /// 操作记录里也看不到感应开锁（2026-12-26 用户截图）。
    func syncProximityLockedFromRemote(locked: Bool) {
        guard proximityLocked != locked else { return }
        proximityLocked = locked
        log("远程\(locked ? "锁车" : "解锁")成功，感应锁状态同步为\(locked ? "已上锁" : "已开锁")")
    }

    /// 感应判定命中但跳过发帧（已是目标状态/冷却/发动机守卫）时也记一条
    /// 操作记录（结果「已记录」），免得用户只看到感应关锁、找不到感应开锁，
    /// 无从判断是没触发还是触发后跳过。调用方负责节流（命中刚达标记一次）。
    private func recordProximitySkip(_ command: Command, detail: String) {
        // 刚成功发过同方向感应指令时，状态已是目标状态的再次命中不重复记，
        // 免得每条感应开锁/关锁成功记录后面紧跟一条「未重复发送」。
        guard !isSameDirectionCoolingDown(command) else { return }
        OperationHistory.shared.record(.proximity, title: "感应\(command.title)",
                                       detail: detail, result: .info)
    }

    func send(_ command: Command, reason: SendReason = .manual) {
        guard let peripheral, let rxCharacteristic, isConnected,
              peripheral.state == .connected else {
            log("未连接，无法发送「\(command.title)」")
            OperationHistory.shared.record(reason == .proximityThreshold ? .proximity : .bluetooth,
                title: reason == .proximityThreshold ? "感应\(command.title)" : "蓝牙\(command.title)",
                detail: "未连接盒子 · \(reason.rawValue)", result: .failure)
            refreshStatus()  // 显示与实际脱节时顺手纠正
            return
        }
        // 官方 App 有防抖，细节未逆；这里取 400ms。
        let now = Date()
        guard now.timeIntervalSince(lastCommandAt) > 0.4 else {
            log("发送过快，已忽略「\(command.title)」")
            OperationHistory.shared.record(reason == .proximityThreshold ? .proximity : .bluetooth,
                title: reason == .proximityThreshold ? "感应\(command.title)" : "蓝牙\(command.title)",
                detail: "发送过快已忽略 · \(reason.rawValue)", result: .failure)
            return
        }
        lastCommandAt = now
        if command == .lock { proximityLocked = true }
        if command == .unlock {
            proximityLocked = false
            lastUnlockSentAt = now  // 开锁宽限期起算：5 秒内感应不上锁（绕车防误锁）
        }
        if reason == .proximityThreshold {
            lastProximityActionAt = now
            lastProximityCommand = command
            UserDefaults.standard.set(now.timeIntervalSince1970,
                                      forKey: "aftermarket.proximity.lastActionAt")
            UserDefaults.standard.set(command.rawValue,
                                      forKey: "aftermarket.proximity.lastAction")
        }
        let data = Data(command.frame)
        let type: CBCharacteristicWriteType = .withoutResponse // 官方恒 withoutResponse，实测直发成功
        peripheral.writeValue(data, for: rxCharacteristic, type: type)
        log("发送 \(command.title)（原因：\(reason.rawValue)）：\(Self.hex(data))")
        OperationHistory.shared.record(reason == .proximityThreshold ? .proximity : .bluetooth,
            title: reason == .proximityThreshold ? "感应\(command.title)" : "蓝牙\(command.title)",
            detail: "已发送 · \(reason.rawValue)", result: .success)
        // 只限感应关锁：发出后延迟刷新车况确认是否真锁上，未确认发本地通知。
        // 手动关锁不触发；期间若又开锁（走回车边），取消待确认，避免误报。
        if command == .lock, reason == .proximityThreshold {
            scheduleLockConfirmation(lockSentAt: now)
        } else if command == .unlock {
            cancelLockConfirmation(reason: "已开锁")
        }
    }

    // MARK: 感应关锁后状态确认

    private func scheduleLockConfirmation(lockSentAt: Date, isRetry: Bool = false) {
        lockConfirmationTask?.cancel()
        lockConfirmationGeneration += 1
        let generation = lockConfirmationGeneration
        log("\(isRetry ? "补发关锁" : "感应关锁")已发出，\(Int(lockConfirmationDelay)) 秒后刷新车况确认关锁状态")
        lockConfirmationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.lockConfirmationDelay ?? 20))
            guard let self, !Task.isCancelled,
                  generation == self.lockConfirmationGeneration else { return }
            await self.confirmProximityLock(lockSentAt: lockSentAt, generation: generation, isRetry: isRetry)
        }
    }

    private func cancelLockConfirmation(reason: String) {
        guard lockConfirmationTask != nil else { return }
        lockConfirmationTask?.cancel()
        lockConfirmationTask = nil
        lockConfirmationGeneration += 1
        log("感应关锁确认已取消（\(reason)）")
    }

    /// 关锁未确认时自动补发一次并再次延迟确认；已补发过（isRetry）不再补。
    /// 返回 true = 已补发并安排二次确认，本轮不要发通知。
    private func retryLockOnce(generation: Int) -> Bool {
        guard generation == lockConfirmationGeneration else { return false }
        guard isConnected else {
            log("感应关锁未确认，但盒子未连接，无法补发关锁帧")
            return false
        }
        log("感应关锁未确认，自动补发一次关锁帧")
        send(.lock, reason: .lockRetry)
        scheduleLockConfirmation(lockSentAt: Date(), isRetry: true)
        return true
    }

    private func confirmProximityLock(lockSentAt: Date, generation: Int, isRetry: Bool) async {
        defer { if generation == lockConfirmationGeneration { lockConfirmationTask = nil } }
        let model = AppModel.shared
        guard model.loggedIn, !model.isDemo else {
            if !isRetry, retryLockOnce(generation: generation) { return }
            log("感应关锁确认：App 未登录真实账号，无法获取车辆状态，发通知提醒")
            await notifyLockUnconfirmed(generation: generation,
                                        detail: "无法获取车辆状态（App 未登录），请检查车辆是否已关锁。")
            return
        }
        // 用 App 内已有刷新机制（AppModel.refresh），不另造请求。
        // refresh 在 isBusy 时直接返回，故等空闲后重试，最多约 15 秒。
        for attempt in 0..<4 {
            await model.refresh()
            if !model.isBusy { break }
            if attempt < 3 { try? await Task.sleep(for: .seconds(5)) }
            guard generation == lockConfirmationGeneration else { return }
        }
        guard generation == lockConfirmationGeneration else { return }
        let snapshot = model.snapshot
        let stateDate = VehicleDataAge.date(snapshot.updatedAt)
        // 确认标准：车况显示已锁，且车况时间不早于关锁指令（容 60 秒时钟差），
        // 否则可能是关锁前的旧快照，不能算确认。
        if snapshot.isLocked == true, let stateDate,
           stateDate >= lockSentAt.addingTimeInterval(-60) {
            log("感应关锁确认：车辆状态已显示关锁，不发通知")
        } else if snapshot.isLocked == false {
            log("感应关锁确认：刷新后车辆状态仍为未关锁\(isRetry ? "（补发后仍未确认）" : "")")
            if !isRetry, retryLockOnce(generation: generation) { return }
            await notifyLockUnconfirmed(generation: generation,
                                        detail: "感应关锁\(isRetry ? "并补发一次" : "")后车辆状态未显示关锁，请检查车辆是否已锁好。")
        } else {
            log("感应关锁确认：刷新后关锁状态未知或车况未更新\(isRetry ? "（补发后仍未确认）" : "")")
            if !isRetry, retryLockOnce(generation: generation) { return }
            await notifyLockUnconfirmed(generation: generation,
                                        detail: "感应关锁\(isRetry ? "并补发一次" : "")后未能确认车辆关锁状态，请检查车辆是否已锁好。")
        }
    }

    private func requestNotificationAuthorizationIfNeeded() {
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
        }
    }

    private func notifyLockUnconfirmed(generation: Int, detail: String) async {
        // identifier 带代次：同一次关锁只通知一次，下一次感应关锁重置。
        await postLocalNotification(title: "感应关锁未确认", body: detail,
                                    identifier: "aftermarket-lock-confirm-\(generation)")
    }

    private func postLocalNotification(title: String, body: String, identifier: String) async {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            log("「\(title)」但通知未授权，无法发通知（请在系统设置开启）")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        do {
            try await center.add(request)
            log("已发本地通知：\(title)")
        } catch {
            log("本地通知发送失败：\(error.localizedDescription)")
        }
    }

    /// 离车守护（借鉴简车 + 2026-12-23 误报优化）：感应开启时蓝牙断开，
    /// 不拿断开瞬间的快照直接判定（可能是上锁前旧车况、云端还没更新，
    /// 用户实测车辆已锁熄火仍误报未关锁）；等 5 秒用 App 已有刷新
    /// （AppModel.refresh）重新获取一次车况，确认仍未锁/未熄火才通知，
    /// 已锁熄火不报。期间重连上（回到车边）、感应关闭、手动断开则取消；
    /// 已发出关锁（感应锁状态为已上锁）不报未锁，关锁确认流程在跑时
    /// 不重复报；刷新后快照仍须 5 分钟内新鲜，10 分钟内只报一次。
    private func checkLeaveGuardOnDisconnect() {
        guard proximityEnabled, !userDisconnected, central?.state == .poweredOn else { return }
        guard lockConfirmationTask == nil else {
            log("离车守护：关锁确认进行中，跳过（由确认流程负责提醒）")
            return
        }
        leaveGuardTask?.cancel()
        leaveGuardGeneration += 1
        let generation = leaveGuardGeneration
        log("离车守护：蓝牙已断开，\(Int(leaveGuardRefreshDelay)) 秒后刷新车况再判定是否提醒")
        leaveGuardTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.leaveGuardRefreshDelay ?? 5))
            guard let self, !Task.isCancelled,
                  generation == self.leaveGuardGeneration else { return }
            await self.evaluateLeaveGuardAfterRefresh(generation: generation,
                                                       lastRSSI: Date().timeIntervalSince(self.lastObservedRSSIAt) <= 30
                                                           ? self.lastObservedRSSI : nil)
        }
    }

    private func evaluateLeaveGuardAfterRefresh(generation: Int, lastRSSI: Double?) async {
        defer { if generation == leaveGuardGeneration { leaveGuardTask = nil } }
        guard proximityEnabled, !userDisconnected else {
            log("离车守护：等待期间感应已关闭或手动断开，取消判定")
            return
        }
        guard !isConnected else {
            log("离车守护：等待期间蓝牙已重连（回到车边），取消判定")
            return
        }
        guard lockConfirmationTask == nil else {
            log("离车守护：关锁确认进行中，跳过（由确认流程负责提醒）")
            return
        }
        // 10 分钟节流只限提醒本身，不拦远程补锁：刚提醒过又漏锁一次仍要补。
        let model = AppModel.shared
        guard model.loggedIn, !model.isDemo else {
            log("离车守护：App 未登录真实账号，无法刷新车况确认，不发通知")
            return
        }
        // 重新获取一次车况再判定。refresh 在 isBusy 时直接返回，
        // 故等空闲后重试，最多约 15 秒（与关锁确认同一口径）。
        for attempt in 0..<4 {
            await model.refresh()
            if !model.isBusy { break }
            if attempt < 3 { try? await Task.sleep(for: .seconds(5)) }
            guard generation == leaveGuardGeneration else { return }
        }
        guard generation == leaveGuardGeneration else { return }
        guard !isConnected else {
            log("离车守护：刷新期间蓝牙已重连（回到车边），取消判定")
            return
        }
        let snapshot = model.snapshot
        let age = VehicleDataAge.date(snapshot.updatedAt).map { Date().timeIntervalSince($0) }
        guard let age, age <= 300 else {
            // 车况拿不到新鲜值时不远程补锁（怕发动机状态未知误锁），但断开前
            // 信号已弱且感应状态未上锁时至少通知检查，别静默漏锁。
            if let lastRSSI, lastRSSI <= effectiveUnlockThreshold - weakLockMarginDB,
               proximityLocked != true,
               Date().timeIntervalSince(lastLeaveGuardNotifyAt) > 600 {
                log("离车守护：断开前信号弱（\(Int(lastRSSI)) dBm）且未上锁，但车况未更新（\(snapshotDescription(snapshot))），通知检查")
                lastLeaveGuardNotifyAt = Date()
                await postLocalNotification(
                    title: "离车守护提醒",
                    body: "蓝牙断开前信号已弱，车辆可能未关锁且车况未能更新，请检查车辆。",
                    identifier: "aftermarket-leave-guard-\(Int(Date().timeIntervalSince1970))")
            } else {
                log("离车守护：刷新后车况快照缺失或已过期（\(snapshotDescription(snapshot))），不发通知")
            }
            return
        }
        var problems: [String] = []
        if snapshot.isLocked == false, proximityLocked != true { problems.append("车辆未关锁") }
        if snapshot.isEngineRunning == true { problems.append("发动机未熄火") }
        guard !problems.isEmpty else {
            log("离车守护：刷新后车况正常（\(snapshotDescription(snapshot))），不发通知")
            return
        }
        // 断开补锁兜底（2026-12-26 两次漏锁）：断开前信号已弱到离车程度
        // （≤ 开锁阈值-5，如 -90 时 -95）、刷新确认仍未锁、发动机未发动、
        // 不在开锁宽限期内、期间未重连——蓝牙帧已发不出去，改走远程锁车。
        // 只提醒不补锁的旧口径在这种断开下等于放任未锁，故此处真补锁；
        // 补锁成功（perform 内同步感应状态）不再发提醒，失败才通知检查。
        if snapshot.isLocked == false, proximityLocked != true,
           snapshot.isEngineRunning != true,
           let lastRSSI, lastRSSI <= effectiveUnlockThreshold - weakLockMarginDB,
           Date().timeIntervalSince(lastUnlockSentAt) >= unlockGracePeriod {
            log("离车守护：断开前信号弱（\(Int(lastRSSI)) dBm）、刷新确认仍未关锁，远程补锁（\(snapshotDescription(snapshot))）")
            await model.perform(.lock)
            guard generation == leaveGuardGeneration else { return }
            if proximityLocked == true || model.snapshot.isLocked == true {
                log("离车守护：远程补锁成功，不发通知")
                return
            }
            log("离车守护：远程补锁未成功，转通知检查")
        }
        guard Date().timeIntervalSince(lastLeaveGuardNotifyAt) > 600 else {
            log("离车守护：10 分钟内已提醒过，不重复通知（\(snapshotDescription(snapshot))）")
            return
        }
        lastLeaveGuardNotifyAt = Date()
        let detail = "蓝牙已断开，刷新车况后仍显示\(problems.joined(separator: "、"))，请检查车辆。"
        log("离车守护：\(detail)（\(snapshotDescription(snapshot))）")
        await postLocalNotification(
            title: "离车守护提醒", body: detail,
            identifier: "aftermarket-leave-guard-\(Int(Date().timeIntervalSince1970))")
    }

    /// 快照状态一行描述，供判定日志细化共用。
    private func snapshotDescription(_ snapshot: VehicleSnapshot) -> String {
        let locked = snapshot.isLocked.map { $0 ? "已锁" : "未锁" } ?? "锁状态未知"
        let engine = snapshot.isEngineRunning.map { $0 ? "发动机发动" : "发动机熄火" } ?? "发动机状态未知"
        let age = VehicleDataAge.date(snapshot.updatedAt)
            .map { "车况\(Int(Date().timeIntervalSince($0)))秒前" } ?? "车况时间未知"
        return "\(locked)/\(engine)/\(age)"
    }

    // MARK: 阈值校准向导

    /// 采集约 5 秒 RSSI 多点平均（currentRSSI 本身是 9 点滑动平均，
    /// 再对其采样 5 次取平均，减小单点抖动）。未连接/无数据返回 nil。
    func collectCalibrationRSSI() async -> Double? {
        guard isConnected else { return nil }
        var values: [Double] = []
        for index in 0..<5 {
            if let currentRSSI { values.append(currentRSSI) }
            if index < 4 { try? await Task.sleep(for: .seconds(1)) }
            guard isConnected else { break }
        }
        guard values.count >= 3 else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// 按车门边/走开两处信号算阈值：开锁 = 车门值 - 3，上锁 = 走开值 + 3，
    /// 滞回间隔至少 10 dB。返回 (是否成功, 提示文案)。
    func applyCalibration(doorRSSI: Double, awayRSSI: Double) -> (Bool, String) {
        guard doorRSSI > awayRSSI else {
            return (false, "车门边信号（\(Int(doorRSSI)) dBm）不强于走开处（\(Int(awayRSSI)) dBm），请确认站位后重新记录。")
        }
        let newUnlock = min(max(doorRSSI - 3, -90), -40)
        let newLock = min(max(awayRSSI + 3, -100), -50)
        guard newUnlock - newLock >= 10 else {
            return (false, "两处信号太接近（车门 \(Int(doorRSSI)) / 走开 \(Int(awayRSSI)) dBm），算出的阈值间隔不足 10 dB，容易边缘反复。请走开更远再记录，或手动调滑杆。")
        }
        unlockThreshold = newUnlock
        lockThreshold = newLock
        log("校准完成：车门 \(Int(doorRSSI)) dBm、走开 \(Int(awayRSSI)) dBm → 开锁阈值 \(Int(newUnlock))、上锁阈值 \(Int(newLock)) dBm")
        return (true, "已设置：开锁阈值 \(Int(newUnlock)) dBm，上锁阈值 \(Int(newLock)) dBm。走近/走远各测一次确认。")
    }

    /// 日志导出文本（分享用）：带状态与阈值，方便定位问题。
    var logExportText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines = [
            "蓝牙钥匙感应日志",
            "导出时间：\(formatter.string(from: Date()))",
            "连接状态：\(state.label)",
            "感应模式：\(proximityEnabled ? "开" : "关")，开锁阈值 \(Int(effectiveUnlockThreshold)) dBm，上锁阈值 \(Int(effectiveLockThreshold)) dBm（间隔至少 \(Int(Self.minThresholdGap)) dB）",
            "感应锁状态：\(proximityLocked.map { $0 ? "已上锁" : "已开锁" } ?? "未知")",
            "电瓶电压：\(batteryVoltage.map { String(format: "%.1f V", $0) } ?? "未知")\(batteryVoltageUpdatedAt.map { "（\(formatter.string(from: $0))）" } ?? "")",
            "----",
        ]
        lines.append(contentsOf: logLines)
        return lines.joined(separator: "\n")
    }

    /// 认证握手插入点（未实测）。
    /// 已知存在 RANDOM 特征（6E400004）与蓝牙密码字段，但控制帧不带令牌。
    /// 若车边实测发现连上直接发帧不执行，在此读取 randomUUID 特征并完成握手，
    /// 握手完成前不要把 state 置为 connected。
    private func performHandshakeIfNeeded(peripheral: CBPeripheral, characteristics: [CBCharacteristic]) {
        if let random = characteristics.first(where: { $0.uuid == randomUUID }) {
            peripheral.readValue(for: random)
            log("读取 RANDOM 特征（认证相关，值见日志）")
        }
        // TODO(实测后): 若需要握手，在此实现并等待完成再放行命令。
    }

    private func startRSSIPolling() {
        stopRSSIPolling()
        // DispatchSourceTimer 而非 Timer：后台 runloop 挂起时 Timer 更易停摆；
        // 已连接 + bluetooth-central 下 readRSSI 回调可唤醒 App。
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + rssiPollInterval, repeating: rssiPollInterval)
        timer.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.checkTXWatchdog()
                if self.isConnected { self.peripheral?.readRSSI() }
            }
        }
        timer.resume()
        rssiTimer = timer
    }

    /// 状态帧看门狗：已连接且本连接收到过 TX 状态帧、此后超时无帧，
    /// 判定假连接（peripheral.state 仍显示 connected 的那种），断开走重连。
    /// 10 分钟内已因看门狗重连过则只解除启用不重复断，防盒子推帧周期
    /// 长于超时阈值时断-连循环。仅前台执行：后台感应中收到一帧后
    /// 35 秒无帧就断开重连可能误杀（盒子未必周期推帧），后台跳过不动作，
    /// 回前台后仍无帧才在采样周期里触发前台重连。
    private func checkTXWatchdog() {
        guard UIApplication.shared.applicationState == .active else { return }
        guard isConnected, let peripheral, let lastTXFrameAt else { return }
        let silent = Date().timeIntervalSince(lastTXFrameAt)
        guard silent > txWatchdogTimeout else { return }
        if Date().timeIntervalSince(lastWatchdogReconnectAt) <= 600 {
            log("状态帧看门狗：已 \(Int(silent)) 秒无状态帧，但 10 分钟内已重连过，本连接不再启用看门狗")
            self.lastTXFrameAt = nil
            return
        }
        lastWatchdogReconnectAt = Date()
        watchdogReconnectID = peripheral.identifier
        log("状态帧看门狗：已 \(Int(silent)) 秒未收到盒子状态帧，判定假连接，断开重连")
        central?.cancelPeripheralConnection(peripheral)
        cleanupConnection()
        state = .idle
        scheduleReconnect()
    }

    private func stopRSSIPolling() {
        rssiTimer?.cancel()
        rssiTimer = nil
        rssiSamples.removeAll()
        currentRSSI = nil
        weakLockEdgeFallback = false
        resetProximityCounters()
    }

    private func resetProximityCounters() { nearCount = 0; farCount = 0; weakFarCount = 0 }

    /// 同方向冷却：30 秒内刚发过同方向感应动作则不重发（跨重连保留，时间已持久化）。
    private func isSameDirectionCoolingDown(_ command: Command) -> Bool {
        lastProximityCommand == command
            && Date().timeIntervalSince(lastProximityActionAt) <= proximityCooldown
    }

    private func handleRSSI(_ value: Int) {
        lastObservedRSSI = Double(value)
        lastObservedRSSIAt = Date()
        let previousSample = rssiSamples.last
        let previousShortMedian: Double? = rssiSamples.count >= unlockWindowSamples
            ? rssiSamples.suffix(unlockWindowSamples).sorted()[unlockWindowSamples / 2]
            : nil
        rssiSamples.append(Double(value))
        // 样本留够弱信号持续减弱观察窗（11 点）；其余窗口都取后缀，不受影响。
        let sampleCapacity = max(lockWindowSamples, weakLockTrendWindowSamples)
        if rssiSamples.count > sampleCapacity {
            rssiSamples.removeFirst(rssiSamples.count - sampleCapacity)
        }
        // 开锁用最近 5 点中值（兼作上锁计时的回升取消信号），
        // 上锁用 7 点中值；显示用 9 点平均（校准口径不变）。
        // 中值对单点尖峰/凹陷不敏感，边缘 -90 多来回抖不反转判定；
        // 再加平均值护栏，防双峰波动时中值单独越线。
        func average(last count: Int) -> Double {
            let window = rssiSamples.suffix(count)
            return window.reduce(0, +) / Double(window.count)
        }
        func median(last count: Int) -> Double {
            let window = rssiSamples.suffix(count).sorted()
            let mid = window.count / 2
            return window.count % 2 == 1
                ? window[mid]
                : (window[mid - 1] + window[mid]) / 2
        }
        let unlockMedian = median(last: unlockWindowSamples)
        let unlockAvg = average(last: unlockWindowSamples)
        let lockMedian = median(last: lockWindowSamples)
        let lockAvg = average(last: lockWindowSamples)
        currentRSSI = average(last: 3)  // 显示用 3 点平均，减小滞后（原 9 点变化太慢）
        guard proximityEnabled, isConnected else { return }
        // 突然增强锁存（用户口径）：弱信号区（短窗中值在开锁阈值以下）内
        // 信号突然增强，说明人可能在边缘来回/绕车，本次离车停用 -95
        // 提前上锁，只走边缘感应判定；信号回到开锁区（人回到车边）解除，
        // 下一次离车重新按持续减弱判定。已上锁时不锁存（本次已结束）。
        if unlockMedian >= effectiveUnlockThreshold || proximityLocked == true {
            weakLockEdgeFallback = false
        } else if !weakLockEdgeFallback,
                  let previousSample, let previousShortMedian,
                  previousShortMedian < effectiveUnlockThreshold,
                  (Double(value) - previousSample >= weakLockSuddenRiseDB
                    || unlockMedian - previousShortMedian >= weakLockMedianReboundDB) {
            weakLockEdgeFallback = true
            weakFarCount = 0
            log("感应判定：信号突然增强（\(Int(previousSample)) → \(value) dBm），本次停用弱信号提前上锁，改走边缘感应判定（上锁阈值 \(Int(effectiveLockThreshold)) dBm）")
        }
        // 持续减弱：最近 11 点分三段（首/中/尾各 3 点）平均单调走弱
        // （容 1 dB 噪声）且首尾差 ≥4 dB。只在 -95 附近徘徊不算，
        // 不提前上锁，交给边缘感应判定。
        let trendWindow = Array(rssiSamples.suffix(weakLockTrendWindowSamples))
        var sustainedWeakening = false
        var weakeningDecline: Double = 0
        if trendWindow.count == weakLockTrendWindowSamples {
            func segmentAverage(_ range: Range<Int>) -> Double {
                trendWindow[range].reduce(0, +) / Double(range.count)
            }
            let head = segmentAverage(0..<3)
            let middle = segmentAverage(4..<7)
            let tail = segmentAverage(8..<11)
            weakeningDecline = head - tail
            sustainedWeakening = weakeningDecline >= weakLockTrendDeclineDB
                && middle <= head + 1 && tail <= middle + 1
        }
        // 上锁路径：走远阈值 + 弱信号提前上锁（断开前发帧）+ 断开后远程
        // 补锁兜底。原「断开后重连补发」与阈值上锁重复致锁两次，已删除；
        // 现兜底只在断开前信号已弱、刷新确认仍未锁时远程补锁，不重连补发。
        // 已上锁状态持久化，绝不重发。
        // 判定日志细化（借鉴简车）：触发/跳过都记平滑 RSSI、阈值、命中计数与快照状态，
        // 方便车边调参；被状态/冷却挡下只在命中数刚达标那一次记，不刷屏。
        let trendSamples = Array(rssiSamples.suffix(trendWindowSamples))
        let trendRising = trendSamples.count == trendWindowSamples
            && zip(trendSamples, trendSamples.dropFirst()).allSatisfy { $1 >= $0 }
            && (trendSamples.last ?? -999) - (trendSamples.first ?? 0) >= trendRiseDB
            && (trendSamples.last ?? -999) >= effectiveUnlockThreshold - trendMarginDB
            && unlockMedian >= effectiveUnlockThreshold - 4
        if (unlockMedian >= effectiveUnlockThreshold && unlockAvg >= effectiveUnlockThreshold - 3) || trendRising {
            nearCount += 1; farCount = 0
            guard nearCount >= unlockDebounceSamples else { return }
            let hits = nearCount
            let detail = trendRising && unlockMedian < effectiveUnlockThreshold ? "趋势走近（最新 \(Int(trendSamples.last ?? 0)) dBm 持续上升，中值 \(String(format: "%.1f", unlockMedian))），命中 \(hits)/\(unlockDebounceSamples)" : "中值 \(String(format: "%.1f", unlockMedian)) dBm ≥ 开锁阈值 \(Int(effectiveUnlockThreshold))，命中 \(hits)/\(unlockDebounceSamples)"
            if proximityLocked == false {
                if hits == unlockDebounceSamples {
                    log("感应判定：走近（\(detail)），已是开锁状态，跳过")
                    recordProximitySkip(.unlock, detail: "走近判定命中，已是开锁状态，未重复发送")
                }
                return
            }
            if isSameDirectionCoolingDown(.unlock) {
                if hits == unlockDebounceSamples {
                    log("感应判定：走近（\(detail)），同方向冷却中，跳过")
                    recordProximitySkip(.unlock, detail: "走近判定命中，同方向冷却中，未重复发送")
                }
                return
            }
            resetProximityCounters()
            // 判定（2026-12-22 用户要求）：车已开锁且发动机发动中，不下发开锁。
            // 状态直接取 App 内已有车况（AppModel.snapshot），不另开请求。
            // 车况拿不到/过期则照常发，不因无数据误拦。
            let snapshot = AppModel.shared.snapshot
            if let isLocked = snapshot.isLocked, let engineRunning = snapshot.isEngineRunning {
                let age = VehicleDataAge.date(snapshot.updatedAt)
                    .map { Date().timeIntervalSince($0) }
                if age == nil {
                    log("感应判定：走近（\(detail)），车况时间未知，照常开锁（\(snapshotDescription(snapshot))）")
                } else if let age, age > 300 {
                    log("感应判定：走近（\(detail)），车况过期，照常开锁（\(snapshotDescription(snapshot))）")
                } else if !isLocked && engineRunning {
                    log("感应判定：走近（\(detail)），车辆已开锁且发动机发动中，跳过开锁指令（\(snapshotDescription(snapshot))）")
                    recordProximitySkip(.unlock, detail: "走近判定命中，车辆已开锁且发动机发动中，未发送")
                    proximityLocked = false  // 已是开锁状态，避免反复判定/刷日志
                    return
                }
            } else {
                log("感应判定：走近（\(detail)），App 内无门锁/发动机车况，照常开锁")
            }
            log("感应：走近（\(detail)），自动开锁（\(snapshotDescription(snapshot))）")
            send(.unlock, reason: .proximityThreshold)
        } else if lockMedian <= effectiveLockThreshold, lockAvg <= effectiveLockThreshold + lockAvgMargin {
            // 绕车误上锁防护③：短窗（5 点中值）已回升到上锁阈值 + 8 dB 以上，
            // 说明人回到信号较好处，只是 7 点中值还没爬回来，取消上锁计时。
            if unlockMedian >= effectiveLockThreshold + lockRecoveryMargin {
                if farCount > 0 {
                    log("感应判定：信号回升（短窗中值 \(String(format: "%.1f", unlockMedian)) dBm ≥ 上锁阈值+\(Int(lockRecoveryMargin))），取消上锁计时（已积累 \(farCount)/\(lockDebounceSamples)）")
                }
                resetProximityCounters()
                return
            }
            // 防护②：须持续弱连续 2 次命中（跨度 0.5 秒）才上锁，见参数注释。
            farCount += 1; nearCount = 0
            // 防护①：开锁后宽限期内不发上锁帧（副驾解锁后绕车头到主驾，
            // 遮挡凹陷落在这段时间里），但照常积累命中——拿东西立刻走远时
            // 宽限期一满命中已达标、下一采样即上锁；绕车回升则由③清零。
            let sinceUnlock = Date().timeIntervalSince(lastUnlockSentAt)
            if sinceUnlock < unlockGracePeriod {
                if graceLogShownForUnlockAt != lastUnlockSentAt {
                    graceLogShownForUnlockAt = lastUnlockSentAt
                    log("感应判定：信号变弱（中值 \(String(format: "%.1f", lockMedian)) dBm ≤ 上锁阈值 \(Int(effectiveLockThreshold))），开锁后 \(Int(unlockGracePeriod)) 秒宽限期内暂不上锁，命中照常积累")
                }
                return
            }
            guard farCount >= lockDebounceSamples else { return }
            let hits = farCount
            let detail = "中值 \(String(format: "%.1f", lockMedian)) dBm ≤ 上锁阈值 \(Int(effectiveLockThreshold))，命中 \(hits)/\(lockDebounceSamples)"
            if proximityLocked == true {
                if hits == lockDebounceSamples {
                    log("感应判定：走远（\(detail)），已是上锁状态，跳过")
                    recordProximitySkip(.lock, detail: "走远判定命中，已是上锁状态，未重复发送")
                }
                return
            }
            if isSameDirectionCoolingDown(.lock) {
                if hits == lockDebounceSamples {
                    log("感应判定：走远（\(detail)），同方向冷却中，跳过")
                    recordProximitySkip(.lock, detail: "走远判定命中，同方向冷却中，未重复发送")
                }
                return
            }
            // 发动机守卫（借鉴简车，与开锁判定对称）：新鲜快照显示发动机发动中，
            // 跳过远离上锁（人可能在车边/车内，信号弱不代表离车）。
            // 不置已上锁：发动机熄火后仍走远会重新命中上锁；日志 60 秒节流防刷屏。
            // 车况缺失/过期照常上锁，不因无数据误拦。
            let snapshot = AppModel.shared.snapshot
            let age = VehicleDataAge.date(snapshot.updatedAt)
                .map { Date().timeIntervalSince($0) }
            if snapshot.isEngineRunning == true, let age, age <= 300 {
                resetProximityCounters()
                if Date().timeIntervalSince(lastEngineGuardLogAt) > 60 {
                    lastEngineGuardLogAt = Date()
                    log("感应判定：走远（\(detail)），但发动机发动中，跳过上锁（\(snapshotDescription(snapshot))）")
                    recordProximitySkip(.lock, detail: "走远判定命中，发动机发动中，未发送")
                }
                return
            }
            log("感应：走远（\(detail)），自动上锁（\(snapshotDescription(snapshot))）")
            resetProximityCounters()
            send(.lock, reason: .proximityThreshold)
        } else if proximityLocked != true,
                  !weakLockEdgeFallback,  // 突然增强过：只走边缘感应判定
                  sustainedWeakening,     // 持续减弱才提前，徘徊不提前
                  unlockMedian <= effectiveLockThreshold + weakLockMarginDB,
                  (rssiSamples.last ?? 0) <= unlockMedian + 1 {  // 最新点不在回升中
            // 弱信号提前上锁：信号持续减弱、还没弱到上锁阈值，但已弱到
            // 连接随时会断的程度（见 weakLockMarginDB 注释）。连续命中
            // 才发，宽限期内只积累不发、发动机发动跳过，与阈值上锁同一套守卫。
            weakFarCount += 1; nearCount = 0; farCount = 0
            let sinceUnlock = Date().timeIntervalSince(lastUnlockSentAt)
            if sinceUnlock < unlockGracePeriod { return }
            guard weakFarCount >= weakLockDebounceSamples else { return }
            if isSameDirectionCoolingDown(.lock) { return }
            let snapshot = AppModel.shared.snapshot
            let age = VehicleDataAge.date(snapshot.updatedAt)
                .map { Date().timeIntervalSince($0) }
            if snapshot.isEngineRunning == true, let age, age <= 300 {
                resetProximityCounters()
                if Date().timeIntervalSince(lastEngineGuardLogAt) > 60 {
                    lastEngineGuardLogAt = Date()
                    log("感应判定：信号弱（短窗中值 \(String(format: "%.1f", unlockMedian)) dBm），但发动机发动中，跳过提前上锁（\(snapshotDescription(snapshot))）")
                    recordProximitySkip(.lock, detail: "弱信号判定命中，发动机发动中，未发送")
                }
                return
            }
            log("感应：信号持续减弱（近 5 秒减弱 \(String(format: "%.1f", weakeningDecline)) dB）至 \(String(format: "%.1f", unlockMedian)) dBm（上锁阈值 \(Int(effectiveLockThreshold))，蓝牙可能直接断开），提前自动上锁（\(snapshotDescription(snapshot))）")
            resetProximityCounters()
            send(.lock, reason: .proximityThreshold)
        } else {
            resetProximityCounters()  // 滞回区内不动作
        }
    }

    private func cleanupConnection() {
        stopRSSIPolling()
        lastTXFrameAt = nil  // 看门狗随连接解除，下个连接收到状态帧后重新启用
        connectionWatchdogTask?.cancel()
        connectionWatchdogTask = nil
        connectAttemptStartedAt = nil
        discoveryAttempts = 0
        peripheral = nil
        rxCharacteristic = nil
    }

    private func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logLines.append("[\(formatter.string(from: Date()))] \(message)")
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

extension AftermarketBoxKeyService: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn:
                if self.isConnectingState { self.refreshStatus() }
                else if self.proximityEnabled || self.state == .bluetoothOff || self.state == .idle { self.scanOrReconnect() }
            case .poweredOff, .unauthorized, .unsupported:
                self.cleanupConnection()  // 清信号/外设，避免蓝牙关了还挂旧状态
                self.state = .bluetoothOff
                self.log("蓝牙不可用：\(central.state.rawValue)")
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        Task { @MainActor in
            self.log("状态恢复：\(restored.count) 个外设")
            for p in restored {
                self.knownPeripheralID = p.identifier
                p.delegate = self
                self.peripheral = p
                if p.state == .connected {
                    self.state = .connecting(p.name ?? self.namePrefix)
                    self.connectAttemptStartedAt = Date()
                    self.discoveryAttempts = 0
                    if let cached = self.cachedCharacteristics(p),
                       self.markReady(peripheral: p, characteristics: cached) {
                        // 缓存特征直接就绪
                    } else {
                        self.startDiscovery(p)
                        self.scheduleConnectionWatchdog(for: p.identifier)
                    }
                } else if self.proximityEnabled || self.autoReconnect {
                    self.beginConnectAttempt(p)
                    central.connect(p, options: [CBConnectPeripheralOptionNotifyOnConnectionKey: true,
                                                 CBConnectPeripheralOptionNotifyOnDisconnectionKey: true])
                }
            }
            if restored.isEmpty, self.proximityEnabled { self.scanOrReconnect() }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        Task { @MainActor in
            let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
            guard name.hasPrefix(self.namePrefix) else { return }
            self.log("发现设备 \(name)，RSSI \(RSSI)")
            central.stopScan()
            self.knownPeripheralID = peripheral.identifier
            self.peripheral = peripheral
            peripheral.delegate = self
            self.beginConnectAttempt(peripheral)
            central.connect(peripheral, options: nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            if let current = self.peripheral, current !== peripheral { return }
            self.peripheral = peripheral
            peripheral.delegate = self
            self.knownPeripheralID = peripheral.identifier
            self.state = .connecting(peripheral.name ?? self.namePrefix)
            self.connectAttemptStartedAt = Date()  // 发现阶段重新计时
            self.discoveryAttempts = 0
            self.log("已连接，正在发现服务…")
            if let cached = self.cachedCharacteristics(peripheral),
               self.markReady(peripheral: peripheral, characteristics: cached) {
                return
            }
            self.startDiscovery(peripheral)
            self.scheduleConnectionWatchdog(for: peripheral.identifier)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            // 看门狗主动取消卡死连接的回调：失败已在取消时计过，不重复计，
            // 重连已另行安排。
            if self.intentionalCancelID == peripheral.identifier {
                self.intentionalCancelID = nil
                return
            }
            // 过期回调（旧外设）不能清掉新连接的状态。
            if let current = self.peripheral, current !== peripheral { return }
            self.consecutiveConnectFailures += 1
            self.state = .error(error?.localizedDescription ?? "连接失败")
            self.log("连接失败（连续第 \(self.consecutiveConnectFailures) 次）：\(error?.localizedDescription ?? "未知")")
            self.cleanupConnection()
            // 连接失败（如后台挂起被系统取消）：重新挂起直连等待，
            // 连续失败达上限由 scheduleReconnect 转低频待命。
            self.scheduleReconnect()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            // 看门狗主动断开的重连已在 checkTXWatchdog 安排，这里只消费回调。
            if self.watchdogReconnectID == peripheral.identifier {
                self.watchdogReconnectID = nil
                return
            }
            // 连接看门狗主动取消的回调：失败已在取消时计过，不重复计，
            // 重连已另行安排。
            if self.intentionalCancelID == peripheral.identifier {
                self.intentionalCancelID = nil
                return
            }
            if let current = self.peripheral, current !== peripheral { return }
            let wasConnected = self.isConnected
            self.log("连接断开\(error.map { "：\($0.localizedDescription)" } ?? "")")
            // 上锁靠走远阈值/弱信号提前上锁在断开前发帧；断开后离车守护
            // 5 秒后刷新车况，断开前信号已弱且仍未锁则远程补锁兜底，
            // 补不成才通知。不做重连补发（曾致离车锁两次）。
            if wasConnected { self.checkLeaveGuardOnDisconnect() }
            if error != nil { self.consecutiveConnectFailures += 1 }
            self.cleanupConnection()
            self.scheduleReconnect()
        }
    }
}

extension AftermarketBoxKeyService: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let current = self.peripheral, current !== peripheral { return }
            if let error {
                // 此前只置 error 就停：页面卡在错误/连接中且不自愈。
                self.log("发现服务失败：\(error.localizedDescription)")
                if self.discoveryAttempts < 3 {
                    self.startDiscovery(peripheral, allServices: self.discoveryAttempts >= 2)
                    self.scheduleConnectionWatchdog(for: peripheral.identifier)
                } else {
                    self.cancelAndReconnect(peripheral, reason: "发现服务多次失败")
                }
                return
            }
            let matched = (peripheral.services ?? []).filter { $0.uuid == self.serviceUUID }
            guard !matched.isEmpty else {
                // 按 UUID 过滤发现为空时此前无任何处理，永久卡「连接中」。
                self.log("未发现盒子服务（第 \(self.discoveryAttempts) 次）")
                if self.discoveryAttempts < 3 {
                    self.startDiscovery(peripheral, allServices: self.discoveryAttempts >= 2)
                    self.scheduleConnectionWatchdog(for: peripheral.identifier)
                } else {
                    self.cancelAndReconnect(peripheral, reason: "多次未发现盒子服务")
                }
                return
            }
            for service in matched {
                peripheral.discoverCharacteristics([self.rxUUID, self.txUUID, self.randomUUID], for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        Task { @MainActor in
            if let current = self.peripheral, current !== peripheral { return }
            if let error {
                self.log("发现特征失败：\(error.localizedDescription)")
                if self.discoveryAttempts < 3 {
                    self.startDiscovery(peripheral, allServices: self.discoveryAttempts >= 2)
                    self.scheduleConnectionWatchdog(for: peripheral.identifier)
                } else {
                    self.cancelAndReconnect(peripheral, reason: "发现特征多次失败")
                }
                return
            }
            let characteristics = service.characteristics ?? []
            guard self.markReady(peripheral: peripheral, characteristics: characteristics) else {
                self.log("未找到 RX 特征（第 \(self.discoveryAttempts) 次）")
                if self.discoveryAttempts < 3 {
                    self.startDiscovery(peripheral, allServices: self.discoveryAttempts >= 2)
                    self.scheduleConnectionWatchdog(for: peripheral.identifier)
                } else {
                    self.cancelAndReconnect(peripheral, reason: "多次未找到 RX 特征")
                }
                return
            }
            // 2410 是认证帧不是状态查询，认证不强制（2026-12-22 实测），连接后不发
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        Task { @MainActor in
            if let error {
                self.log("读取失败：\(error.localizedDescription)")
                return
            }
            guard let data = characteristic.value else { return }
            if characteristic.uuid == self.randomUUID {
                self.log("RANDOM 值：\(Self.hex(data))")
            } else if characteristic.uuid == self.txUUID {
                self.lastTXFrameAt = Date()  // 状态帧看门狗计时点
                self.log("收到响应：\(Self.hex(data))")
                self.describeResponse(data)
            } else {
                self.log("收到响应：\(Self.hex(data))")
                self.describeResponse(data)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didWriteValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        Task { @MainActor in
            if let error {
                self.log("写入失败：\(error.localizedDescription)")
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        Task { @MainActor in
            if let error {
                // 此前静默吞掉：已断线时 RSSI 一直报错、信号为空，
                // state 却还挂着「已连接」。报错即复核真实状态。
                self.log("读取信号失败：\(error.localizedDescription)，刷新连接状态")
                self.refreshStatus()
            } else {
                self.handleRSSI(RSSI.intValue)
            }
        }
    }

    /// 解析盒子状态帧电瓶电压：28 字节、帧头尾 0x24、命令字 0x2C，
    /// bytes[14] 为电压×10（如 125 = 12.5V、150 = 15.0V）。
    private func parseBatteryVoltage(_ bytes: [UInt8]) {
        guard bytes.count == 28, bytes[0] == 0x24, bytes[1] == 0x2C, bytes[27] == 0x24 else { return }
        let voltage = Double(bytes[14]) / 10.0
        guard (5.0 ... 20.0).contains(voltage) else { return }
        let changed = batteryVoltage.map { abs($0 - voltage) >= 0.05 } ?? true
        batteryVoltage = voltage
        batteryVoltageUpdatedAt = Date()
        UserDefaults.standard.set(voltage, forKey: "aftermarket.battery.voltage")
        UserDefaults.standard.set(batteryVoltageUpdatedAt!.timeIntervalSince1970,
                                  forKey: "aftermarket.battery.updatedAt")
        BatteryHistory.shared.record(voltage: voltage, at: batteryVoltageUpdatedAt!)
        if changed {
            log(String(format: "电瓶电压：%.1f V", voltage))
        }
    }

    private func describeResponse(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, bytes[0] == 0x24 else {
            log("响应帧头异常（期望 0x24）")
            return
        }
        log(String(format: "响应命令字：0x%02X，长度 %d 字节", bytes[1], bytes.count))
        parseBatteryVoltage(bytes)
    }
}
