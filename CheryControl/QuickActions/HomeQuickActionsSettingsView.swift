import SwiftUI

struct HomeQuickActionsSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [HomeQuickAction] = []
    @State private var enabled = true
    @State private var showsVehicleName = true
    @State private var failure: String?
    private let store = HomeQuickActionStore()
    var body: some View {
        List {
            Section {
                Toggle("启用桌面快捷操作", isOn: Binding(get: { enabled }, set: { enabled = $0; store.setEnabled($0); refresh() }))
                Toggle("桌面长按菜单显示车辆名称", isOn: Binding(get: { showsVehicleName }, set: { showsVehicleName = $0; store.setShowsVehicleName($0); refresh() }))
                Text("仅影响桌面长按 App 图标的菜单。关闭后隐藏菜单中的车辆名称，保留 VIN 尾号和车辆服务；App 内列表及操作确认仍显示车辆名称。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("返回桌面，长按 App 图标即可选择。最多 4 项；点击后打开 App 核对车辆并确认执行。未登录时不会自动补发控车指令。").font(.caption).foregroundStyle(.secondary)
            }
            Section("已配置 · 拖动排序或左滑删除") {
                ForEach(items) { item in
                    NavigationLink {
                        HomeQuickActionEditor(existing: item) { updated in
                            if let index = items.firstIndex(where: { $0.id == updated.id }) { items[index] = updated; persist() }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(item.title, systemImage: item.action?.icon ?? "app")
                            Text(subtitle(for: item)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.onMove { items.move(fromOffsets: $0, toOffset: $1); persist() }
                    .onDelete { items.remove(atOffsets: $0); persist() }
            }
            Section {
                NavigationLink { HomeQuickActionEditor(existing: nil) { items.append($0); persist() } } label: { Label("添加快捷操作", systemImage: "plus.circle") }
                    .disabled(items.count >= 4 || model.vehicles.isEmpty || model.isDemo)
                Button("使用当前车辆的推荐操作") {
                    guard let car = model.selected.flatMap({ $0.supportsRemoteControl ? $0 : nil }) ?? model.vehicles.first(where: \.supportsRemoteControl) else { return }
                    items = HomeQuickActionStore.recommended(vehicle: car, provider: model.provider); persist()
                }.disabled(model.vehicles.isEmpty || model.isDemo)
                Text("编辑车辆时使用当前登录服务的车辆列表。切换服务后可添加另一服务的车辆；已有配置会保留。纯电车不会显示发动机启停。").font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("桌面快捷操作").toolbar { EditButton() }
            .onAppear { items = store.load(); enabled = store.enabled; showsVehicleName = store.showsVehicleName }
            .alert("无法保存", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) { Button("好") {} } message: { Text(failure ?? "") }
    }
    private func subtitle(for item: HomeQuickAction) -> String {
        let name: String = item.displayVehicleName
        let suffix: String = String(item.vehicleID.suffix(4))
        let providerTitle: String = item.provider?.title ?? ""
        var result: String = name
        result += " · "
        result += suffix
        result += " · "
        result += providerTitle
        return result
    }
    private func refresh() { HomeQuickActionCoordinator.shared.synchronize(model: model) }
    private func persist() {
        do { try store.save(items); refresh() }
        catch { failure = ErrorFormatter.message(for: error); items = store.load() }
    }
}

private struct HomeQuickActionEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let existing: HomeQuickAction?
    let save: (HomeQuickAction) -> Void
    @State private var vehicleID = ""
    @State private var action: VehicleAction = .lock
    @State private var title = ""
    @State private var temperature = 24
    @State private var minutes = 10
    @State private var failure: String?
    private var cars: [Vehicle] { model.vehicles.filter(\.supportsRemoteControl) }
    private var car: Vehicle? { cars.first { $0.controlID == vehicleID } }
    private var providerMismatch: Bool { existing != nil && existing?.provider != model.provider }
    private var actions: [VehicleAction] { guard let car else { return [] }; return VehicleAction.allCases.filter { ControlLibrary.allows("basic:" + $0.rawValue, vehicle: car) } }
    var body: some View {
        Form {
            if providerMismatch { Section { Text("此配置属于另一车辆服务。请返回账号设置切换服务，再编辑该操作。") } }
            Section("车辆与操作") {
                LabeledContent("车辆服务", value: model.provider.title)
                Picker("车辆", selection: $vehicleID) {
                    Text("请选择").tag("")
                    ForEach(cars) { Text($0.name + " · " + $0.shortVIN).tag($0.controlID) }
                }
                Picker("操作", selection: $action) { ForEach(actions) { Text($0.title).tag($0) } }
                TextField("显示名称（留空使用操作名称）", text: $title)
                if action == .airOn {
                    if model.provider == .qq { Text("QQ 空调固定为 25℃、5 分钟。") }
                    Stepper("温度：\(temperature)℃", value: $temperature, in: 16...30).disabled(model.provider == .qq)
                    if car?.isSTSP == true {
                        Text("STSP 不设置运行时长，需要自行确认关闭空调。")
                    } else {
                    Picker("时长", selection: $minutes) { ForEach(model.provider == .zhiyun ? [5, 10, 15] : Array(5...30), id: \.self) { Text("\($0) 分钟").tag($0) } }.disabled(model.provider == .qq)
                    }
                }
            }
            Section {
                Button("保存") {
                    guard let car, actions.contains(action), !model.isDemo, !providerMismatch else { return }
                    var item = HomeQuickAction(id: existing?.id ?? UUID(), title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? action.title : title,
                                              vehicle: car, provider: model.provider, action: action, temperature: temperature, minutes: minutes)
                    item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try item.validate(); save(item); dismiss() }
                    catch { failure = ErrorFormatter.message(for: error) }
                }.disabled(car == nil || model.isDemo || providerMismatch)
            } footer: { Text("这里只保存菜单配置，不发送控制。操作时仍会重新检查绑定车辆、登录态和未确认回执。") }
        }.navigationTitle(existing == nil ? "添加桌面操作" : "编辑桌面操作")
            .onAppear {
                if let existing, existing.provider == model.provider {
                    vehicleID = existing.vehicleID; action = existing.action ?? .lock; title = existing.title
                    temperature = existing.temperature; minutes = existing.minutes
                } else { vehicleID = model.selected?.controlID ?? cars.first?.controlID ?? "" }
                if model.provider == .qq { temperature = 25; minutes = 5 }
            }
            .onChange(of: vehicleID) { _, _ in if !actions.contains(action) { action = .lock; title = "" } }
            .onChange(of: action) { old, new in if title.isEmpty || title == old.title { title = new.title } }
            .alert("无法保存", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) { Button("好") {} } message: { Text(failure ?? "") }
    }
}
