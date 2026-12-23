import SwiftUI
import UIKit

@MainActor
struct AppUpdateView: View {
    @EnvironmentObject var service: AppUpdateService
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var sharedPackage: SharedUpdatePackage?

    var body: some View {
        Form {
            Section("当前安装") {
                LabeledContent("版本", value: "\(service.currentVersion)（build \(service.currentBuild)）")
                    .accessibilityIdentifier("appUpdateCurrentVersion")
                Text("启动时静默检查，也可手动检查；下载更新包后需自行签名安装。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("当前版本更新内容") {
                Text(InstalledReleaseNotes.text).font(.callout).textSelection(.enabled)
                    .accessibilityIdentifier("appUpdateInstalledNotes")
            }
            if service.isDemo {
                Section {
                    Text("演示样例：点按检查后查看固定版本信息，不连接服务器，不能下载。")
                        .font(.callout).foregroundStyle(.orange)
                        .accessibilityIdentifier("appUpdateDemoNotice")
                }
            }
            Section {
                Button(action: service.check) {
                    HStack {
                        if case .checking = service.state { ProgressView() }
                        Text("检查更新")
                    }
                }
                .disabled(service.state.isBusy)
                .accessibilityIdentifier("appUpdateCheckButton")
                if service.state.isBusy {
                    Button("取消", role: .cancel, action: service.cancel)
                        .accessibilityIdentifier("appUpdateCancelButton")
                }
                Text(statusText).font(.callout)
                    .foregroundStyle(isError ? Color.red : Color.secondary)
                    .accessibilityIdentifier("appUpdateStatus")
            }
            if let offer = service.state.offer {
                Section(service.isDemo ? "固定样例版本" : "可用版本") {
                    LabeledContent("版本", value: offer.release.version)
                        .accessibilityIdentifier("appUpdateOfferVersion")
                    LabeledContent("构建号", value: String(offer.release.buildNumber))
                    LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: offer.artifact.size, countStyle: .file))
                    Text(offer.artifact.filename).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("SHA256").font(.caption).foregroundStyle(.secondary)
                        Text(offer.artifact.sha256).font(.caption.monospaced()).textSelection(.enabled)
                            .accessibilityIdentifier("appUpdateSHA256")
                    }
                }
                Section("新版本更新说明") {
                    Text(offer.release.notes.isEmpty ? "暂无更新说明。" : offer.release.notes)
                        .font(.callout).textSelection(.enabled)
                }
                Section {
                    Text("下载后会核对完整字节数与 SHA256，一致后才可分享。IPA 需交给你已有的签名／侧载工具，App 不会直接安装。")
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("appUpdatePackageNotice")
                    downloadActions(offer: offer)
                }
            }
        }
        .navigationTitle("版本与更新").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(StudioTheme(scheme: colorScheme).background)
        .onAppear { service.appeared() }
        .onDisappear { service.disappeared() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { service.cancel() } }
        .sheet(item: $sharedPackage, onDismiss: { service.finishedSharing() }) { package in
            UpdatePackageShareSheet(fileURL: package.fileURL) { sharedPackage = nil }
        }
    }

    @ViewBuilder
    private func downloadActions(offer: AppUpdateOffer) -> some View {
        switch service.state {
        case .downloading(_, let received):
            ProgressView(value: Double(received), total: Double(offer.artifact.size))
            Text("\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: offer.artifact.size, countStyle: .file))")
                .font(.caption).foregroundStyle(.secondary)
        case .verifying:
            HStack { ProgressView(); Text("正在核对 SHA256…") }
        case .verified:
            Label("大小与 SHA256 已核对一致", systemImage: "checkmark.shield")
                .foregroundStyle(.green).font(.callout)
            Button("分享至签名工具") {
                if let url = service.beginSharing() { sharedPackage = SharedUpdatePackage(fileURL: url) }
            }.accessibilityIdentifier("appUpdateShareButton")
        default:
            Button("下载并校验", action: service.download)
                .disabled(service.isDemo || service.state.isBusy)
                .accessibilityIdentifier("appUpdateDownloadButton")
        }
    }

    private var isError: Bool { if case .failed = service.state { return true }; return false }

    private var statusText: String {
        switch service.state {
        case .idle: return "点按“检查更新”查询稳定版。"
        case .checking: return "正在检查稳定版…"
        case .upToDate: return "当前没有更高构建号的兼容稳定版。"
        case .available: return service.isDemo ? "以下是演示样例，不能下载。" : "发现新版本，请先查看大小、校验值和更新说明。"
        case .downloading: return "正在下载，离开此页或进入后台会取消。"
        case .verifying: return "下载完成，正在后台读取文件并核对校验值。"
        case .verified: return "安装包已校验，可通过系统分享交给已有工具。"
        case .cancelled: return "操作已取消，未完成的安装包会清理。"
        case .failed(let message, _): return message
        }
    }
}

private struct SharedUpdatePackage: Identifiable {
    let id = UUID()
    let fileURL: URL
}

private struct UpdatePackageShareSheet: UIViewControllerRepresentable {
    let fileURL: URL
    let completion: @MainActor () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in Task { @MainActor in completion() } }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

