import SwiftUI

/// 后装蓝牙钥匙盒子控制页。入口建议挂在现有功能/设置页的 NavigationLink，
/// 或作为新 Tab；本文件不依赖工程内其它类型，可直接加入 CheryControl target。
struct AftermarketBoxKeyView: View {
    @ObservedObject private var service = AftermarketBoxKeyService.shared

    private let primaryCommands: [AftermarketBoxKeyService.Command] =
        [.unlock, .lock, .trunk, .findCar, .windowsUp, .windowsDown]
    private let secondaryCommands: [AftermarketBoxKeyService.Command] =
        [.startEngine, .stopEngine, .leftDoor, .rightDoor, .queryStatus]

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
                Toggle("写入方式 withResponse", isOn: $service.writeWithResponse)
                Toggle("断线自动重连", isOn: $service.autoReconnect)
                Text("写类型未实测：开锁无反应时切换此开关再试。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
                    Toggle("断开自动上锁（重连补发）", isOn: $service.lockOnDisconnect)
                    Text("校准：站在想开锁的距离看当前信号，开锁阈值设为该值附近；走远到想上锁的距离同理。开锁阈值必须强于（大于）上锁阈值。默认 -65 / -85 dBm 待实测。")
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
                ForEach(secondaryCommands) { command in
                    Button(command.title) { service.send(command) }
                        .disabled(!service.isConnected)
                }
            }

            Section("响应日志") {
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
        .navigationTitle("蓝牙钥匙")
        .onAppear { service.start() }
    }
}
