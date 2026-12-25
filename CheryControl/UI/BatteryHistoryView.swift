import SwiftUI
import Charts

/// 「我的 → 电瓶健康」：盒子电压历史（只保留过去 7 天，过期自动清理），
/// 趋势图 + 最低/平均/静置/充电/启动跌落分析 + 健康提示，可导出日志/CSV。
struct BatteryHistoryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var history = BatteryHistory.shared
    @ObservedObject private var service = AftermarketBoxKeyService.shared
    @State private var range: Range = .week
    @State private var confirmingClear = false

    private var theme: StudioTheme { StudioTheme(scheme: colorScheme) }

    enum Range: String, CaseIterable, Identifiable {
        case day = "24小时"
        case threeDays = "3天"
        case week = "7天"
        var id: String { rawValue }
        var seconds: TimeInterval {
            switch self {
            case .day: return 86_400
            case .threeDays: return 3 * 86_400
            case .week: return 7 * 86_400
            }
        }
    }

    private var visibleSamples: [BatterySample] {
        let cutoff = Date().addingTimeInterval(-range.seconds)
        return history.samples.filter { $0.date >= cutoff }
    }

    private var stats: BatteryAnalysis.Stats {
        BatteryAnalysis.stats(samples: visibleSamples)
    }

    private func v(_ value: Double?) -> String {
        value.map { String(format: "%.1f V", $0) } ?? "—"
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm:ss" : "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func levelColor(_ level: BatteryAnalysis.HealthLevel) -> Color {
        switch level {
        case .good: return .green
        case .fair: return .orange
        case .low, .critical: return .red
        case .unknown: return theme.secondaryText
        }
    }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    Picker("范围", selection: $range) {
                        ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if visibleSamples.isEmpty {
                        emptyCard
                    } else {
                        chartCard
                        statsCard
                        hintsCard
                        if !stats.crankEvents.isEmpty { crankCard }
                        recentCard
                    }
                    Text("只保留过去 7 天，过期自动清理。只在蓝牙连着盒子时采样（人在车边），断开期间无记录；电压分辨率 0.1 V，静置值可能带车载负载，健康提示为经验口径，不能代替专业检测。")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
        .navigationTitle("电瓶健康")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                ShareLink(item: history.logExportText) {
                    Label("导出日志", systemImage: "square.and.arrow.up")
                }
                ShareLink(item: history.exportCSV()) {
                    Label("导出 CSV", systemImage: "tablecells")
                }
                if !history.samples.isEmpty {
                    Button("清空记录", role: .destructive) { confirmingClear = true }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .confirmationDialog("清空全部电瓶历史记录？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { history.clear() }
            Button("取消", role: .cancel) {}
        }
        .onAppear { history.pruneExpired() }
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "car.batteryblock")
                .font(.system(size: 26))
                .foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(service.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "—")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(theme.primaryText)
                Text(service.batteryVoltageUpdatedAt.map { "最新电压 · \(timeText($0))" } ?? "连上盒子后开始记录")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(history.samples.count) 条")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                Text("过去 7 天样本")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 34))
                .foregroundStyle(theme.secondaryText)
            Text("这个范围暂无记录")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
            Text("在车边连上蓝牙盒子后会自动记录电压")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
    }

    private var chartCard: some View {
        let points = BatteryAnalysis.downsampled(visibleSamples)
        let voltages = visibleSamples.map(\.voltage)
        let lower = min(11.8, (voltages.min() ?? 12) - 0.2)
        let upper = max(13.0, (voltages.max() ?? 13) + 0.2)
        return VStack(alignment: .leading, spacing: 8) {
            Text("电压趋势")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("时间", point.date),
                             y: .value("电压", point.voltage))
                        .foregroundStyle(theme.accent)
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("偏低线", 12.0))
                    .foregroundStyle(Color.orange.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("12.0V").font(.caption2).foregroundStyle(.orange)
                    }
                RuleMark(y: .value("静置正常线", 12.4))
                    .foregroundStyle(Color.green.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("12.4V").font(.caption2).foregroundStyle(.green)
                    }
            }
            .chartYScale(domain: lower ... upper)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 5))
            }
            .frame(height: 200)
        }
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private func statRow(_ title: String, _ value: String, _ detail: String = "") -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(theme.secondaryText)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(theme.primaryText)
                if !detail.isEmpty {
                    Text(detail).font(.caption2).foregroundStyle(theme.secondaryText)
                }
            }
        }
    }

    private var statsCard: some View {
        VStack(spacing: 10) {
            statRow("最低", v(stats.minimum?.voltage),
                    stats.minimum.map { timeText($0.date) } ?? "")
            Divider().overlay(theme.divider)
            statRow("最高", v(stats.maximum?.voltage),
                    stats.maximum.map { timeText($0.date) } ?? "")
            Divider().overlay(theme.divider)
            statRow("平均", v(stats.average), "\(stats.count) 条样本")
            Divider().overlay(theme.divider)
            statRow("静置电压（中位数）", v(stats.restingMedian),
                    stats.latestResting.map { "最近静置 \(v($0.voltage)) · \(timeText($0.date))" } ?? "暂无静置样本")
            Divider().overlay(theme.divider)
            statRow("启动前静置（中位数）", v(stats.preStartRestingMedian),
                    stats.preStartResting.last.map {
                        "\(stats.preStartResting.count) 天 · 最近 \(v($0.voltage)) · \(timeText($0.date))"
                    } ?? "久停后启动前连上盒子才有")
            Divider().overlay(theme.divider)
            statRow("充电电压（中位数）", v(stats.chargingMedian),
                    stats.chargingCount > 0 ? "\(stats.chargingCount) 条充电样本" : "暂无充电样本")
            if let delta = stats.restingTrendDelta {
                Divider().overlay(theme.divider)
                statRow("静置趋势", String(format: "%+.1f V", delta), "后半段对前半段")
            }
        }
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var hintsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("健康提示")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            ForEach(BatteryAnalysis.healthHints(stats: stats)) { hint in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(levelColor(hint.level))
                        .frame(width: 9, height: 9)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hint.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.primaryText)
                        Text(hint.detail)
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var crankCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("启动跌落（\(stats.crankEvents.count) 次）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            ForEach(stats.crankEvents.suffix(10).reversed()) { event in
                HStack {
                    Text(timeText(event.date))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Text(String(format: "%.1f → %.1f V（跌 %.1f）",
                                event.beforeVoltage, event.minimumVoltage, event.drop))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(event.minimumVoltage < 9.5 ? .red : theme.primaryText)
                    Text(event.recoveredToCharging ? "已启动" : "未见充电")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(event.recoveredToCharging ? .green : .orange)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近记录")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            ForEach(visibleSamples.suffix(20).reversed()) { sample in
                HStack {
                    Text(timeText(sample.date))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Text(String(format: "%.1f V", sample.voltage))
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(theme.primaryText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }
}
