import SwiftUI

/// 后装蓝牙钥匙盒子控制页。入口建议挂在现有功能/设置页的 NavigationLink，
/// 或作为新 Tab；本文件不依赖工程内其它类型，可直接加入 CheryControl target。
struct AftermarketBoxKeyView: View {
    @ObservedObject private var service = AftermarketBoxKeyService.shared
    @State private var doorRSSI: Double?
    @State private var awayRSSI: Double?
    @State private var calibrating = false
    @State private var calibrationMessage: String?

    private let primaryCommands: [AftermarketBoxKeyService.Command] = [.unlock, .lock]

    private var batteryVoltageCaption: String {
        guard let updatedAt = service.batteryVoltageUpdatedAt else { return "连上盒子后显示" }
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(updatedAt) ? "HH:mm:ss" : "MM-dd HH:mm"
        return service.isConnected ? "实时 · \(formatter.string(from: updatedAt))"
                                   : "上次 · \(formatter.string(from: updatedAt))"
    }

    private func recordCalibration(isDoor: Bool) {
        calibrating = true
        calibrationMessage = "正在采集信号（约 5 秒），请保持站位…"
        Task {
            let value = await service.collectCalibrationRSSI()
            calibrating = false
            guard let value else {
                calibrationMessage = "采集失败：未连接盒子或信号数据不足，请连上后重试。"
                return
            }
            if isDoor { doorRSSI = value } else { awayRSSI = value }
            calibrationMessage = "\(isDoor ? "车门边" : "走开处")信号已记录：\(Int(value)) dBm"
        }
    }

    var body: some View {
        List {
            Section("连接状态") {
                HStack {
                    Circle()
                        .fill(service.isConnected ? Color.green : Color.gray)
                        .frame(width: 10, height: 10)
                    Text(service.state.label)
                    Spacer()
                    if service.isConnected {
                        Button("断开") { service.disconnect() }
                    } else {
                        Button("扫描连接") { service.start() }
                    }
                }
                Button {
                    service.refreshStatus()
                } label: {
                    Label("刷新状态", systemImage: "arrow.clockwise")
                }
                HStack {
                    Label("电瓶电压", systemImage: "car.batteryblock")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(service.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "—")
                            .monospacedDigit()
                        Text(batteryVoltageCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle("断线自动重连", isOn: $service.autoReconnect)
            }

            Section("感应模式") {
                Toggle("走近开锁 / 走远上锁", isOn: $service.proximityEnabled)
                if service.proximityEnabled {
                    HStack {
                        Text("当前信号")
                        Spacer()
                        Text(service.currentRSSI.map { "\(Int($0)) dBm" } ?? "未连接")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("锁状态（感应记录）")
                        Spacer()
                        Text(service.proximityLocked.map { $0 ? "已上锁" : "已开锁" } ?? "未知")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading) {
                        Text("开锁阈值：\(Int(service.unlockThreshold)) dBm（越接近 0 越近才开）")
                        Slider(value: $service.unlockThreshold, in: -90 ... -40, step: 1)
                    }
                    VStack(alignment: .leading) {
                        Text("上锁阈值：\(Int(service.lockThreshold)) dBm（越小走得越远才锁）")
                        Slider(value: $service.lockThreshold, in: -100 ... -50, step: 1)
                    }
                    Text("后台使用：感应开关保持开启，首次在前台连上一次（记住盒子后后台直连等待）；不要上滑杀掉 App，杀掉后感应必停（iOS 限制）；锁屏/切后台可正常感应。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("校准：站在想开锁的距离看当前信号，开锁阈值设为该值附近；走远到想上锁的距离同理。上锁阈值至少比开锁低 8 dB，拖动时自动修正；判定用中值平滑加连续确认，边缘信号来回抖不频繁开关锁，拿东西快速离车也能上锁。默认 -65 / -85 dBm 待实测。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Divider()
                    Text("阈值校准向导").font(.subheadline.bold())
                    HStack {
                        Button(doorRSSI.map { "车门边已记录 \(Int($0)) dBm" } ?? "站车门边记录") {
                            recordCalibration(isDoor: true)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!service.isConnected || calibrating)
                        Button(awayRSSI.map { "走开已记录 \(Int($0)) dBm" } ?? "走开记录") {
                            recordCalibration(isDoor: false)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!service.isConnected || calibrating)
                    }
                    Button("按记录自动设置阈值") {
                        guard let doorRSSI, let awayRSSI else { return }
                        calibrationMessage = service.applyCalibration(doorRSSI: doorRSSI, awayRSSI: awayRSSI).1
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(doorRSSI == nil || awayRSSI == nil || calibrating)
                    if let calibrationMessage {
                        Text(calibrationMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text("先站车门边点记录，再走开到想上锁的距离点记录，最后自动设置（开锁=车门值-3，上锁=走开值+3，间隔至少 10 dB）。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("盒子控制") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                          spacing: 12) {
                    ForEach(primaryCommands) { command in
                        Button(command.title) { service.send(command) }
                            .buttonStyle(.borderedProminent)
                            .disabled(!service.isConnected)
                    }
                }
            }
        }
        .navigationTitle("蓝牙钥匙")
        .onAppear {
            // 先以 peripheral.state 为准纠正 stale 显示，再按原行为确保连接在跑。
            service.refreshStatus()
            service.start()
        }
    }
}

/// 蓝牙钥匙感应日志区（只在「我的」页日志页显示）。
struct AftermarketBoxKeyLogSection: View {
    var title: String = "蓝牙钥匙感应日志"
    @ObservedObject private var service = AftermarketBoxKeyService.shared

    var body: some View {
        Section(title) {
            ShareLink(item: service.logExportText) {
                Label("导出日志", systemImage: "square.and.arrow.up")
            }
            .disabled(service.logLines.isEmpty)
            if service.logLines.isEmpty {
                Text("暂无日志").foregroundStyle(.secondary)
            } else {
                ForEach(Array(service.logLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// 「我的」页入口点开的独立日志页。
struct AftermarketBoxKeyLogView: View {
    var body: some View {
        List {
            AftermarketBoxKeyLogSection()
        }
        .navigationTitle("蓝牙钥匙感应日志")
        .navigationBarTitleDisplayMode(.inline)
    }
}
