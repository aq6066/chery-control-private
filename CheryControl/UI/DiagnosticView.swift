import SwiftUI
import UIKit

struct DiagnosticView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var enabled = DiagnosticLog.shared.isEnabled
    @State private var redacts = DiagnosticLog.shared.redacts
    @State private var status = DiagnosticLog.shared.status
    @State private var share: DiagnosticExport?
    @State private var lastExport: URL?
    @State private var message: String?
    @State private var confirmingClear = false
    @State private var sniffReport: SniffReport?
    @State private var sniffing = false
    @State private var sniffStatus = ""

    var body: some View {
        Form {
            #if DIST_BUILD
            distSections
            #else
            devSections
            #endif
            if let message { Section { Text(message).foregroundStyle(.orange) } }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(StudioTheme(scheme: colorScheme).background)
        .onChange(of: enabled) { _, _ in configure() }
        .onChange(of: redacts) { _, _ in configure() }
        .onAppear { status = DiagnosticLog.shared.status }
        .confirmationDialog(clearTitle, isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清空记录", role: .destructive) {
                do { try DiagnosticLog.shared.clear(); status = DiagnosticLog.shared.status; message = nil }
                catch { message = "清空失败，请解锁设备后重试。" }
            }
        }
        .sheet(item: $share, onDismiss: {
            if let lastExport { try? FileManager.default.removeItem(at: lastExport) }
            lastExport = nil
        }) { item in DiagnosticShareSheet(url: item.url) }
        .sheet(item: $sniffReport) { report in SniffReportSheet(text: report.text) }
    }

    // MARK: - 发行版：给用户看的「问题反馈」

    /// 发行版不出现「诊断模式」这种工程词，也不让用户先开开关再复现——
    /// 记录一直在跑，遇到问题直接导出。内容只有：版本、时间、失败环节、
    /// 第几次失败、信号强弱，不含账号、密码、报文。
    @ViewBuilder
    private var distSections: some View {
        Section {
            Text("遇到打不开、连不上、反复重试的情况，把下面这份记录发给我，就能对上时间点定位问题。")
            Text("记录一直开着，不用专门去复现。里面只有版本、时间和失败环节，不会包含账号或密码。")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            Button { export(redacted: true) } label: {
                Label("导出诊断记录", systemImage: "square.and.arrow.up")
            }
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
        Section {
            Button("清空本机记录", role: .destructive) { confirmingClear = true }
            Text("只删这台手机上的记录，不影响钥匙和其他设置。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - 调试包：完整诊断

    @ViewBuilder
    private var devSections: some View {
        Section {
            Toggle("诊断模式", isOn: $enabled)
            Toggle("日志脱敏", isOn: $redacts)
            Text(redacts ? "默认隐藏密码、验证码、令牌、手机号、完整 VIN 和位置等信息。" : "未脱敏日志可能包含登录令牌、刷新令牌和车辆隐私信息，持有者可能访问账号。请仅分享给你信任的分析人员。")
                .font(.caption).foregroundStyle(redacts ? Color.secondary : Color.orange)
        }
        Section("记录范围") {
            Text("开启后记录车辆接口请求与响应、状态码、耗时、网络错误、车控触发和回执，以及版本更新请求。请求不会因诊断模式而重发。")
            Text("加密请求会尽可能解析后记录；单条超过 128 KB 的内容和安装包二进制仅保留摘要。已经脱敏的历史内容无法还原，关闭模式后停止新增日志。")
                .font(.caption).foregroundStyle(.secondary)
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
        Section("分享给开发者") {
            Button { export(redacted: true) } label: { Label("导出脱敏日志", systemImage: "square.and.arrow.up") }
            Button { export(redacted: false) } label: { Label("导出未脱敏日志", systemImage: "doc.badge.exclamationmark") }
                .tint(.orange)
            Text("日志只保存在本机，不会自动上传。若曾关闭脱敏，建议分享时选择“导出脱敏日志”重新脱敏。")
                .font(.caption).foregroundStyle(.secondary)
            Button("清空本机日志", role: .destructive) { confirmingClear = true }
        }
    }

    // MARK: - 广播采样

    /// 面向「蓝牙连不上、又被要求输入配对码」这一类问题。
    /// 只被动接收广播，不连接、不配对、不写特征，所以放在发行版里也不会改变车端状态。
    @ViewBuilder
    private var sniffSection: some View {
        #if BLUETOOTH_KEYS_ENABLED
        Section("车端广播采样") {
            Button {
                startSniff()
            } label: {
                Label(sniffing ? "正在接收广播…" : "抓一次车端广播（站在车边，约 6 秒）",
                      systemImage: "antenna.radiowaves.left.and.right")
            }
            .disabled(sniffing)
            Button {
                startSniff(seconds: 120)
            } label: {
                Label(sniffing ? "正在接收广播…" : "连续记录 2 分钟（用来和官方显示的码对时）",
                      systemImage: "timer")
            }
            .disabled(sniffing)
            Text("只接收车端广播，不连接、不配对、不发任何指令，不会改变车上的状态。\n长记录用法：先在另一台手机上点开它，再打开官方 App 连车。官方页面会显示一串 6 位数，把它连同这份记录一起发我，就能确定码是从哪条广播算出来的。")
                .font(.caption).foregroundStyle(.secondary)
            if !sniffStatus.isEmpty {
                Text(sniffStatus).font(.caption).foregroundStyle(.orange)
            }
        }
        #endif
    }

    private func startSniff(seconds: TimeInterval = 6) {
        #if BLUETOOTH_KEYS_ENABLED
        sniffing = true
        sniffStatus = seconds > 10
            ? "正在连续记录，别锁屏、别离开车边；这期间去另一台手机上打开官方 App 连车。"
            : "正在接收，站在车边 3 米内，过程中别锁屏。"
        BroadcastSniffer.shared.sniff(seconds: seconds) { text in
            sniffing = false
            sniffStatus = ""
            sniffReport = SniffReport(text: text)
        }
        #endif
    }

    private var title: String {
        #if DIST_BUILD
        return "问题反馈"
        #else
        return "诊断模式"
        #endif
    }

    private var clearTitle: String {
        #if DIST_BUILD
        return "清空本机诊断记录？"
        #else
        return "清空本机诊断日志？"
        #endif
    }

    private func configure() {
        DiagnosticLog.shared.configure(enabled: enabled, redacts: redacts)
        status = DiagnosticLog.shared.status
    }
    private func export(redacted: Bool) {
        do {
            let url = try DiagnosticLog.shared.export(redacted: redacted)
            lastExport = url; share = DiagnosticExport(url: url); message = nil
        } catch { message = "导出日志失败，请检查存储空间后重试。" }
        status = DiagnosticLog.shared.status
    }
}
private struct DiagnosticExport: Identifiable { let id = UUID(); let url: URL }
private struct SniffReport: Identifiable { let id = UUID(); let text: String }

private struct SniffReportSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("广播采样结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
    }
}
private struct DiagnosticShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
