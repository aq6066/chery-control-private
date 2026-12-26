import SwiftUI

/// 「我的 → 储存空间」：显示 App 本体与各数据目录占用，可清理缓存与临时文件。
/// 清理只删 Library/Caches 与 tmp 内容，不碰文档、应用支持、共享容器，
/// 登录状态、设置、车图与小组件数据不受影响。
struct StorageView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var report: StorageReport?
    @State private var loading = false
    @State private var clearing = false
    @State private var confirmingClear = false
    @State private var lastFreed: Int64?

    private var theme: StudioTheme { StudioTheme(scheme: colorScheme) }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    totalCard
                    breakdownCard
                    clearCard
                    Text("清理只删除缓存与临时文件（首页车况快照缓存、网络缓存、导出临时文件），下次打开或刷新会自动重建；登录状态、设置、自定义车图与小组件数据不会被删。")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
        .navigationTitle("储存空间")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading || clearing)
            }
        }
        .task { await reload() }
        .confirmationDialog(
            "清理缓存？",
            isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("清理缓存", role: .destructive) {
                Task { await clearCache() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除缓存与临时文件约 \(Self.format(report?.cleanable ?? 0))，登录状态与设置不受影响。")
        }
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("App 总占用")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
            if let report {
                Text(Self.format(report.total))
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(theme.primaryText)
                if let free = report.deviceFree {
                    Text("设备可用空间 \(Self.format(free))")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在计算…")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                }
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var breakdownCard: some View {
        VStack(spacing: 0) {
            if let report {
                ForEach(Array(report.rows.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 12) {
                        Image(systemName: row.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(row.tint)
                            .frame(width: 32, height: 32)
                            .background(row.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.primaryText)
                            Text(row.subtitle)
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                        }
                        Spacer()
                        Text(Self.format(row.bytes))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(theme.primaryText)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    if index < report.rows.count - 1 {
                        Divider().overlay(theme.divider).padding(.leading, 60)
                    }
                }
            } else {
                Text("计算中…")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            }
        }
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var clearCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                confirmingClear = true
            } label: {
                HStack(spacing: 8) {
                    if clearing { ProgressView() }
                    Text(clearing ? "正在清理…" : "清理缓存")
                        .font(.subheadline.weight(.semibold))
                    if let report, !clearing {
                        Text(Self.format(report.cleanable))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(theme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
            }
            .disabled(report == nil || clearing || (report?.cleanable ?? 0) == 0)
            .foregroundStyle(.red)
            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.borderGradient, lineWidth: 1))
            .shadow(color: theme.cardShadow, radius: 8, y: 3)

            if let lastFreed {
                Text("已清理，释放 \(Self.format(lastFreed))")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func reload() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        report = await Task.detached(priority: .utility) { StorageReport.measure() }.value
    }

    private func clearCache() async {
        guard !clearing else { return }
        clearing = true
        defer { clearing = false }
        let before = report?.cleanable ?? 0
        await Task.detached(priority: .utility) { StorageReport.clearCacheFiles() }.value
        URLCache.shared.removeAllCachedResponses()
        report = await Task.detached(priority: .utility) { StorageReport.measure() }.value
        lastFreed = max(0, before - (report?.cleanable ?? 0))
    }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }
}

private struct StorageReport {
    struct Row: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let bytes: Int64
    }

    let rows: [Row]
    let cleanable: Int64
    let deviceFree: Int64?

    var total: Int64 { rows.reduce(0) { $0 + $1.bytes } }

    static func measure() -> StorageReport {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let tmp = fm.temporaryDirectory

        let bundleBytes = size(of: Bundle.main.bundleURL)
        let documentsBytes = documents.map(size(of:)) ?? 0
        let cachesBytes = caches.map(size(of:)) ?? 0
        let appSupportBytes = appSupport.map(size(of:)) ?? 0
        let tmpBytes = size(of: tmp)
        let libraryBytes = library.map(size(of:)) ?? 0
        // Library 其余部分（偏好设置等），避免与缓存/应用支持重复计数
        let otherLibraryBytes = max(0, libraryBytes - cachesBytes - appSupportBytes)
        let sharedBytes = AppGroupResolver.sharedContainerURL.map(size(of:)) ?? 0
        _ = home

        let rows: [Row] = [
            Row(id: "bundle", title: "App 本体", subtitle: "程序与内置资源",
                icon: "app.fill", tint: Color(red: 0.35, green: 0.56, blue: 0.98), bytes: bundleBytes),
            Row(id: "documents", title: "文档与数据", subtitle: "自定义车图等用户数据",
                icon: "doc.fill", tint: Color(red: 0.30, green: 0.72, blue: 0.45), bytes: documentsBytes),
            Row(id: "support", title: "应用数据", subtitle: "诊断日志与运行数据",
                icon: "internaldrive.fill", tint: Color(red: 0.55, green: 0.45, blue: 0.85), bytes: appSupportBytes),
            Row(id: "shared", title: "小组件共享数据", subtitle: "桌面/锁屏组件车况与车图缓存",
                icon: "square.grid.2x2.fill", tint: Color(red: 0.20, green: 0.65, blue: 0.85), bytes: sharedBytes),
            Row(id: "caches", title: "缓存", subtitle: "车况快照与网络缓存，可清理",
                icon: "tray.full.fill", tint: Color(red: 0.92, green: 0.62, blue: 0.16), bytes: cachesBytes),
            Row(id: "tmp", title: "临时文件", subtitle: "导出与分享临时文件，可清理",
                icon: "clock.fill", tint: Color(red: 0.85, green: 0.45, blue: 0.45), bytes: tmpBytes),
            Row(id: "other", title: "其他", subtitle: "偏好设置等系统数据",
                icon: "ellipsis.circle.fill", tint: Color(red: 0.45, green: 0.45, blue: 0.55), bytes: otherLibraryBytes),
        ]

        var free: Int64?
        if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) {
            free = values.volumeAvailableCapacityForImportantUsage
        }

        return StorageReport(rows: rows, cleanable: cachesBytes + tmpBytes, deviceFree: free)
    }

    /// 只清缓存与临时文件目录的内容，目录本身保留。
    static func clearCacheFiles() {
        let fm = FileManager.default
        var targets: [URL] = [fm.temporaryDirectory]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            targets.append(caches)
        }
        for directory in targets {
            guard let contents = try? fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            ) else { continue }
            for item in contents {
                try? fm.removeItem(at: item)
            }
        }
    }

    private static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(
                forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
            ), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}
