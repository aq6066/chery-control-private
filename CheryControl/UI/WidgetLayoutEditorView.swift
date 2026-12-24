#if !WIDGETS_DISABLED
import SwiftUI

/// Which static widget a settings editor writes to.
enum WidgetSettingsTarget {
    case shared, standalone
    var title: String { self == .shared ? "共享车况组件" : "独立控制组件" }
}

/// Button selection/order for a static widget, saved straight into the
/// shared cache (no layout code to copy into a long-press configuration,
/// which static widgets do not have).
struct WidgetLayoutEditorView: View {
    var target: WidgetSettingsTarget = .shared
    @State private var selected: [WidgetCommand] = []
    @State private var loaded = false
    private var available: [WidgetCommand] {
        // 蓝牙按钮只给共享车况组件。
        target == .shared ? WidgetCommand.allCases
            : WidgetCommand.allCases.filter { $0 != .bluetoothUnlock && $0 != .bluetoothLock }
    }
    var body: some View {
        List {
            Section {
                Text("在已选列表拖动右侧手柄排序，点击红色减号移除；在下方添加功能。改动立即保存到\(target.title)，桌面组件随即刷新。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("小号最多 4 项，中号 8 项，大号 14 项。可以全部移除，只保留车辆与贴纸。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("恢复默认按钮") {
                    selected = WidgetCommand.list(from: target == .shared
                        ? WidgetDisplaySettings.defaultButtons
                        : WidgetDisplaySettings.defaultStandaloneButtons) ?? []
                    save()
                }
            }
            Section("已选按钮 · 拖动排序") {
                ForEach(selected, id: \.rawValue) { command in Label(command.title, systemImage: command.icon) }
                    .onMove { from, to in selected.move(fromOffsets: from, toOffset: to); save() }
                    .onDelete { selected.remove(atOffsets: $0); save() }
            }
            Section("添加按钮") {
                ForEach(available.filter { !selected.contains($0) }, id: \.rawValue) { command in
                    Button { selected.append(command); save() } label: {
                        Label(command.title, systemImage: "plus.circle")
                    }.deleteDisabled(true).moveDisabled(true)
                }
            }
        }.environment(\.editMode, .constant(.active))
            .navigationTitle("自定义组件按钮")
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let settings = WidgetSettingsStore.load()
                selected = WidgetCommand.list(from: target == .shared ? settings.buttons : settings.standaloneButtons)
                    ?? WidgetCommand.list(from: target == .shared
                        ? WidgetDisplaySettings.defaultButtons
                        : WidgetDisplaySettings.defaultStandaloneButtons) ?? []
            }
    }
    private func save() {
        let raw = selected.map(\.rawValue)
        WidgetSettingsStore.save { settings in
            if target == .shared { settings.buttons = raw }
            else { settings.standaloneButtons = raw }
        }
    }
}

#endif
