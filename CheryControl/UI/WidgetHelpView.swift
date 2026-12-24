#if !WIDGETS_DISABLED
import SwiftUI

struct WidgetHelpView: View {
    @EnvironmentObject private var model: AppModel
    @State private var sharedAvailable = false
    @State private var sharedVehicleCount = 0
    @State private var syncMessage = ""
    @State private var syncing = false
    @State private var notificationStatus = "检查中…"
    @State private var requestingNotifications = false
    // Static-widget settings, edited here and shared via the App Group
    // cache; the widgets have no long-press configuration.
    @State private var settings = WidgetDisplaySettings()
    @State private var standaloneVIN = ""
    @State private var standaloneName = ""
    @State private var standaloneSaved = ""
    @Environment(\.scenePhase) private var scenePhase
    private func checkSharedState() {
        let store = WidgetStore()
        sharedAvailable = store.available
        sharedVehicleCount = store.load().vehicles.count
    }
    private func loadSettings() {
        settings = WidgetSettingsStore.load()
        standaloneVIN = settings.standaloneVIN ?? ""
        standaloneName = settings.standaloneName ?? ""
    }
    private func saveSettings(_ edit: (inout WidgetDisplaySettings) -> Void) {
        WidgetSettingsStore.save(edit)
        settings = WidgetSettingsStore.load()
    }
    private var widgetVehicles: [Vehicle] { model.vehicles.filter(\.supportsRemoteControl) }
    var body: some View {
        List {
            Section("共享车况组件设置") {
                Picker("显示车辆", selection: Binding(
                    get: { settings.vehicleID ?? "" },
                    set: { value in saveSettings { $0.vehicleID = value.isEmpty ? nil : value } }
                )) {
                    Text("跟随当前车辆").tag("")
                    ForEach(widgetVehicles) { car in
                        Text("\(car.name) · VIN 尾号 \(car.shortVIN)").tag(car.controlID)
                    }
                    if let pinned = settings.vehicleID,
                       !widgetVehicles.contains(where: { $0.controlID == pinned }) {
                        Text("已选车辆 · VIN 尾号 \(pinned.suffix(4))").tag(pinned)
                    }
                }
                NavigationLink("选择按钮并拖动排序") { WidgetLayoutEditorView(target: .shared) }
                Picker("车辆贴纸", selection: Binding(
                    get: { WidgetSticker(rawValue: settings.sticker ?? "") ?? .none },
                    set: { value in saveSettings { $0.sticker = value.rawValue } }
                )) {
                    ForEach(WidgetSticker.allCases, id: \.rawValue) { sticker in
                        Text(sticker.title).tag(sticker)
                    }
                }
                NavigationLink("导入自定义 PNG 贴纸") { WidgetStickerImportView(target: .shared) }
                Text("组件为静态组件，长按没有编辑项；车辆、按钮、贴纸都在这里设置，保存后桌面随即刷新。默认跟随 App 当前车辆。按钮点按照常执行，需解锁设备。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("小号最多显示 4 项，中号 8 项，大号 14 项；按所选顺序自动排列，超过容量会显示提示。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("独立控制组件设置") {
                Picker("车辆服务", selection: Binding(
                    get: { WidgetService(rawValue: settings.standaloneService ?? "") ?? .chery },
                    set: { value in saveSettings { $0.standaloneService = value.rawValue } }
                )) {
                    ForEach(WidgetService.allCases, id: \.rawValue) { service in
                        Text(service.title).tag(service)
                    }
                }
                TextField("完整 VIN（17 位，不填用当前车辆）", text: $standaloneVIN)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                TextField("显示名称（可选）", text: $standaloneName)
                Button("保存独立控制车辆") {
                    saveSettings {
                        $0.standaloneVIN = standaloneVIN.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                        $0.standaloneName = standaloneName.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    standaloneSaved = standaloneVIN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "已保存：独立控制组件使用当前车辆。"
                        : "已保存，桌面组件随即刷新。"
                }
                if !standaloneSaved.isEmpty { Text(standaloneSaved).font(.caption).foregroundStyle(.secondary) }
                NavigationLink("选择按钮并拖动排序") { WidgetLayoutEditorView(target: .standalone) }
                Picker("车辆贴纸", selection: Binding(
                    get: { WidgetSticker(rawValue: settings.standaloneSticker ?? "") ?? .none },
                    set: { value in saveSettings { $0.standaloneSticker = value.rawValue } }
                )) {
                    ForEach(WidgetSticker.allCases, id: \.rawValue) { sticker in
                        Text(sticker.title).tag(sticker)
                    }
                }
                NavigationLink("导入自定义 PNG 贴纸") { WidgetStickerImportView(target: .standalone) }
                Text("独立控制不显示缓存车况，只显示 VIN 尾号；按钮直接调用主 App 后台操作，并校验登录账号、车辆归属和未确认指令。设置经 App Group 共享缓存传给组件。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("添加组件") {
                Text("长按 iPhone 桌面空白处，点编辑 → 添加小组件，搜索“瑞行车控”，添加“共享车况”或“独立控制”。先在 App 登录并刷新车辆列表，共享车况默认显示当前车辆。")
                Text("刷新用于更新云端快照，回执用于查询原指令；二者需自行添加到按钮列表。蓝牙开锁/关锁经后装盒子执行（仅共享车况组件）。旧版已添加的组件若一直占位，删掉重新添加。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("签名兼容检查") {
                LabeledContent("主 App", value: WidgetSigningCheck.status(bundle: .main).title)
                LabeledContent("小组件", value: WidgetSigningCheck.embeddedWidgetBundle.map { WidgetSigningCheck.status(bundle: $0).title } ?? "未找到扩展")
                LabeledContent("实际 App Group", value: AppGroupResolver.sharedGroup ?? "无可用组")
                Text("组件已改静态配置，不再依赖长按配置解析；主 App 与小组件描述文件标识不匹配（如 LCSign 固定标识）不再导致占位。两端仍须有共同 App Group 共享车况与设置。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("此处只核对包内描述文件标识，不能代替系统签名校验；显示匹配也不代表所有权限均有效。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("组件操作反馈") {
                LabeledContent("结果通知", value: notificationStatus)
                Button("开启组件结果通知") {
                    requestingNotifications = true
                    Task {
                        do { try await WidgetFeedback.shared.requestAuthorization() }
                        catch { syncMessage = error.localizedDescription }
                        notificationStatus = await WidgetFeedback.shared.authorizationText()
                        requestingNotifications = false
                    }
                }.disabled(requestingNotifications)
                Button("打开系统通知设置") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                Text("组件操作使用本地通知反馈，无需推送证书。提交后先提示受理，再查询原回执约 15 秒；未取得最终结果会明确提示待确认，不会重发控制。查询车况和回执也会通知结果。请允许横幅通知；专注模式、静音及系统通知设置可能影响显示。通知可能显示车况信息。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("后台操作") {
                Text("点击组件按钮会在后台执行，无需先进入 App 页面。设备需解锁；登录过期时请进入 App 重新登录。开启“车控前弹窗确认”后可能显示系统确认。蓝牙按钮在主 App 后台进程连接盒子发帧，需在车辆蓝牙范围内，未连上盒子不会发送，结果以通知反馈。")
                Text("空调沿用 App 当前设置，默认 24℃、10 分钟。提交受理不等于执行成功，请查询回执。存在未确认指令时不会重复发送；组件展示的是云端快照，上报时间可能较早。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("共享状态") {
                LabeledContent("主 App 共享容器", value: sharedAvailable ? "可读写" : "不可用")
                LabeledContent("App 车辆数", value: "\(model.vehicles.count)")
                LabeledContent("已同步可控车辆", value: "\(sharedVehicleCount)")
                Button(syncing ? "正在同步…" : "重新同步组件车辆") {
                    syncing = true
                    Task {
                        await model.resyncWidgets()
                        checkSharedState()
                        if !sharedAvailable { syncMessage = "共享容器无法写入，请检查 App Group 签名权限。" }
                        else if sharedVehicleCount == 0 { syncMessage = "没有同步到可控车辆，请确认已登录且车辆平台受支持。" }
                        else { syncMessage = "已同步，桌面组件随即刷新。" }
                        syncing = false
                    }
                }.disabled(syncing || model.isBusy)
                if !syncMessage.isEmpty { Text(syncMessage).font(.caption) }
                Text("这里只能检查主 App 的共享权限；组件扩展也必须具有同一个有效应用组权限。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("自行签名时需同时签名主 App 和组件扩展，并为两者保留同一个有效 App Group 权限。共享权限不完整时，组件无法读取车辆。登录令牌保存在主 App 钥匙串，组件共享文件不包含凭证。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("桌面小组件").navigationBarTitleDisplayMode(.inline)
            .onAppear { checkSharedState(); loadSettings() }
            .task { notificationStatus = await WidgetFeedback.shared.authorizationText() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { notificationStatus = await WidgetFeedback.shared.authorizationText() } }
            }
    }
}

#endif
