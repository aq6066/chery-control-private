import Foundation
import CoreBluetooth
import Combine
import UIKit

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
    @Published var autoReconnect: Bool = true

    // MARK: 感应模式（RSSI 自动开锁/上锁）
    // 默认阈值：掌车帝静态材料未找到档位数值，取开锁 -65 / 上锁 -85 dBm，
    // 须车边用设置页实时 RSSI 校准。滞回（开锁强于上锁）+ 防抖 + 冷却防反复开关。
    @Published var proximityEnabled: Bool = UserDefaults.standard.bool(forKey: "aftermarket.proximity.enabled") {
        didSet { UserDefaults.standard.set(proximityEnabled, forKey: "aftermarket.proximity.enabled")
                 if proximityEnabled { start() } ; resetProximityCounters() }
    }
    @Published var unlockThreshold: Double = (UserDefaults.standard.object(forKey: "aftermarket.proximity.unlockRSSI") as? Double) ?? -65 {
        didSet { UserDefaults.standard.set(unlockThreshold, forKey: "aftermarket.proximity.unlockRSSI") }
    }
    @Published var lockThreshold: Double = (UserDefaults.standard.object(forKey: "aftermarket.proximity.lockRSSI") as? Double) ?? -85 {
        didSet { UserDefaults.standard.set(lockThreshold, forKey: "aftermarket.proximity.lockRSSI") }
    }
    @Published var lockOnDisconnect: Bool = UserDefaults.standard.bool(forKey: "aftermarket.proximity.lockOnDisconnect") {
        didSet { UserDefaults.standard.set(lockOnDisconnect, forKey: "aftermarket.proximity.lockOnDisconnect") }
    }
    /// 当前 RSSI（滑动平均后），nil = 未连接/未读到。设置页实时显示供校准。
    @Published private(set) var currentRSSI: Double?
    /// 感应状态机记录的锁状态，避免重复发帧。nil = 未知（首次满足条件即发）。
    @Published private(set) var proximityLocked: Bool?

    private var rssiSamples: [Double] = []
    private var rssiTimer: DispatchSourceTimer?
    private var nearCount = 0      // 连续满足开锁条件的采样数
    private var farCount = 0       // 连续满足上锁条件的采样数
    private var lastProximityActionAt: Date = .distantPast
    private var pendingLockOnReconnect = false
    private let proximityDebounceSamples = 3   // 1 秒采样 × 3 ≈ 持续 3 秒
    private let proximityCooldown: TimeInterval = 10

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

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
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
        if central?.state == .poweredOn { scanOrReconnect() }
    }

    /// 优先直连已知盒子（后台可用：connect 挂起等待设备出现，出现即唤醒 App），
    /// 没有已知设备才扫描。
    func scanOrReconnect() {
        guard let central, central.state == .poweredOn else {
            state = .bluetoothOff
            return
        }
        if isConnected { return }
        userDisconnected = false
        if let id = knownPeripheralID,
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            peripheral = known
            known.delegate = self
            state = .connecting(known.name ?? namePrefix)
            log("直连已知盒子（后台挂起等待出现）…")
            central.connect(known, options: [CBConnectPeripheralOptionNotifyOnConnectionKey: true,
                                              CBConnectPeripheralOptionNotifyOnDisconnectionKey: true])
            return
        }
        scan()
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

    /// 进后台：若感应开启且未连接，切到后台可用的直连挂起/服务 UUID 扫描；
    /// 回前台同理确保扫描/连接在跑。
    private func observeAppState() {
        let center = NotificationCenter.default
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.willEnterForegroundNotification] {
            backgroundObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.proximityEnabled, !self.userDisconnected, !self.isConnected,
                          self.central?.state == .poweredOn else { return }
                    self.central?.stopScan()
                    self.scanOrReconnect()
                }
            })
        }
    }

    func disconnect() {
        userDisconnected = true
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        cleanupConnection()
        state = .idle
        log("已断开")
    }

    func send(_ command: Command) {
        guard let peripheral, let rxCharacteristic, isConnected else {
            log("未连接，无法发送「\(command.title)」")
            return
        }
        // 官方 App 有防抖，细节未逆；这里取 400ms。
        let now = Date()
        guard now.timeIntervalSince(lastCommandAt) > 0.4 else {
            log("发送过快，已忽略「\(command.title)」")
            return
        }
        lastCommandAt = now
        if command == .lock { proximityLocked = true }
        if command == .unlock { proximityLocked = false }
        let data = Data(command.frame)
        let type: CBCharacteristicWriteType = .withoutResponse // 官方恒 withoutResponse，实测直发成功
        peripheral.writeValue(data, for: rxCharacteristic, type: type)
        log("发送 \(command.title)：\(Self.hex(data))")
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
        timer.schedule(deadline: .now() + 1, repeating: 1.0)
        timer.setEventHandler { [weak self] in
            Task { @MainActor in self?.peripheral?.readRSSI() }
        }
        timer.resume()
        rssiTimer = timer
    }

    private func stopRSSIPolling() {
        rssiTimer?.cancel()
        rssiTimer = nil
        rssiSamples.removeAll()
        currentRSSI = nil
        resetProximityCounters()
    }

    private func resetProximityCounters() { nearCount = 0; farCount = 0 }

    private func handleRSSI(_ value: Int) {
        rssiSamples.append(Double(value))
        if rssiSamples.count > 5 { rssiSamples.removeFirst(rssiSamples.count - 5) }
        let avg = rssiSamples.reduce(0, +) / Double(rssiSamples.count)
        currentRSSI = avg
        guard proximityEnabled, isConnected else { return }
        // 重连后待上锁：信号仍弱才补发，信号强说明人还在车边，取消。
        if pendingLockOnReconnect {
            pendingLockOnReconnect = false
            if avg <= lockThreshold, proximityLocked != true {
                log("感应：重连后信号仍弱（\(Int(avg)) dBm），补发上锁")
                lastProximityActionAt = Date()
                send(.lock)
            }
            return
        }
        guard Date().timeIntervalSince(lastProximityActionAt) > proximityCooldown else { return }
        if avg >= unlockThreshold {
            nearCount += 1; farCount = 0
            if nearCount >= proximityDebounceSamples, proximityLocked != false {
                log("感应：走近（\(Int(avg)) dBm ≥ \(Int(unlockThreshold))），自动开锁")
                lastProximityActionAt = Date(); resetProximityCounters()
                send(.unlock)
            }
        } else if avg <= lockThreshold {
            farCount += 1; nearCount = 0
            if farCount >= proximityDebounceSamples, proximityLocked != true {
                log("感应：走远（\(Int(avg)) dBm ≤ \(Int(lockThreshold))），自动上锁")
                lastProximityActionAt = Date(); resetProximityCounters()
                send(.lock)
            }
        } else {
            resetProximityCounters()  // 滞回区内不动作
        }
    }

    private func cleanupConnection() {
        stopRSSIPolling()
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
                if self.proximityEnabled || self.state == .bluetoothOff || self.state == .idle { self.scanOrReconnect() }
            case .poweredOff, .unauthorized, .unsupported:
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
                    p.discoverServices([self.serviceUUID])
                } else if self.proximityEnabled || self.autoReconnect {
                    self.state = .connecting(p.name ?? self.namePrefix)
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
            self.state = .connecting(name)
            central.connect(peripheral, options: nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.knownPeripheralID = peripheral.identifier
            self.log("已连接，正在发现服务…")
            peripheral.discoverServices([self.serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.state = .error(error?.localizedDescription ?? "连接失败")
            self.log("连接失败：\(error?.localizedDescription ?? "未知")")
            self.cleanupConnection()
            // 连接失败（如后台挂起被系统取消）且感应开启：重新挂起直连等待。
            if self.proximityEnabled, !self.userDisconnected { self.scanOrReconnect() }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.log("连接断开\(error.map { "：\($0.localizedDescription)" } ?? "")")
            // 断开后无法再发帧上锁：标记待办，重连且信号仍弱时补发（见 handleRSSI）。
            // 真正可靠的上锁靠走远阈值在断开前触发。
            if self.proximityEnabled, self.lockOnDisconnect, self.proximityLocked == false, !self.userDisconnected {
                self.pendingLockOnReconnect = true
                self.log("感应：断开时未上锁，已标记重连补锁")
            }
            self.cleanupConnection()
            if (self.autoReconnect || self.proximityEnabled) && !self.userDisconnected {
                self.scanOrReconnect()
            } else {
                self.state = .idle
            }
        }
    }
}

extension AftermarketBoxKeyService: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error {
                self.state = .error(error.localizedDescription)
                return
            }
            for service in peripheral.services ?? [] where service.uuid == self.serviceUUID {
                peripheral.discoverCharacteristics([self.rxUUID, self.txUUID, self.randomUUID], for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        Task { @MainActor in
            if let error {
                self.state = .error(error.localizedDescription)
                return
            }
            let characteristics = service.characteristics ?? []
            for characteristic in characteristics {
                if characteristic.uuid == self.rxUUID {
                    self.rxCharacteristic = characteristic
                } else if characteristic.uuid == self.txUUID {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            }
            guard self.rxCharacteristic != nil else {
                self.state = .error("未找到 RX 特征")
                return
            }
            self.performHandshakeIfNeeded(peripheral: peripheral, characteristics: characteristics)
            self.state = .connected(peripheral.name ?? self.namePrefix)
            self.log("就绪，可发送命令")
            self.startRSSIPolling()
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
            if error == nil { self.handleRSSI(RSSI.intValue) }
        }
    }

    private func describeResponse(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, bytes[0] == 0x24 else {
            log("响应帧头异常（期望 0x24）")
            return
        }
        log(String(format: "响应命令字：0x%02X，长度 %d 字节（状态字节含义待实测）", bytes[1], bytes.count))
    }
}
