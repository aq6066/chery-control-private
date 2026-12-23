#if !WIDGETS_DISABLED
import SwiftUI

struct WidgetLayoutEditorView: View {
    @State private var selected: [WidgetCommand] = [.bluetoothUnlock, .bluetoothLock, .lock, .windowClose, .airOn, .findCar]
    @State private var message = ""
    var body: some View {
        List {
            Section {
                Text("在已选列表拖动右侧手柄排序，点击红色减号移除；在下方添加功能。复制布局码后，粘贴到桌面组件配置的“按钮布局码”。每个组件可使用不同布局。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("复制当前按钮布局") {
                    UIPasteboard.general.string = selected.isEmpty ? "-" : selected.map(\.rawValue).joined(separator: ",")
                    message = "已复制 \(selected.count) 项，布局码会覆盖组件的按钮选择。"
                }
                if !message.isEmpty { Text(message).font(.caption) }
                Text("小号最多 4 项，中号 8 项，大号 14 项。可以全部移除，只保留车辆贴纸。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("已选按钮 · 拖动排序") {
                ForEach(selected, id: \.rawValue) { command in Label(command.title, systemImage: command.icon) }
                    .onMove { from, to in selected.move(fromOffsets: from, toOffset: to); message = "" }
                    .onDelete { selected.remove(atOffsets: $0); message = "" }
            }
            Section("添加按钮") {
                ForEach(WidgetCommand.allCases.filter { !selected.contains($0) }, id: \.rawValue) { command in
                    Button { selected.append(command); message = "" } label: {
                        Label(command.title, systemImage: "plus.circle")
                    }.deleteDisabled(true).moveDisabled(true)
                }
            }
        }.environment(\.editMode, .constant(.active))
            .navigationTitle("自定义组件按钮")
    }
}

#endif
