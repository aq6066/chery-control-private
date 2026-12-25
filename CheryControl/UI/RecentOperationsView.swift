import SwiftUI

/// 「我的 → 最近操作记录」：控车 / 蓝牙开关锁 / 感应触发 / 刷新的时间与结果，只保留过去 3 天，可清空。
struct RecentOperationsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var history = OperationHistory.shared
    @State private var confirmingClear = false

    private var theme: StudioTheme { StudioTheme(scheme: colorScheme) }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm:ss" : "MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private func resultColor(_ result: OperationHistory.Result) -> Color {
        switch result {
        case .success: return .green
        case .failure: return .red
        case .pending: return .orange
        case .info: return theme.secondaryText
        }
    }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            if history.entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 34))
                        .foregroundStyle(theme.secondaryText)
                    Text("暂无操作记录")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                    Text("控车、蓝牙开关锁、感应触发、刷新后会记在这里，只保留过去 3 天")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(history.entries.enumerated()), id: \.element.id) { index, entry in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: entry.category.icon)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(theme.accent)
                                    .frame(width: 32, height: 32)
                                    .background(theme.pillSurface, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(entry.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(theme.primaryText)
                                        Text(entry.result.rawValue)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(resultColor(entry.result))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(resultColor(entry.result).opacity(0.13), in: Capsule())
                                        Spacer()
                                        Text(timeText(entry.date))
                                            .font(.caption)
                                            .foregroundStyle(theme.secondaryText)
                                    }
                                    if !entry.detail.isEmpty {
                                        Text(entry.detail)
                                            .font(.caption)
                                            .foregroundStyle(theme.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(entry.category.rawValue)
                                        .font(.caption2)
                                        .foregroundStyle(theme.secondaryText)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            if index < history.entries.count - 1 {
                                Divider().overlay(theme.divider).padding(.leading, 60)
                            }
                        }
                    }
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 10, y: 4)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
        }
        .navigationTitle("最近操作记录")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { history.pruneExpired() }
        .toolbar {
            if !history.entries.isEmpty {
                Button("清空", role: .destructive) { confirmingClear = true }
            }
        }
        .confirmationDialog("清空全部操作记录？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { history.clear() }
            Button("取消", role: .cancel) {}
        }
    }
}
