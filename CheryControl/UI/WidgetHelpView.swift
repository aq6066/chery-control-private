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
    // 0 = small 2×2, 1 = medium 4×2, 2 = large 4×4; mirrors the
    // desktop widget families (systemSmall/Medium/Large).
    @State private var previewSize = 1
    @State private var confirmReset = false
    @State private var lastSyncedAt: Date?
    @State private var thumbnailCount = 0
    @State private var previewVehicle: WidgetVehicleRecord?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    private func checkSharedState() {
        let store = WidgetStore()
        let cache = store.load()
        sharedAvailable = store.available
        sharedVehicleCount = cache.vehicles.count
        lastSyncedAt = cache.lastSyncedAt
        previewVehicle = cache.sharedVehicle()
        thumbnailCount = store.cachedCarImageCount(
            vins: cache.vehicles.map { WidgetStore.vin(fromVehicleID: $0.id) })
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
    // In-app card preview mirroring the desktop widget with the same
    // settings + shared snapshot (own implementation, no copied assets).
    @ViewBuilder private var widgetPreview: some View {
        let dark = settings.themeStyle == "dark"
            || (settings.themeStyle == "system" && colorScheme == .dark)
        let bg = dark ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color(red: 0.97, green: 0.98, blue: 1.00)
        let fg = dark ? Color.white : Color.black
        let mint = dark ? Color(red: 0.45, green: 0.85, blue: 0.55) : Color(red: 0.10, green: 0.55, blue: 0.30)
        let scale: CGFloat = settings.densityStyle == "compact" ? 0.8 : settings.densityStyle == "roomy" ? 1.2 : 1
        let commands = WidgetCommand.list(from: settings.buttons)
            ?? WidgetCommand.list(from: WidgetDisplaySettings.defaultButtons) ?? []
        let previewSmall = previewSize == 0
        let previewLarge = previewSize == 2
        // Same capacity and column rules as the desktop widget:
        // small holds 4 buttons in 2 columns, medium 8, large 14.
        let shown = Array(commands.prefix(previewSmall ? 4 : previewLarge ? 14 : 8))
        let columns = previewSmall ? min(2, max(1, shown.count))
            : previewLarge ? min(4, max(1, shown.count))
            : shown.count <= 6 ? max(1, shown.count) : 4
        VStack(alignment: .leading, spacing: (previewSmall ? 5 : 7) * scale) {
            if let car = previewVehicle {
                HStack(alignment: .top, spacing: previewSmall ? 5 : 8) {
                    VStack(alignment: .leading, spacing: previewSmall ? 2 : 4) {
                        HStack(spacing: 6) {
                            Text(car.name).font(.system(size: previewSmall ? 13 : 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                            if settings.showsRefreshButton {
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(mint)
                            }
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(car.range).font(.system(size: previewSmall ? 26 : previewLarge ? 44 : 34, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            Text("可续航 km").font(.system(size: previewSmall ? 9 : 11)).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if settings.layoutStyle != "minimal" {
                        Image(systemName: "car.side.fill")
                            .font(.system(size: previewSmall ? 30 : previewLarge ? 64 : 44))
                            .foregroundStyle(mint.opacity(0.85))
                    }
                }
                // Mirrors desktop: status + update time on one
                // full-width row, time pushed far right, status wraps.
                HStack(spacing: 5) {
                    if !previewSmall {
                        Text("油量 \(car.fuel)%").font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 2.5)
                            .background(Color.gray.opacity(0.15), in: Capsule())
                    }
                    Text(car.locked == true ? "车辆已锁" : car.locked == false ? "未锁车" : "锁状态未知")
                        .font(.system(size: previewSmall ? 8.8 : 10, weight: .medium))
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(car.locked == false ? Color.red : mint)
                        .padding(.horizontal, 6).padding(.vertical, 2.5)
                        .background(Color.gray.opacity(0.15), in: Capsule())
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    if settings.showsUpdateTime, let at = car.refreshedAt {
                        Text("更新 \(at.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: previewSmall ? 8.5 : 10).monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                    }
                }
                if settings.showsDivider && !shown.isEmpty { Divider().opacity(0.6) }
                if !shown.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: previewSmall ? 5 : 7), count: columns),
                              spacing: previewSmall ? 5 : 7) {
                        ForEach(shown, id: \.rawValue) { command in
                            VStack(spacing: 3) {
                                Image(systemName: command.icon)
                                    .font(.system(size: previewSmall ? 13 : 16, weight: .medium)).foregroundStyle(mint)
                                Text(command.title).font(.system(size: previewSmall ? 9.5 : 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            }.frame(maxWidth: .infinity)
                                .padding(.vertical, previewSmall ? 5 : 8)
                                .background(dark ? Color.white.opacity(0.08) : Color.white,
                                            in: RoundedRectangle(cornerRadius: settings.layoutStyle == "cockpit" ? 999 : previewSmall ? 12 : 14))
                        }
                    }
                }
            } else {
                Label("瑞行车控", systemImage: "car.side.fill").font(.headline).foregroundStyle(mint)
                Text("登录并刷新车辆后，这里预览桌面卡片。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding((previewSmall ? 10 : 12) * scale)
            // Small preview keeps a 2×2-ish narrow card instead of
            // stretching across the settings list.
            .frame(maxWidth: previewSmall ? 180 : .infinity, alignment: .leading)
            .foregroundStyle(fg)
            .background(bg.opacity(settings.opacityValue),
                        in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.08)))
            .frame(maxWidth: .infinity, alignment: previewSmall ? .center : .leading)
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
    }

    var body: some View {
        List {
            Section("卡片预览") {
                Picker("预览尺寸", selection: $previewSize) {
                    Text("小号 2×2").tag(0)
                    Text("中号 4×2").tag(1)
                    Text("大号 4×4").tag(2)
                }.pickerStyle(.segmented)
                widgetPreview
                Text("预览与桌面共用同一份设置与共享车况快照；在本页改外观与动作槽后自动同步到桌面，无需长按编辑。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("外观与动作定制") {
                Picker("主题", selection: Binding(
                    get: { settings.themeStyle },
                    set: { value in saveSettings { $0.theme = value } }
                )) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                Picker("布局样式", selection: Binding(
                    get: { settings.layoutStyle },
                    set: { value in saveSettings { $0.layout = value } }
                )) {
                    Text("车库").tag("garage")
                    Text("极简").tag("minimal")
                    Text("仪表").tag("cockpit")
                }
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("背景不透明度", value: "\(Int(settings.opacityValue * 100))%")
                    Slider(value: Binding(
                        get: { settings.opacityValue },
                        // Live preview while dragging; persist + reload
                        // the desktop only when the drag ends.
                        set: { value in settings.backgroundOpacity = value }
                    ), in: 0.3...1, step: 0.05) { editing in
                        if !editing {
                            let value = settings.opacityValue
                            saveSettings { $0.backgroundOpacity = value }
                        }
                    }
                    Text("只淡卡片底，不淡文字与车图。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("显示更新时间", isOn: Binding(
                    get: { settings.showsUpdateTime },
                    set: { value in saveSettings { $0.showUpdateTime = value } }
                ))
                Toggle("显示刷新按钮", isOn: Binding(
                    get: { settings.showsRefreshButton },
                    set: { value in saveSettings { $0.showRefreshButton = value } }
                ))
                Picker("分隔线", selection: Binding(
                    get: { settings.showsDivider },
                    set: { value in saveSettings { $0.showDivider = value } }
                )) {
                    Text("显示").tag(true)
                    Text("隐藏").tag(false)
                }
                Picker("排版密度", selection: Binding(
                    get: { settings.densityStyle },
                    set: { value in saveSettings { $0.density = value } }
                )) {
                    Text("紧凑").tag("compact")
                    Text("标准").tag("standard")
                    Text("宽松").tag("roomy")
                }
                NavigationLink {
                    WidgetLayoutEditorView(target: .shared)
                } label: {
                    LabeledContent("自定义动作槽", value: "共享车况")
                }
                Button("恢复默认配置", role: .destructive) { confirmReset = true }
                    .confirmationDialog("恢复默认配置？", isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("恢复默认", role: .destructive) {
                            saveSettings { $0.resetAppearance() }
                            checkSharedState()
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("外观、按钮与贴纸恢复默认；显示车辆与独立控制 VIN 保留。")
                    }
            }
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
                NavigationLink("自定义动作槽 · 共享车况") { WidgetLayoutEditorView(target: .shared) }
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
                NavigationLink("自定义动作槽 · 独立控制") { WidgetLayoutEditorView(target: .standalone) }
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
                Text("长按 iPhone 桌面空白处，点编辑 → 添加小组件，搜索“瑞行车控”，添加“共享车况”或“独立控制”，小号 2×2、中号 4×2、大号 4×4 都可选。先在 App 登录并刷新车辆列表，共享车况默认显示当前车辆。")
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
            Section("锁屏小组件") {
                Text("长按锁屏 → 自定 → 添加小组件，选「瑞行车控 · 锁屏一格」，推荐圆形一格：续航环形进度，中间显示锁状态图标与续航公里数。矩形（占两格，显示车型、续航、油量、已锁与车窗已关等状态）与行内（时间上方一行）也保留可选。点按打开 App。车辆跟随上方显示车辆设置，数据随车况刷新同步。")
            }
            Section("容器与同步") {
                LabeledContent("App Group", value: sharedAvailable
                    ? "已就绪 · \(AppGroupResolver.sharedGroup ?? "默认组")" : "不可用")
                LabeledContent("已同步车辆", value: "\(sharedVehicleCount) 台")
                LabeledContent("最近同步", value: lastSyncedAt.map {
                    $0.formatted(date: .abbreviated, time: .shortened)
                } ?? "尚未同步")
                LabeledContent("缩略车图", value: thumbnailCount > 0 ? "已缓存 \(thumbnailCount) 张" : "未缓存")
                Button(syncing ? "正在同步…" : "立即同步并刷新桌面") {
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
