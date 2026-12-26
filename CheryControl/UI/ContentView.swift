import CheryVehicleSDK
import MapKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Adaptive Studio Theme (Light Porcelain & Dark Obsidian)

struct StudioTheme {
    let scheme: ColorScheme

    var isDark: Bool { scheme == .dark }

    var background: Color {
        isDark ? Color(red: 0.133, green: 0.141, blue: 0.157) : Color(red: 0.933, green: 0.945, blue: 0.961) // #222428 vs #EEF1F5
    }

    var dockSurface: Color {
        isDark ? Color(red: 0.173, green: 0.184, blue: 0.204) : Color.white
    }

    var tileSurface: Color {
        isDark ? Color(red: 0.204, green: 0.216, blue: 0.239) : Color(red: 0.957, green: 0.965, blue: 0.976)
    }

    var pillSurface: Color {
        isDark ? Color.white.opacity(0.07) : Color.white
    }

    var primaryText: Color {
        isDark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15)
    }

    var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.55)
    }

    var tertiaryText: Color {
        isDark ? Color.white.opacity(0.38) : Color.black.opacity(0.35)
    }

    var divider: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    var borderGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color.white.opacity(0.16), Color.white.opacity(0.04)]
                : [Color.black.opacity(0.08), Color.black.opacity(0.04)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var cardShadow: Color {
        isDark ? Color.clear : Color.black.opacity(0.06)
    }

    var accent: Color {
        isDark ? Color(red: 0.48, green: 0.84, blue: 0.98) : Color(red: 0.18, green: 0.45, blue: 0.92)
    }

    var statusReady: Color {
        isDark ? Color(red: 0.24, green: 0.85, blue: 0.58) : Color(red: 0.12, green: 0.68, blue: 0.42)
    }

    var statusWarn: Color {
        Color(red: 0.94, green: 0.56, blue: 0.16)
    }

    var carImageName: String {
        isDark ? "StudioSUV" : "StudioSUVLight"
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var quickActions = HomeQuickActionCoordinator.shared
    @State private var homeQuickAction: PreparedHomeQuickAction?
    private var installedIdentity: String {
        SupporterPresentationPolicy.identity(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "", build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        Group {
            if model.loggedIn {
                MainTabView()
            } else {
                LoginView()
            }
        }
        .tint(theme.accent)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.requestAutomaticRefresh() }
        }
        .onReceive(quickActions.$pendingType) { type in
            guard type != nil, let entry = quickActions.take() else { return }
            Task {
                if let car = await model.prepareHomeQuickAction(entry), !Task.isCancelled {
                    homeQuickAction = PreparedHomeQuickAction(entry: entry, vehicle: car)
                }
            }
        }
        .confirmationDialog(
            homeQuickAction.map { "执行桌面快捷操作「\($0.entry.title)」？" } ?? "确认桌面快捷操作",
            isPresented: Binding(
                get: { homeQuickAction != nil },
                set: { if !$0 { homeQuickAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let request = homeQuickAction {
                Button("确认执行", role: request.entry.action?.isHighRisk == true ? .destructive : nil) {
                    homeQuickAction = nil
                    Task { await model.executeHomeQuickAction(request.entry, vehicleID: request.vehicle.controlID) }
                }
            }
            Button("取消", role: .cancel) { homeQuickAction = nil }
        } message: {
            if let request = homeQuickAction {
                Text("\(request.vehicle.name) · VIN 尾号 \(request.vehicle.shortVIN)")
            }
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil } }
            )
        ) {
            Button("知道了") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

private struct PreparedHomeQuickAction {
    let entry: HomeQuickAction
    let vehicle: Vehicle
}

// MARK: - 3-Tab Shell (爱车 / 车辆 / 我的)

struct MainTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var alertRouter = VehicleAlertRouter.shared
    @State private var selectedTab = 0

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        TabView(selection: $selectedTab) {
            GarageView()
                .tabItem { Label("爱车", systemImage: "car.fill") }
                .tag(0)

            VehicleTabView()
                .tabItem { Label("车辆", systemImage: "square.grid.2x2") }
                .tag(1)

            NavigationStack { AftermarketBoxKeyView() }
                .tabItem { Label("蓝牙钥匙", systemImage: "key.fill") }
                .tag(2)

            ProfileTabView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(3)
        }
        .tint(theme.accent)
        .onChange(of: alertRouter.statusRequestCount) { _, _ in selectedTab = 0 }
    }
}

// MARK: - Login

struct LoginView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var phone = ""
    @State private var password = ""
    @State private var smsCode = ""
    @State private var imageCode = ""
    @State private var useSMS = false

    private var deviceVerificationStage: Bool {
        useSMS && model.provider == .zhiyun && model.deviceVerificationRequired
    }
    private var canSubmit: Bool {
        guard !model.isBusy, phone.count == 11 else { return false }
        // 设备验证阶段没发设备码前不让提交，防止拿旧登录码去验证。
        if deviceVerificationStage && !model.deviceCodeRequested { return false }
        return useSMS ? smsCode.count >= 4 : !password.isEmpty
    }

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        ZStack {
            theme.background.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CAR CONNECT")
                            .font(.caption.weight(.semibold))
                            .tracking(2.5)
                            .foregroundStyle(theme.secondaryText)
                            .padding(.top, 44)

                        Text("连接你的爱车")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                    }

                    Picker("服务通道", selection: Binding(
                        get: { model.provider },
                        set: { next in Task { await model.switchProvider(next) } }
                    )) {
                        ForEach(VehicleProvider.allCases, id: \.self) { p in
                            Text(p.title).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.isBusy)

                    Picker("登录方式", selection: $useSMS) {
                        Text("密码登录").tag(false)
                        Text("短信验证码").tag(true)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 0) {
                        TextField("11 位手机号", text: $phone)
                            .accessibilityIdentifier("loginPhone")
                            .keyboardType(.phonePad)
                            .textContentType(.username)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)

                        Divider().overlay(theme.divider)

                        if useSMS {
                            if model.provider == .qq {
                                HStack {
                                    TextField("图形验证码", text: $imageCode)
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 14)
                                    Button("获取图片") {
                                        Task { await model.requestQQImage(phone: phone) }
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.trailing, 14)
                                    .disabled(phone.count != 11 || model.isBusy)
                                }
                                if let b64 = model.qqImageBase64,
                                   let data = Data(base64Encoded: b64),
                                   let uiImage = UIImage(data: data) {
                                    Image(uiImage: uiImage)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(height: 44)
                                        .padding(.bottom, 8)
                                }
                                Divider().overlay(theme.divider)
                            }

                            HStack {
                                TextField(deviceVerificationStage ? "设备验证码" : "短信验证码", text: $smsCode)
                                    .keyboardType(.numberPad)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 15)

                                TimelineView(.periodic(from: .now, by: 1)) { _ in
                                    let remaining = model.smsCooldownSeconds
                                    Button(remaining > 0 ? "\(remaining)s" : (deviceVerificationStage ? "发送设备码" : "发送验证码")) {
                                        Task { await model.requestSMSCode(phone: phone, imageCode: imageCode) }
                                    }
                                    .accessibilityIdentifier("loginSendSMS")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.trailing, 16)
                                    .disabled(phone.count != 11 || remaining > 0 || model.isBusy)
                                }.fixedSize()
                            }
                        } else {
                            SecureField("账号密码", text: $password)
                                .textContentType(.password)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                        }
                    }
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 10, y: 4)

                    if let hint = model.smsHint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(theme.accent)
                    }

                    VStack(spacing: 12) {
                        Button {
                            let pwd = password
                            password = ""
                            Task {
                                if useSMS {
                                    await model.loginSMS(phone: phone, code: smsCode)
                                } else {
                                    await model.login(phone: phone, password: pwd)
                                }
                            }
                        } label: {
                            HStack {
                                Spacer()
                                if model.isBusy {
                                    ProgressView().tint(theme.isDark ? .black : .white)
                                } else {
                                    Text(deviceVerificationStage ? "验证本机" : "登录")
                                        .font(.body.weight(.semibold))
                                }
                                Spacer()
                            }
                            .frame(height: 50)
                            .background(
                                (theme.isDark ? Color.white : theme.accent).opacity(canSubmit ? 1 : 0.3),
                                in: RoundedRectangle(cornerRadius: 14)
                            )
                            .foregroundStyle(theme.isDark ? .black : .white)
                        }
                        .disabled(!canSubmit)

                        Button {
                            model.enterDemo()
                        } label: {
                            Text("体验演示车辆")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.secondaryText)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                        }
                        .disabled(model.isBusy)
                    }

                    Text("非官方独立客户端 · 凭证安全保存在本机钥匙串。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)

        }
        .sheet(item: Binding(get: { model.pendingSMSChallenge }, set: { if $0 == nil { model.cancelSMSChallenge() } }), onDismiss: { model.cancelSMSChallenge() }) { request in
            SliderCaptchaView(session: request.session) { result in
                Task { await model.completeSMSChallenge(request, result: result, currentPhone: phone) }
            }
        }
        .onChange(of: phone) { _, _ in model.cancelSMSChallenge() }
        // 进入/退出设备验证、或新发设备码时清掉输入框，旧码已失效不能复用。
        .onChange(of: model.deviceVerificationRequired) { _, _ in smsCode = "" }
        .onChange(of: model.deviceCodeRequested) { _, requested in if requested { smsCode = "" } }
        .onChange(of: useSMS) { _, enabled in
            if !enabled { model.cancelSMSChallenge() }
        }
        .onDisappear { model.cancelSMSChallenge() }
    }
}

// MARK: - Tab 1: Garage Console

/// 首页右上角蓝牙胶囊点按弹出的状态窗口：连接状态、设备名、
/// RSSI 强度（实时跟随 service 的 1 秒轮询）、感应开关/阈值简要，
/// 以及原胶囊点按的扫描连接 / 刷新状态操作。
private struct BoxKeyStatusSheet: View {
    @ObservedObject private var service = AftermarketBoxKeyService.shared
    @Environment(\.dismiss) private var dismiss

    private var deviceName: String? {
        switch service.state {
        case .connecting(let name), .connected(let name): return name
        case .bluetoothOff, .idle, .scanning, .error: return nil
        }
    }

    /// RSSI 条形强度：-100 dBm 为空、-40 dBm 为满，线性映射。
    private var rssiFraction: Double {
        guard let rssi = service.currentRSSI else { return 0 }
        return min(1, max(0, (rssi + 100) / 60))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("连接状态") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(service.isConnected ? Color.green : Color.gray)
                            .frame(width: 9, height: 9)
                        Text(service.state.label)
                    }
                    LabeledContent("设备", value: deviceName ?? "—")
                    LabeledContent("蓝牙强度") {
                        Text(service.currentRSSI.map { "\(Int($0)) dBm" } ?? "未连接")
                            .monospacedDigit()
                    }
                    LabeledContent("电瓶电压") {
                        Text(service.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "—")
                            .monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.gray.opacity(0.25))
                            Capsule()
                                .fill(service.isConnected ? Color.green : Color.gray)
                                .frame(width: geo.size.width * rssiFraction)
                        }
                    }
                    .frame(height: 8)
                    .animation(.easeInOut(duration: 0.3), value: service.currentRSSI)
                }
                Section("感应模式") {
                    LabeledContent("走近开锁 / 走远上锁", value: service.proximityEnabled ? "已开启" : "已关闭")
                    if service.proximityEnabled {
                        LabeledContent("开锁阈值", value: "\(Int(service.effectiveUnlockThreshold)) dBm")
                        LabeledContent("上锁阈值", value: "\(Int(service.effectiveLockThreshold)) dBm")
                    }
                }
                Section {
                    Button("扫描连接") { service.start() }
                    Button("刷新状态") { service.refreshStatus() }
                }
            }
            .navigationTitle("蓝牙钥匙状态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { service.refreshStatus() }
        }
    }
}

struct GarageView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("chery.colorScheme") private var colorSchemeMode = "system"
    @AppStorage("chery.holdEngineControl") private var holdEngineControl = true
    @AppStorage("chery.holdUnlockControl") private var holdUnlockControl = true
    @AppStorage("chery.tyreUnit") private var tyreUnitRaw = TyrePressureUnit.bar.rawValue
    @ObservedObject private var macroStore = VehicleMacroStore.shared
    @ObservedObject private var homeTopLayout = HomeTopLayoutStore.shared
    @ObservedObject private var boxKey = AftermarketBoxKeyService.shared
    @ObservedObject private var alertRouter = VehicleAlertRouter.shared
    @State private var showBoxNotConnected = false
    @State private var showBoxStatus = false
    @State private var pendingConfirm: VehicleAction?
    @State private var pendingMacro: VehicleMacro?
    @State private var editingMacro: VehicleMacro?
    @State private var showingNewMacro = false
    @State private var showHomeTopLayout = false
    @State private var showClimate = false
    @State private var closureOperation: String?
    @State private var showLocation = false
    @State private var homeSegment = 0
    @State private var homeButtons: [HomeControlButton] = HomeControlButtonStore.load()
    @State private var editingHomeButtons = false
    @State private var draggingHomeButton: HomeControlButton?
    @State private var replacingHomeButton: HomeControlButton?
    @State private var homeEditEnteredAt: Date?
    @State private var lastHandledAlertRequest = 0
    #if BLUETOOTH_KEYS_ENABLED
    @State private var showBluetoothKey = false
    #endif

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        ZStack(alignment: .top) {
            theme.background.ignoresSafeArea()

            // Dynamic Ambient Studio Spotlight reacting to live vehicle state
            RadialGradient(
                colors: [ambientAuraColor(theme: theme).opacity(theme.isDark ? 0.16 : 0.10), .clear],
                center: UnitPoint(x: 0.5, y: 0.34),
                startRadius: 16,
                endRadius: 270
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.55), value: model.snapshot.isEngineRunning)
            .animation(.easeInOut(duration: 0.55), value: model.snapshot.isAirOn)
            .animation(.easeInOut(duration: 0.55), value: model.snapshot.isLocked)

            ScrollView(showsIndicators: false) {
              VStack(spacing: 14) {
                topBar(theme: theme)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)

                if let car = model.selected {
                    carStageSection(car: car, theme: theme)

                    statsCard(car: car, theme: theme)
                        .padding(.horizontal, 14)

                    if !macroStore.macros.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(macroStore.macros) { macro in
                                    let isRunningThis = macroStore.runningMacroID == macro.id
                                    Button {
                                        if isRunningThis { macroStore.cancelRunning() }
                                        else { pendingMacro = macro }
                                    } label: {
                                        HStack(spacing: 6) {
                                            if isRunningThis { ProgressView().controlSize(.mini) }
                                            else { Image(systemName: macro.icon).foregroundStyle(theme.accent) }
                                            Text(isRunningThis ? "停止" : macro.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(theme.primaryText)
                                        }
                                        .padding(.horizontal, 16).padding(.vertical, 10)
                                        .background(theme.pillSurface, in: Capsule())
                                        .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
                                    }
                                    .contextMenu {
                                        Button { editingMacro = macro } label: { Label("编辑组合", systemImage: "pencil") }
                                        Button(role: .destructive) { macroStore.delete(macro.id) } label: { Label("删除组合", systemImage: "trash") }
                                    }
                                    .disabled((controlsDisabled && !isRunningThis) || (macroStore.runningMacroID != nil && !isRunningThis))
                                }
                                Button { showingNewMacro = true } label: {
                                    Image(systemName: "plus").frame(width: 38, height: 38)
                                        .background(theme.pillSurface, in: Circle())
                                }
                            }.padding(.horizontal, 14)
                        }
                    }

                    segmentBar(theme: theme).padding(.horizontal, 14)

                    if homeSegment == 0 {
                        controlSection(car: car, theme: theme).padding(.horizontal, 14)
                    } else if homeSegment == 1 {
                        VStack(spacing: 10) {
                            telemetrySection(car: car, theme: theme)
                        }.padding(.horizontal, 4)
                    } else {
                        statusSection(car: car, theme: theme).padding(.horizontal, 14)
                    }
                    Spacer(minLength: 12)
                } else {
                    Spacer()
                    ContentUnavailableView(
                        "暂无绑定车辆",
                        systemImage: "car.2",
                        description: Text("点击右上角刷新，或检查官方 App 绑定状态。")
                    )
                    Spacer()
                }
              }
            }

            if model.banner != .idle {
                FloatingToast(
                    banner: model.banner,
                    theme: theme,
                    onQuery: { Task { await model.checkPendingReceipt() } },
                    onDismiss: { Task { await model.dismissPendingCommand() } }
                )
                .padding(.top, 56)
                .padding(.horizontal, 18)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.banner)
        .alert("蓝牙盒子未连接", isPresented: $showBoxNotConnected) {
            Button("扫描连接") { boxKey.start() }
            Button("知道了", role: .cancel) {}
        } message: {
            Text("当前状态：\(boxKey.state.label)。连上盒子后再点蓝牙开锁/关锁。")
        }
        .onAppear {
            model.requestAutomaticRefresh()
            // 冷启动点通知进来时 onChange 可能已错过，按计数补处理一次。
            if alertRouter.statusRequestCount != lastHandledAlertRequest {
                lastHandledAlertRequest = alertRouter.statusRequestCount
                homeSegment = 2
            }
        }
        .onChange(of: alertRouter.statusRequestCount) { _, count in
            lastHandledAlertRequest = count
            homeSegment = 2
        }
        .confirmationDialog(closureOperation == "tailgate" ? "尾门控制" : "天窗控制", isPresented: Binding(get: { closureOperation != nil }, set: { if !$0 { closureOperation = nil } }), titleVisibility: .visible) {
            if closureOperation == "tailgate", let car = model.selected {
                if model.permissions(for: car).allows("basic:tailgateOpen", vehicle: car) {
                    Button("打开尾门") { closureOperation = nil; trigger(.tailgateOpen) }
                }
                if model.permissions(for: car).allows("basic:tailgateClose", vehicle: car) {
                    Button("关闭尾门") { closureOperation = nil; trigger(.tailgateClose) }
                }
            } else if let car = model.selected {
                Button("打开天窗") { closureOperation = nil; sendSunroof("1", title: "打开天窗", car: car) }
                Button("天窗通风") { closureOperation = nil; sendSunroof("2", title: "天窗通风", car: car) }
                Button("关闭天窗") { closureOperation = nil; sendSunroof("0", title: "关闭天窗", car: car) }
            }
            Button("取消", role: .cancel) { closureOperation = nil }
        } message: { Text("仅适用于车辆具备对应硬件及远控权限的情况；尾门解锁不等于电动开闭。") }

        .confirmationDialog(
            pendingConfirm.map { "确认\($0.title)？" } ?? "确认操作",
            isPresented: Binding(
                get: { pendingConfirm != nil },
                set: { if !$0 { pendingConfirm = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let action = pendingConfirm {
                Button("确认\(action.title)", role: action == .engineStart || action == .unlock ? .destructive : nil) {
                    pendingConfirm = nil
                    Task { await model.perform(action, airTemp: model.airTemperature) }
                }
            }
            Button("取消", role: .cancel) { pendingConfirm = nil }
        } message: {
            if let action = pendingConfirm {
                Text(model.isDemo ? "演示模式：仅模拟更新界面状态。" : action.confirmHint(for: model.selected))
            }
        }
        .confirmationDialog(
            pendingMacro.map { "执行「\($0.name)」？" } ?? "确认执行组合",
            isPresented: Binding(
                get: { pendingMacro != nil },
                set: { if !$0 { pendingMacro = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let macro = pendingMacro {
                Button("按顺序执行（\(macro.steps.count) 步）") {
                    pendingMacro = nil
                    macroStore.run(macro, model: model)
                }
                Button("编辑此组合") {
                    editingMacro = macro
                    pendingMacro = nil
                }
            }
            Button("取消", role: .cancel) { pendingMacro = nil }
        } message: {
            if let macro = pendingMacro {
                Text("将依次执行：\(macro.summary)\n若任一步骤失败或未确认，会自动停止后续步骤。")
            }
        }
        .sheet(isPresented: $showingNewMacro) {
            MacroEditorSheet(existing: nil)
        }
        .sheet(item: $editingMacro) { macro in
            MacroEditorSheet(existing: macro)
        }
        .sheet(item: $replacingHomeButton) { current in
            if let car = model.selected {
                homeButtonReplaceSheet(current: current, car: car)
            }
        }
        .sheet(isPresented: $showBoxStatus) {
            BoxKeyStatusSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showClimate) {
            ClimateSheet()
                .environmentObject(model)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showLocation) {
            LocationSheet()
                .environmentObject(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHomeTopLayout) {
            NavigationStack {
                HomeTopLayoutSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { showHomeTopLayout = false }
                        }
                    }
            }
            .environmentObject(model)
        }
        #if BLUETOOTH_KEYS_ENABLED
        .sheet(isPresented: $showBluetoothKey) {
            NavigationStack {
                SelfKeyView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showBluetoothKey = false }
                        }
                    }
            }
            .environmentObject(model)
        }
        #endif

    }


    private var batteryVoltageCaption: String {
        guard let updatedAt = boxKey.batteryVoltageUpdatedAt else { return "连上盒子后显示" }
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(updatedAt) ? "HH:mm" : "MM-dd HH:mm"
        return boxKey.isConnected ? "实时 · \(formatter.string(from: updatedAt))"
                                  : "上次 · \(formatter.string(from: updatedAt))"
    }

    private func statsCard(car: Vehicle, theme: StudioTheme) -> some View {
        // 第四格宽度有限，文案缩短为「已锁·已熄火」式，避免溢出统计卡
        let lockText = model.snapshot.isLocked == true ? "已锁" : model.snapshot.isLocked == false ? "未锁" : "未知"
        let engineText = model.snapshot.isEngineRunning == true ? "发动中" : model.snapshot.isEngineRunning == false ? "已熄火" : nil
        let statusText = engineText.map { "\(lockText)·\($0)" } ?? lockText
        return VStack(spacing: 10) {
            HStack(spacing: 0) {
                statCell(value: model.snapshot.fuelPercent, label: "油量 %", theme: theme)
                Divider().frame(height: 36)
                statCell(value: model.snapshot.rangeKm, label: "续航 km", theme: theme)
                Divider().frame(height: 36)
                statCell(value: model.snapshot.odometerKm, label: "里程 km", theme: theme)
                Divider().frame(height: 36)
                statusCell(value: statusText,
                           label: "车辆状态",
                           color: model.snapshot.isLocked == true ? Color.green : Color.orange,
                           theme: theme)
            }
            Divider().padding(.horizontal, 16)
            HStack(spacing: 6) {
                Image(systemName: "car.batteryblock")
                    .foregroundStyle(theme.secondaryText)
                Text("电瓶电压")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                Text(boxKey.batteryVoltage.map { String(format: "%.1f V", $0) } ?? "—")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)
                Spacer()
                Text(batteryVoltageCaption)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 14)
        .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.borderGradient, lineWidth: 1))
        .onLongPressGesture(minimumDuration: 0.45) { showHomeTopLayout = true }
    }

    private func statCell(value: String, label: String, theme: StudioTheme) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.title3.bold()).foregroundStyle(theme.primaryText).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity)
    }

    private func statusCell(value: String, label: String, color: Color, theme: StudioTheme) -> some View {
        VStack(alignment: .center, spacing: 3) {
            HStack(alignment: .center, spacing: 4) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(value)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                    .lineLimit(1).allowsTightening(true).minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            Text(label).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)：\(value)")
    }

    private func segmentBar(theme: StudioTheme) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(["控车", "能源", "状态"].enumerated()), id: \.offset) { index, title in
                Button { homeSegment = index } label: {
                    Text(title).font(.headline)
                        .foregroundStyle(homeSegment == index ? Color.white : theme.secondaryText)
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(homeSegment == index ? Color.blue : Color.clear, in: Capsule())
                }
            }
        }
        .padding(4)
        .background(theme.pillSurface, in: Capsule())
        .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
    }

    // 首页控车按钮：长按任意按钮进入编辑模式，可删除（左上角减号）、
    // 拖动排序、点「添加」补回或新增；选择与顺序持久化（HomeControlButtonStore）。
    // 前四个按钮大卡排布、其余三列网格，排序即决定哪些按钮占大卡位。
    private func visibleHomeButtons(car: Vehicle) -> [HomeControlButton] {
        // 尾门/开窗/空调开关按渠道兼容过滤（智云关尾门、QQ 尾门等不显示）；
        // 其余按钮保持原首页行为，不额外过滤。
        homeButtons.filter { isHomeButtonAvailable($0, car: car) }
    }

    private func addableHomeButtons(car: Vehicle) -> [HomeControlButton] {
        HomeControlButton.allCases.filter { !homeButtons.contains($0) && isHomeButtonAvailable($0, car: car) }
    }

    private func isHomeButtonAvailable(_ button: HomeControlButton, car: Vehicle) -> Bool {
        switch button {
        case .tailgateOpen, .tailgateClose, .windowOpen, .airOn, .airOff:
            guard let action = button.vehicleAction else { return false }
            return ControlLibrary.allows("basic:" + action.rawValue, vehicle: car)
        default:
            return true
        }
    }

    private func persistHomeButtons() {
        HomeControlButtonStore.save(homeButtons)
    }

    @ViewBuilder
    private func controlSection(car: Vehicle, theme: StudioTheme) -> some View {
        let visible = visibleHomeButtons(car: car)
        VStack(spacing: 10) {
            if editingHomeButtons {
                HStack(spacing: 12) {
                    Text("编辑首页按钮").font(.headline).foregroundStyle(theme.primaryText)
                    Spacer()
                    Button("恢复默认") {
                        homeButtons = HomeControlButton.defaultButtons
                        persistHomeButtons()
                    }.font(.subheadline)
                    Button("完成") { editingHomeButtons = false }
                        .font(.subheadline.weight(.semibold))
                }
                Text("点按钮更换功能，拖动排序，点左上角减号删除，点下方添加补回。前四个为大卡。")
                    .font(.caption).foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if visible.isEmpty && !editingHomeButtons {
                Text("首页按钮已删光，长按这里添加")
                    .font(.subheadline).foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                    .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 20))
                    .onLongPressGesture(minimumDuration: 0.45) { enterHomeButtonEditing() }
            }
            // 前四个大卡（两列），其余网格（三列）
            let bigButtons = Array(visible.prefix(4))
            ForEach(Array(stride(from: 0, to: bigButtons.count, by: 2)), id: \.self) { row in
                HStack(spacing: 10) {
                    homeButtonCard(bigButtons[row], big: true, car: car, theme: theme)
                    if row + 1 < bigButtons.count {
                        homeButtonCard(bigButtons[row + 1], big: true, car: car, theme: theme)
                    } else {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            let gridButtons = Array(visible.dropFirst(4))
            if !gridButtons.isEmpty {
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(gridButtons) { button in
                        homeButtonCard(button, big: false, car: car, theme: theme)
                    }
                }
            }
            if editingHomeButtons {
                let addable = addableHomeButtons(car: car)
                if addable.isEmpty {
                    Text("可添加的按钮都已在首页").font(.caption).foregroundStyle(theme.secondaryText)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 10) {
                        ForEach(addable) { button in
                            Button {
                                homeButtons.append(button)
                                persistHomeButtons()
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: "plus.circle.fill").foregroundStyle(Color.green)
                                    Text(button.title).font(.subheadline.weight(.medium))
                                        .foregroundStyle(theme.primaryText).lineLimit(1).minimumScaleFactor(0.7)
                                }
                                .padding(.vertical, 16).frame(maxWidth: .infinity)
                                .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 20))
                                .overlay(RoundedRectangle(cornerRadius: 20)
                                    .stroke(Color.green.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: homeButtons)
        .animation(.snappy(duration: 0.25), value: editingHomeButtons)
    }

    private func enterHomeButtonEditing() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        homeEditEnteredAt = Date()
        editingHomeButtons = true
    }

    private func handleHomeButtonTap(_ button: HomeControlButton, spec: HomeButtonSpec) {
        if editingHomeButtons {
            // 长按松手时按钮的 tap 也会触发，刚进入编辑的这一次不打开更换列表。
            if let enteredAt = homeEditEnteredAt, Date().timeIntervalSince(enteredAt) < 0.8 { return }
            replacingHomeButton = button
        } else {
            spec.action()
        }
    }

    @ViewBuilder
    private func homeButtonReplaceSheet(current: HomeControlButton, car: Vehicle) -> some View {
        NavigationStack {
            List {
                Section {
                    ForEach(HomeControlButton.allCases.filter { $0 == current || isHomeButtonAvailable($0, car: car) }) { candidate in
                        Button {
                            replaceHomeButton(current, with: candidate)
                            replacingHomeButton = nil
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: candidate.icon)
                                    .frame(width: 28)
                                Text(candidate.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if candidate == current {
                                    Text("当前").font(.caption).foregroundStyle(.secondary)
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                } else if homeButtons.contains(candidate) {
                                    Text("与首页交换").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("选择后替换「\(current.title)」这个位置；选已在首页的功能会与它交换位置。")
                }
            }
            .navigationTitle("更换功能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { replacingHomeButton = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func replaceHomeButton(_ current: HomeControlButton, with candidate: HomeControlButton) {
        guard candidate != current, let currentIndex = homeButtons.firstIndex(of: current) else { return }
        if let candidateIndex = homeButtons.firstIndex(of: candidate) {
            homeButtons.swapAt(currentIndex, candidateIndex)
        } else {
            homeButtons[currentIndex] = candidate
        }
        persistHomeButtons()
    }

    @ViewBuilder
    private func homeButtonCard(_ button: HomeControlButton, big: Bool, car: Vehicle, theme: StudioTheme) -> some View {
        let spec = homeButtonSpec(button, car: car)
        // 关键：onDrag 本身靠长按启动，未编辑时若也挂上，长按会先进入系统拖动
        // 预览（截图里的悬浮卡片），编辑模式永远进不去、只能拖排序。
        // 因此拖放修饰符只在编辑模式下挂载；未编辑时长按只进编辑模式。
        if editingHomeButtons {
            homeButtonCardBase(button, big: big, spec: spec, theme: theme)
                .onDrag {
                    draggingHomeButton = button
                    return NSItemProvider(object: button.rawValue as NSString)
                }
                .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                    guard let source = draggingHomeButton, source != button,
                          let from = homeButtons.firstIndex(of: source),
                          let to = homeButtons.firstIndex(of: button) else { return false }
                    homeButtons.move(fromOffsets: IndexSet(integer: from),
                                     toOffset: to > from ? to + 1 : to)
                    draggingHomeButton = nil
                    persistHomeButtons()
                    return true
                }
        } else {
            homeButtonCardBase(button, big: big, spec: spec, theme: theme)
        }
    }

    @ViewBuilder
    private func homeButtonCardBase(_ button: HomeControlButton, big: Bool,
                                    spec: HomeButtonSpec, theme: StudioTheme) -> some View {
        Group {
            if big {
                homeBigCard(title: spec.title, subtitle: spec.subtitle, icon: spec.icon,
                            tint: spec.tint, theme: theme, loading: spec.loading) {
                    handleHomeButtonTap(button, spec: spec)
                }
            } else {
                homeGridCard(title: spec.title, icon: spec.icon, tint: spec.tint,
                             theme: theme, loading: spec.loading) {
                    handleHomeButtonTap(button, spec: spec)
                }
            }
        }
        .opacity(button.isBluetooth && !boxKey.isConnected && !editingHomeButtons ? 0.65 : 1)
        .disabled(!editingHomeButtons && !button.isBluetooth && controlsDisabled)
        .overlay(alignment: .topLeading) {
            if editingHomeButtons {
                Button {
                    homeButtons.removeAll { $0 == button }
                    persistHomeButtons()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3).foregroundStyle(Color.red)
                        .background(Circle().fill(Color.white).padding(2))
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: -6)
                .accessibilityLabel("删除\(button.title)")
            }
        }
        .overlay {
            if editingHomeButtons {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(theme.secondaryText.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                if !editingHomeButtons { enterHomeButtonEditing() }
            }
        )
    }

    private struct HomeButtonSpec {
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let loading: Bool
        let action: () -> Void
    }

    private func homeButtonSpec(_ button: HomeControlButton, car: Vehicle) -> HomeButtonSpec {
        let isLocked = model.snapshot.isLocked
        let running = model.snapshot.isEngineRunning == true
        switch button {
        case .remoteLockToggle:
            return HomeButtonSpec(title: isLocked == true ? "远程解锁" : "远程上锁",
                                  subtitle: isLocked == true ? "当前已上锁" : "当前未上锁",
                                  icon: isLocked == true ? "lock.fill" : "lock.open.fill",
                                  tint: .green,
                                  loading: model.activeAction == .lock || model.activeAction == .unlock) {
                trigger(isLocked == true ? .unlock : .lock)
            }
        case .remoteEngineToggle:
            return HomeButtonSpec(title: running ? "远程熄火" : "远程启动",
                                  subtitle: running ? "发动机运行中" : "远程预热 / 供电",
                                  icon: "power", tint: .blue,
                                  loading: model.activeAction == .engineStart || model.activeAction == .engineStop) {
                trigger(running ? .engineStop : .engineStart)
            }
        case .bluetoothUnlock:
            return HomeButtonSpec(title: "蓝牙开锁",
                                  subtitle: boxKey.isConnected ? "盒子已连接" : "盒子未连接",
                                  icon: "lock.open.fill", tint: .purple, loading: false) {
                boxManual(.unlock)
            }
        case .bluetoothLock:
            return HomeButtonSpec(title: "蓝牙关锁",
                                  subtitle: boxKey.isConnected ? "盒子已连接" : "盒子未连接",
                                  icon: "lock.fill", tint: .purple, loading: false) {
                boxManual(.lock)
            }
        case .climate:
            return HomeButtonSpec(title: "空调调温", subtitle: "", icon: "thermometer.snowflake",
                                  tint: .cyan, loading: false) { showClimate = true }
        case .windowVent:
            return HomeButtonSpec(title: "车窗通风", subtitle: "", icon: "wind", tint: .teal,
                                  loading: model.activeAction == .windowVent) { trigger(.windowVent) }
        case .windowClose:
            return HomeButtonSpec(title: "一键关窗", subtitle: "", icon: "arrow.up.to.line", tint: .blue,
                                  loading: model.activeAction == .windowClose) { trigger(.windowClose) }
        case .windowOpen:
            return HomeButtonSpec(title: "一键开窗", subtitle: "", icon: "arrow.down.to.line", tint: .blue,
                                  loading: model.activeAction == .windowOpen) { trigger(.windowOpen) }
        case .findCar:
            return HomeButtonSpec(title: "闪灯鸣笛", subtitle: "", icon: "speaker.wave.3.fill", tint: .indigo,
                                  loading: model.activeAction == .findCar) { trigger(.findCar) }
        case .tailgateOpen:
            return HomeButtonSpec(title: "远程打开尾门", subtitle: "", icon: "car.rear", tint: .orange,
                                  loading: model.activeAction == .tailgateOpen) { trigger(.tailgateOpen) }
        case .tailgateClose:
            return HomeButtonSpec(title: "远程关闭尾门", subtitle: "", icon: "car.rear", tint: .orange,
                                  loading: model.activeAction == .tailgateClose) { trigger(.tailgateClose) }
        case .airOn:
            return HomeButtonSpec(title: "开启空调", subtitle: "", icon: "fan.fill", tint: .cyan,
                                  loading: model.activeAction == .airOn) { trigger(.airOn) }
        case .airOff:
            return HomeButtonSpec(title: "关闭空调", subtitle: "", icon: "fan.fill", tint: .gray,
                                  loading: model.activeAction == .airOff) { trigger(.airOff) }
        case .location:
            return HomeButtonSpec(title: "车辆位置", subtitle: "", icon: "location.fill", tint: .green,
                                  loading: false) { showLocation = true }
        }
    }

    /// 首页盒子手动开关锁：直发 service 手动命令，不走感应判定；
    /// 未连接不发帧，刷新状态后弹提示（提示里可点扫描连接）。
    private func boxManual(_ command: AftermarketBoxKeyService.Command) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if boxKey.isConnected {
            boxKey.send(command)
        } else {
            boxKey.refreshStatus()
            showBoxNotConnected = true
        }
    }

    private func homeBigCard(title: String, subtitle: String, icon: String, tint: Color, theme: StudioTheme,
                             loading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(tint.opacity(0.16)).frame(width: 52, height: 52)
                    if loading { ProgressView() } else { Image(systemName: icon).font(.title3).foregroundStyle(tint) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(theme.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(theme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private func homeGridCard(title: String, icon: String, tint: Color, theme: StudioTheme,
                              loading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(tint.opacity(0.14)).frame(width: 48, height: 48)
                    if loading { ProgressView() } else { Image(systemName: icon).foregroundStyle(tint) }
                }
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(theme.primaryText)
            }
            .padding(.vertical, 16).frame(maxWidth: .infinity)
            .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        }.buttonStyle(.plain)
    }

    // 门/窗状态小格：浅灰底（tileSurface，与卡片白底区分）+ 标题/状态两行，门窗共用统一排版
    private func closureCell(title: String, value: String, color: Color, theme: StudioTheme) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.caption).foregroundStyle(theme.secondaryText)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value)
                .font(.subheadline.weight(.semibold)).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func statusSection(car: Vehicle, theme: StudioTheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.snapshot.tyres.isEmpty {
                TyreStatusStrip(readings: model.snapshot.tyres)
            }
            let closure = VehicleClosureStatus(snapshot: model.snapshot)
            Label(closure.hasUnclosed ? closure.title : "门窗已关闭",
                  systemImage: closure.hasUnclosed ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                .foregroundStyle(closure.hasUnclosed ? theme.statusWarn : Color.green)
            // 具体哪扇门未关：四门 + 尾箱逐个显示（云端 frontLeftDoor 等单独字段）
            let doorReadings = closure.readings.filter { $0.kind != .window }
            if !doorReadings.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(doorReadings) { reading in
                        closureCell(title: reading.title,
                                    value: reading.state == .closed ? "已关好" : reading.label,
                                    color: reading.state == .notClosed ? theme.statusWarn
                                           : reading.state == .closed ? Color.green : theme.secondaryText,
                                    theme: theme)
                    }
                }
            }
            // 四扇车窗逐个显示（云端 frontLeftWindowState 等单独字段，已解析进 windowReadings）；
            // 与车门同款小格、四扇一排对齐；无逐扇数据时才退回车窗汇总一行。
            if !model.snapshot.windowReadings.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(model.snapshot.windowReadings) { reading in
                        closureCell(title: reading.position.title + "车窗",
                                    value: reading.state == .closed ? "已关好" : reading.label,
                                    color: reading.state == .closed ? Color.green
                                           : reading.state == .unknown ? theme.secondaryText
                                           : theme.statusWarn,
                                    theme: theme)
                    }
                }
            } else if let windowState = model.snapshot.windowState {
                Label("车窗：\(windowState)", systemImage: "window.vertical.closed")
                    .foregroundStyle(theme.primaryText)
            }
            Text("更新于 \(model.snapshot.updatedAt)")
                .font(.caption).foregroundStyle(theme.secondaryText)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
    }

    @ViewBuilder
    private func telemetrySection(car: Vehicle, theme: StudioTheme) -> some View {
        TelemetryPillBar(
            car: car,
            snapshot: model.snapshot,
            theme: theme,
            slots: homeTopLayout.config.slots
        )
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .onLongPressGesture(minimumDuration: 0.45) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showHomeTopLayout = true
        }

        // 平均油耗（云端 averageFuel，L/100km，已解析进 averageFuelConsumption）：
        // 能源页固定显示；纯电不显示，车况条已自选油耗栏位时不重复。
        if !car.isPureElectric
            && !homeTopLayout.config.slots.contains(where: { $0.fieldKey == "average_fuel" }) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.orange.opacity(0.16)).frame(width: 52, height: 52)
                    Image(systemName: "fuelpump.fill").font(.title3).foregroundStyle(Color.orange)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("平均油耗").font(.headline).foregroundStyle(theme.primaryText)
                    Text(model.snapshot.averageFuelConsumption == "—" ? "云端未上报" : "云端上报")
                        .font(.caption).foregroundStyle(theme.secondaryText)
                }
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(model.snapshot.averageFuelConsumption)
                        .font(.title2.bold()).foregroundStyle(theme.primaryText)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("L/100km").font(.caption).foregroundStyle(theme.secondaryText)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
            .padding(.horizontal, 18)
            .padding(.top, 10)
        }

        HStack(spacing: 6) {
            Image(systemName: model.isDemo ? "play.circle" : "cloud")
            Text(model.isDemo ? "演示车况" : (model.snapshot.freshnessNotice ?? "云端车况 · 按车辆上报时间显示"))
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 18)
        .padding(.top, 4)
        #if BLUETOOTH_KEYS_ENABLED
        #if DEBUG
        HomeKeyConnectionNotice(vin: car.vin, theme: theme) {
            showBluetoothKey = true
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        #else
        if !model.isDemo {
            HomeKeyConnectionNotice(vin: car.vin, theme: theme) {
                showBluetoothKey = true
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
        }
        #endif
        #endif

        // Hybrid electric strip OR EV CLTC/WLTC detail strip
        if model.snapshot.hasElectricEnergy && !car.isPureElectric {
            HybridElectricStrip(snapshot: model.snapshot, theme: theme)
                .padding(.horizontal, 18)
                .padding(.top, 6)
        } else if car.isPureElectric && (model.snapshot.electricRangeCltcKm != "—" || model.snapshot.electricRangeWltcKm != "—") {
            HStack(spacing: 12) {
                if model.snapshot.electricRangeCltcKm != "—" {
                    Text("CLTC \(model.snapshot.electricRangeCltcKm) km")
                }
                if model.snapshot.electricRangeWltcKm != "—" {
                    Text("WLTC \(model.snapshot.electricRangeWltcKm) km")
                }
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(theme.secondaryText)
            .padding(.top, 4)
        }

        // Closure warning badge if present
        let closure = VehicleClosureStatus(snapshot: model.snapshot)
        if closure.hasUnclosed {
            HStack(spacing: 8) {
                Label(closure.unclosedDetail.isEmpty ? closure.title : closure.unclosedDetail, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.statusWarn)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.statusWarn.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.top, 5)
        }
    }

    @ViewBuilder
    private func carStageSection(car: Vehicle, theme: StudioTheme) -> some View {
        Studio3DCarView(
            car: car,
            snapshot: model.snapshot,
            vin: car.vin,
            vehicleName: car.name,
            theme: theme,
            tyres: model.snapshot.tyres,
            isFlashing: model.activeAction == .findCar,
            isEngineRunning: model.snapshot.isEngineRunning == true,
            isLocked: model.snapshot.isLocked,
            updatedAt: model.snapshot.updatedAt,
            onCustomizeBadges: { showHomeTopLayout = true }
        )
    }

    private func sendSunroof(_ value: String, title: String, car: Vehicle) {
        if car.isZhiyun {
            let action = value == "0" ? "zhiyun:sunroofClose" : value == "2" ? "zhiyun:sunroofVent" : "zhiyun:sunroofOpen"
            sendConfigured(title: title, action: action, params: [:], for: car)
            return
        }
        let type = car.sunroofType ?? "0"
        sendConfigured(title: title, action: "sunroof", params: ["skylightType": .string(type), "controlType": .string(value)], for: car)
    }

    private var controlsDisabled: Bool {
        model.isBusy || (!model.isDemo && (model.pendingTicket != nil || model.selected?.supportsRemoteControl != true))
    }

    private func ambientAuraColor(theme: StudioTheme) -> Color {
        if model.activeAction == .findCar { return .white }
        if model.snapshot.isEngineRunning == true { return theme.statusReady }
        if model.snapshot.isAirOn == true { return theme.accent }
        if model.snapshot.isLocked == false { return theme.statusWarn }
        return theme.accent
    }

    /// 右上角蓝牙盒子状态胶囊：状态 + RSSI 强度，实时跟随 service；
    /// 点按弹出状态窗口（连接状态/设备名/RSSI/感应设置，扫描与刷新在弹窗内）。
    private func boxStatusCapsule(theme: StudioTheme) -> some View {
        Button {
            showBoxStatus = true
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(boxKey.isConnected ? Color.green : Color.gray)
                    .frame(width: 7, height: 7)
                Text(boxStatusText)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(theme.pillSurface, in: Capsule())
            .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
            .shadow(color: theme.cardShadow, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("蓝牙盒子\(boxKey.state.label)")
    }

    private var boxStatusText: String {
        switch boxKey.state {
        case .connected:
            if let rssi = boxKey.currentRSSI { return "蓝牙 \(Int(rssi)) dBm" }
            return "蓝牙已连接"
        case .scanning: return "扫描中"
        case .connecting: return "连接中"
        case .bluetoothOff: return "蓝牙未开"
        case .idle: return "未连接"
        case .error: return "蓝牙错误"
        }
    }

    private func topBar(theme: StudioTheme) -> some View {
        HStack(spacing: 10) {
            if model.vehicles.count > 1, let car = model.selected {
                Menu {
                    ForEach(model.vehicles) { item in
                        Button {
                            model.selectVehicle(item)
                        } label: {
                            HStack {
                                Text("\(item.name) · \(item.shortVIN)")
                                if item == car { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(car.name)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(theme.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .truncationMode(.tail)
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.pillSurface, in: Capsule())
                    .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 6, y: 2)
                }
                .disabled(model.isBusy)
            } else {
                Text(model.selected?.name ?? "瑞行车控")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.pillSurface, in: Capsule())
                    .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
            }

            if model.isDemo {
                Text("DEMO")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.pillSurface, in: Capsule())
            }

            Spacer()

            boxStatusCapsule(theme: theme)

            // Quick Light/Dark Toggle
            Button {
                colorSchemeMode = theme.isDark ? "light" : "dark"
            } label: {
                Image(systemName: theme.isDark ? "sun.max" : "moon.stars")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.primaryText.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .background(theme.pillSurface, in: Circle())
                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 6, y: 2)
            }

            Button {
                Task { await model.refresh(recordHistory: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.primaryText.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .background(theme.pillSurface, in: Circle())
                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 6, y: 2)
            }
            .disabled(model.isBusy)
        }
    }

    private func trigger(_ action: VehicleAction, skipConfirm: Bool = false) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if (model.confirmAllActions || action == .tailgateOpen) && !skipConfirm {  // 远程开尾门必确认防误触
            pendingConfirm = action
        } else {
            Task { await model.perform(action, airTemp: model.airTemperature) }
        }
    }

    private func sendConfigured(title: String, action: String, params: [String: JSON], for car: Vehicle) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let control = ConfiguredControl(title: title, action: action, parameters: params)
        Task { await model.performConfigured(control, expectedVehicleID: car.controlID) }
    }
}

#if BLUETOOTH_KEYS_ENABLED
private struct BluetoothKeyStatusButton: View {
    let theme: StudioTheme
    let action: () -> Void
    @ObservedObject private var channel = SelfKeyChannel.shared
    @State private var pulse = false

    private var isConnected: Bool { channel.isConnectionVerified }
    private var isConnecting: Bool { !isConnected && channel.running }
    private var isDaemon: Bool { !isConnected && !isConnecting && channel.daemonRunning }

    private var tint: Color {
        if isConnected { return theme.statusReady }
        if isConnecting || isDaemon { return theme.accent }
        return theme.tertiaryText
    }

    private var accessibilityStatus: String {
        if isConnected { return "已连接" }
        if isConnecting { return "连接中" }
        if isDaemon { return "自动守护中" }
        return "未连接"
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if isConnecting {
                    Circle()
                        .stroke(tint.opacity(pulse ? 0.0 : 0.72), lineWidth: 1.8)
                        .frame(width: 34, height: 34)
                        .scaleEffect(pulse ? 1.42 : 1.0)
                } else if isDaemon {
                    Circle()
                        .stroke(tint.opacity(pulse ? 0.45 : 0.14), lineWidth: 1.4)
                        .frame(width: 38, height: 38)
                }

                Image(systemName: isConnected ? "key.radiowaves.forward.fill" : "key.horizontal.fill")
                    .font(.system(size: 13.5, weight: isConnected || isConnecting ? .semibold : .medium))
                    .foregroundStyle(isConnected || isConnecting || isDaemon ? tint : theme.primaryText.opacity(0.86))
                    .frame(width: 34, height: 34)
                    .background(
                        (isConnected || isConnecting || isDaemon)
                            ? AnyShapeStyle(tint.opacity(isConnected ? (theme.isDark ? 0.24 : 0.18) : (theme.isDark ? 0.16 : 0.12)))
                            : AnyShapeStyle(theme.pillSurface),
                        in: Circle()
                    )
                    .overlay(
                        Circle().stroke(
                            (isConnected || isConnecting || isDaemon)
                                ? AnyShapeStyle(tint.opacity(isConnected ? 0.85 : 0.6))
                                : AnyShapeStyle(theme.borderGradient),
                            lineWidth: isConnected ? 1.5 : 1.1
                        )
                    )
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(isConnected || isConnecting || isDaemon ? tint : theme.tertiaryText.opacity(0.75))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(theme.background, lineWidth: 1.5))
                            .offset(x: 0, y: 0)
                    }
                    .shadow(
                        color: isConnected ? tint.opacity(0.45) : (isConnecting ? tint.opacity(0.28) : theme.cardShadow),
                        radius: isConnected ? 9 : 6,
                        y: isConnected ? 0 : 2
                    )
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("蓝牙钥匙")
        .accessibilityValue(accessibilityStatus)
        .onAppear { updateAnimation() }
        .onChange(of: isConnecting) { _, _ in updateAnimation() }
        .onChange(of: isDaemon) { _, _ in updateAnimation() }
    }

    private func updateAnimation() {
        pulse = false
        if isConnecting {
            withAnimation(.easeOut(duration: 1.15).repeatForever(autoreverses: false)) {
                pulse = true
            }
        } else if isDaemon {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
#endif

// MARK: - Tab 2: Vehicle Tools & Extended Controls

struct VehicleTabView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var photoStore = VehiclePhotoStore.shared
    @ObservedObject private var macroStore = VehicleMacroStore.shared
    @State private var showLocation = false
    @State private var showPhotoCalibrator = false
    @State private var editingMacro: VehicleMacro?
    @State private var showingNewMacro = false

    private let twoColumns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            ZStack(alignment: .top) {
                theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let car = model.selected {
                            // Vehicle Summary Card
                            HStack(spacing: 14) {
                                Group {
                                    if let custom = photoStore.customImage(for: car.vin) {
                                        Image(uiImage: custom)
                                            .resizable()
                                            .scaledToFit()
                                    } else {
                                        Image(theme.carImageName)
                                            .resizable()
                                            .scaledToFit()
                                    }
                                }
                                .frame(width: 96, height: 54)
                                .background(theme.background, in: RoundedRectangle(cornerRadius: 10))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderGradient, lineWidth: 0.8))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(car.name)
                                        .font(.headline)
                                        .foregroundStyle(theme.primaryText)
                                    Text("VIN ···· \(car.shortVIN)  ·  \(car.platformLabel)")
                                        .font(.caption)
                                        .foregroundStyle(theme.secondaryText)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)

                            if car.isJetour && !model.isDemo {
                                NavigationLink { JetourControlSettingsView(car: car) } label: {
                                    Label("捷途车控密码", systemImage: "lock.shield")
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                }
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 16))
                            }

                            // One-Tap Scene Macros Card
                            HStack {
                                Text("一键组合场景")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                Spacer()
                                if macroStore.macros.isEmpty {
                                    Button("恢复默认") {
                                        macroStore.resetDefaults()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                    .padding(.trailing, 8)
                                }
                                Button {
                                    showingNewMacro = true
                                } label: {
                                    Label("新建", systemImage: "plus")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                if macroStore.macros.isEmpty {
                                    Text("暂无一键组合，点击右上角「新建」或「恢复默认」。")
                                        .font(.caption)
                                        .foregroundStyle(theme.secondaryText)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                }
                                ForEach(Array(macroStore.macros.enumerated()), id: \.element.id) { index, macro in
                                    let isRunning = macroStore.runningMacroID == macro.id
                                    HStack(spacing: 12) {
                                        Button {
                                            if isRunning { macroStore.cancelRunning() }
                                            else { macroStore.run(macro, model: model) }
                                        } label: {
                                            HStack(spacing: 12) {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .fill(theme.accent.opacity(0.15))
                                                        .frame(width: 32, height: 32)
                                                    if isRunning {
                                                        ProgressView().controlSize(.mini).tint(theme.accent)
                                                    } else {
                                                        Image(systemName: macro.icon)
                                                            .font(.system(size: 14, weight: .semibold))
                                                            .foregroundStyle(theme.accent)
                                                    }
                                                }
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(macro.name)
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(theme.primaryText)
                                                    Text(macro.summary)
                                                        .font(.caption2)
                                                        .foregroundStyle(theme.secondaryText)
                                                        .lineLimit(1)
                                                }
                                                Spacer()
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .disabled(model.isBusy && !isRunning)

                                        HStack(spacing: 8) {
                                            Button {
                                                editingMacro = macro
                                            } label: {
                                                Image(systemName: "pencil")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(theme.secondaryText)
                                                    .frame(width: 28, height: 28)
                                                    .background(theme.tileSurface, in: Circle())
                                            }
                                            Button {
                                                withAnimation { macroStore.delete(macro.id) }
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.red)
                                                    .frame(width: 28, height: 28)
                                                    .background(Color.red.opacity(0.12), in: Circle())
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)

                                    if index < macroStore.macros.count - 1 {
                                        Divider().overlay(theme.divider).padding(.leading, 58)
                                    }
                                }
                            }
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)

                            // Comfort 2x2 Grid
                            Text("舒适与车身")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)

                            LazyVGrid(columns: twoColumns, spacing: 12) {
                                StudioFeatureTile(
                                    title: "座椅加热",
                                    subtitle: "主驾 · 10 分钟",
                                    icon: "flame.fill",
                                    tint: theme.statusWarn,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    send(title: "座椅加热", action: "seat", params: ["seatHeatType": .string("1"), "times": .number(10)], for: car)
                                }

                                StudioFeatureTile(
                                    title: "座椅通风",
                                    subtitle: "主驾 · 10 分钟",
                                    icon: "snowflake",
                                    tint: theme.accent,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    send(title: "座椅通风", action: "seat", params: ["seatVentilationType": .string("1"), "times": .number(10)], for: car)
                                }

                                StudioFeatureTile(
                                    title: "前挡除霜",
                                    subtitle: "加热 · 10 分钟",
                                    icon: "windshield.front.and.heat.waves",
                                    tint: theme.accent,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    send(title: "前挡风除霜", action: "front_windshield", params: ["frontWindshieldHeat": .string("1"), "times": .number(10)], for: car)
                                }

                                StudioFeatureTile(
                                    title: "一键降窗",
                                    subtitle: "透气散热",
                                    icon: "arrow.down.to.line",
                                    tint: theme.statusReady,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    Task { await model.perform(.windowOpen) }
                                }
                            }

                            // Tools & Extensions
                            Text("扩展与连接")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                Button {
                                    showLocation = true
                                } label: {
                                    StudioNavRow(
                                        icon: "location.fill",
                                        iconBg: theme.accent,
                                        title: "车辆位置",
                                        subtitle: "查看最近上报停放位置",
                                        theme: theme
                                    )
                                }

                                Divider().overlay(theme.divider).padding(.leading, 58)

                                Button {
                                    showPhotoCalibrator = true
                                } label: {
                                    StudioNavRow(
                                        icon: "photo.badge.plus",
                                        iconBg: theme.accent,
                                        title: "自定义车图与胎压位置",
                                        subtitle: "从相册换车图并拖动对齐四轮胎压",
                                        theme: theme
                                    )
                                }

                                Divider().overlay(theme.divider).padding(.leading, 58)

                                if car.isQQ {
                                    NavigationLink {
                                        QQChargingView(car: car)
                                    } label: {
                                        StudioNavRow(
                                            icon: "bolt.badge.clock.fill",
                                            iconBg: theme.statusReady,
                                            title: "预约充电",
                                            subtitle: "管理每日定时充电计划",
                                            theme: theme
                                        )
                                    }

                                    Divider().overlay(theme.divider).padding(.leading, 58)
                                }

                                NavigationLink {
                                    ControlAreaView(car: car)
                                } label: {
                                    StudioNavRow(
                                        icon: "slider.horizontal.3",
                                        iconBg: theme.statusWarn,
                                        title: "全部车控与自定义",
                                        subtitle: "自由编排主页快捷控制卡片",
                                        theme: theme
                                    )
                                }
                            }
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)
                        } else {
                            ContentUnavailableView("暂无绑定车辆", systemImage: "car.2")
                                .padding(.top, 60)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }

                if model.banner != .idle {
                    FloatingToast(
                        banner: model.banner,
                        theme: theme,
                        onQuery: { Task { await model.checkPendingReceipt() } },
                        onDismiss: { Task { await model.dismissPendingCommand() } }
                    )
                    .padding(.top, 8)
                    .padding(.horizontal, 18)
                }
            }
            .navigationTitle("车辆")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showLocation) {
                LocationSheet()
                    .environmentObject(model)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showPhotoCalibrator) {
                if let car = model.selected {
                    VehiclePhotoCalibratorView(vin: car.vin, vehicleName: car.name, tyres: model.snapshot.tyres)
                }
            }
            .sheet(isPresented: $showingNewMacro) {
                MacroEditorSheet(existing: nil)
            }
            .sheet(item: $editingMacro) { macro in
                MacroEditorSheet(existing: macro)
            }
        }
    }

    private func send(title: String, action: String, params: [String: JSON], for car: Vehicle) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let control = ConfiguredControl(title: title, action: action, parameters: params)
        Task { await model.performConfigured(control, expectedVehicleID: car.controlID) }
    }
}

// MARK: - Tab 3: Profile & Appearance Settings

private enum ProfileToolDestination: Hashable {
    case recentOperations
    case batteryHistory
    case storage
}

struct ProfileTabView: View {
    @EnvironmentObject var model: AppModel
    // 用异构 NavigationPath：这两个入口走值驱动懒加载目标页，
    // 其余入口仍是普通 NavigationLink，两类导航在同一栈里共存。
    @State private var toolPath = NavigationPath()
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("chery.colorScheme") private var colorSchemeMode = "system"
    @AppStorage("chery.vehicleControlAuthentication") private var controlAuthentication = true
    @State private var authenticationError: String?
    @State private var changingAuthentication = false
    @AppStorage("chery.holdEngineControl") private var holdEngineControl = true
    @AppStorage("chery.holdUnlockControl") private var holdUnlockControl = true
    @AppStorage("chery.tyreUnit") private var tyreUnitRaw = TyrePressureUnit.bar.rawValue
    @AppStorage("chery.showTyreTemperature") private var showTyreTemperature = true
    @AppStorage("chery.ownerNickname") private var ownerNickname = ""
    @State private var editingNickname = false
    @State private var nicknameDraft = ""

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack(path: $toolPath) {
            ZStack {
                theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // Owner Hero Card (with editable nickname)
                        HStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(theme.accent.opacity(0.16))
                                    .frame(width: 52, height: 52)
                                Image(systemName: "person.fill")
                                    .font(.title3)
                                    .foregroundStyle(theme.accent)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ownerNickname.isEmpty ? (model.selected?.name ?? "瑞行车控") : ownerNickname)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                Text(model.isDemo ? "本地演示 · \(model.provider.title) · \(model.vehicles.count) 台车" : "\(model.provider.title) · \(model.vehicles.count) 台绑定车辆")
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            Spacer()
                            Button {
                                nicknameDraft = ownerNickname
                                editingNickname = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                    .padding(8)
                                    .background(theme.tileSurface, in: Circle())
                            }
                        }
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Service Protocol Switcher Card
                        VStack(alignment: .leading, spacing: 10) {
                            Label("车控协议 / 服务通道", systemImage: "network")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.primaryText)
                            Picker("服务通道", selection: Binding(
                                get: { model.provider },
                                set: { next in Task { await model.switchProvider(next) } }
                            )) {
                                ForEach(VehicleProvider.allCases, id: \.self) { provider in
                                    Text(provider.title).tag(provider)
                                }
                            }
                            .pickerStyle(.segmented)
                            .disabled(model.isBusy)
                            Text("切换服务会保留各自登录态；有未确认指令时需先处理。")
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                        }
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Appearance Card
                        VStack(alignment: .leading, spacing: 12) {
                            Label("外观主题", systemImage: "circle.lefthalf.filled")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.primaryText)
                            Picker("浅色 / 深色模式", selection: $colorSchemeMode) {
                                Text("跟随系统").tag("system")
                                Text("浅色").tag("light")
                                Text("深色").tag("dark")
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Bound Vehicles Card
                        if !model.vehicles.isEmpty {
                            Text("我的车辆")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                ForEach(Array(model.vehicles.enumerated()), id: \.element.id) { index, car in
                                    HStack(spacing: 12) {
                                        Button {
                                            model.selectVehicle(car)
                                        } label: {
                                            HStack(spacing: 12) {
                                                Image(systemName: "car.fill")
                                                    .foregroundStyle(car == model.selected ? theme.accent : theme.secondaryText)
                                                    .frame(width: 24)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(car.name)
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(theme.primaryText)
                                                    Text("\(car.vin) · \(car.platformLabel)" + (car.powertrainLabel.map { " · \($0)" } ?? ""))
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(theme.secondaryText)
                                                }
                                                Spacer()
                                                if car == model.selected {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(theme.accent)
                                                }
                                            }
                                        }
                                        NavigationLink {
                                            VehicleAliasEditor(car: car)
                                        } label: {
                                            Image(systemName: "pencil.circle")
                                                .foregroundStyle(theme.secondaryText)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    if index < model.vehicles.count - 1 {
                                        Divider().overlay(theme.divider).padding(.leading, 52)
                                    }
                                }
                            }
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)
                        }

                        // Preferences & Diagnostics
                        Text("偏好与工具")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            HStack {
                                Text("启动 / 熄火")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Spacer()
                                Picker("启动方式", selection: $holdEngineControl) {
                                    Text("长按").tag(true)
                                    Text("点按").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 130)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)

                            Divider().overlay(theme.divider).padding(.leading, 16)

                            HStack {
                                Text("解锁车门")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Spacer()
                                Picker("解锁方式", selection: $holdUnlockControl) {
                                    Text("长按").tag(true)
                                    Text("点按").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 130)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)

                            Divider().overlay(theme.divider).padding(.leading, 16)

                            HStack {
                                Text("胎压单位")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Spacer()
                                Picker("胎压单位", selection: $tyreUnitRaw) {
                                    Text("bar").tag(TyrePressureUnit.bar.rawValue)
                                    Text("kPa").tag(TyrePressureUnit.kPa.rawValue)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 130)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)

                            Divider().overlay(theme.divider).padding(.leading, 16)

                            Toggle("显示胎温", isOn: $showTyreTemperature)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                            Divider().overlay(theme.divider).padding(.leading, 16)

                            VStack(alignment: .leading, spacing: 6) {
                                Toggle("面容 / 设备密码二次验证", isOn: Binding(get: { controlAuthentication }, set: { value in
                                    guard !changingAuthentication else { return }
                                    changingAuthentication = true
                                    Task {
                                        defer { changingAuthentication = false }
                                        do {
                                            try await VehicleControlAuthentication.verify()
                                            controlAuthentication = value
                                        } catch { authenticationError = error.localizedDescription }
                                    }
                                }))
                                .disabled(changingAuthentication)
                                Text("默认开启；每次发送车控前验证身份，支持面容 ID、触控 ID 或设备密码。更改此设置也需要验证。")
                                    .font(.caption2).foregroundStyle(theme.secondaryText)
                                if let authenticationError { Text(authenticationError).font(.caption2).foregroundStyle(.orange) }
                                Toggle("所有车控前均弹窗确认", isOn: $model.confirmAllActions)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Text("开启后每次操作都会弹窗确认；关闭时按上方设置的「长按 / 点按」方式直接执行。")
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                HomeQuickActionsSettingsView()
                            } label: {
                                StudioNavRow(
                                    icon: "app.badge",
                                    iconBg: theme.statusWarn,
                                    title: "长按 App 图标操作",
                                    subtitle: "配置桌面长按快捷车控菜单",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                WidgetHelpView()
                            } label: {
                                StudioNavRow(
                                    icon: "square.grid.2x2.fill",
                                    iconBg: Color(red: 0.35, green: 0.56, blue: 0.98),
                                    title: "桌面小组件",
                                    subtitle: "添加组件 · 同步车辆与车况",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                AftermarketBoxKeyLogView()
                            } label: {
                                StudioNavRow(
                                    icon: "antenna.radiowaves.left.and.right",
                                    iconBg: Color(red: 0.20, green: 0.65, blue: 0.85),
                                    title: "蓝牙钥匙感应日志",
                                    subtitle: "查看感应开锁 / 上锁记录与导出日志",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink(value: ProfileToolDestination.recentOperations) {
                                StudioNavRow(
                                    icon: "list.bullet.clipboard",
                                    iconBg: Color(red: 0.30, green: 0.72, blue: 0.45),
                                    title: "最近操作记录",
                                    subtitle: "控车 · 蓝牙开关锁 · 感应触发 · 刷新",
                                    theme: theme
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink(value: ProfileToolDestination.batteryHistory) {
                                StudioNavRow(
                                    icon: "car.batteryblock",
                                    iconBg: Color(red: 0.92, green: 0.62, blue: 0.16),
                                    useBatteryHealthIcon: true,
                                    title: "电瓶健康",
                                    subtitle: "电压历史 · 趋势与健康分析（7 天）",
                                    theme: theme
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink(value: ProfileToolDestination.storage) {
                                StudioNavRow(
                                    icon: "internaldrive.fill",
                                    iconBg: Color(red: 0.55, green: 0.45, blue: 0.85),
                                    title: "储存空间",
                                    subtitle: "App 占用明细 · 清理缓存",
                                    theme: theme
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                DiagnosticView()
                            } label: {
                                StudioNavRow(
                                    icon: "exclamationmark.bubble",
                                    iconBg: theme.accent,
                                    title: "问题反馈",
                                    subtitle: "遇到问题时查看和导出记录",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                HomeTopLayoutSettingsView()
                            } label: {
                                StudioNavRow(
                                    icon: "rectangle.3.group",
                                    iconBg: Color(red: 0.35, green: 0.56, blue: 0.98),
                                    title: "首页顶部自定义",
                                    subtitle: "上下位置 · 车况栏位标题与绑定字段",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                VersionHistoryView()
                            } label: {
                                StudioNavRow(
                                    icon: "clock.arrow.circlepath",
                                    iconBg: Color(red: 0.45, green: 0.45, blue: 0.55),
                                    title: "版本与更新记录",
                                    subtitle: "当前 v\(VersionHistoryView.currentVersion) · 历史版本更新内容",
                                    theme: theme
                                )
                            }
                        }
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Logout Card
                        Button {
                            model.logout()
                        } label: {
                            Text(model.isDemo ? "退出演示" : "退出登录")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.borderGradient, lineWidth: 1))
                                .shadow(color: theme.cardShadow, radius: 8, y: 3)
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ProfileToolDestination.self) { destination in
                switch destination {
                case .recentOperations:
                    RecentOperationsView()
                case .batteryHistory:
                    BatteryHistoryView()
                case .storage:
                    StorageView()
                }
            }
            .alert("修改昵称", isPresented: $editingNickname) {
                TextField("输入车主昵称", text: $nicknameDraft)
                Button("保存") {
                    ownerNickname = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("留空将默认显示当前车辆名称。")
            }
        }
    }
}

private struct BluetoothSymbolShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        // Center spine
        p.move(to: CGPoint(x: w * 0.50, y: 0))
        p.addLine(to: CGPoint(x: w * 0.50, y: h))
        // Upper loop
        p.move(to: CGPoint(x: w * 0.50, y: 0))
        p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.27))
        p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.72))
        // Lower loop
        p.move(to: CGPoint(x: w * 0.50, y: h))
        p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.73))
        p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.28))
        return p
    }
}

private struct StudioFeatureTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let theme: StudioTheme
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(tint.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.body.weight(.medium))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.borderGradient, lineWidth: 1))
            .shadow(color: theme.cardShadow, radius: 8, y: 3)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// 电瓶健康专属图标：电池轮廓 + 电量填充 + 闪电，比系统小图标更醒目。
struct BatteryHealthIcon: View {
    let color: Color

    var body: some View {
        ZStack {
            // 电池主体
            RoundedRectangle(cornerRadius: 3.5)
                .stroke(color, lineWidth: 1.8)
                .frame(width: 21, height: 12)
                .offset(x: -1.5)
            // 电量填充（约 75%）
            RoundedRectangle(cornerRadius: 1.8)
                .fill(color.opacity(0.85))
                .frame(width: 13, height: 7)
                .offset(x: -4)
            // 电池正极帽
            RoundedRectangle(cornerRadius: 1)
                .fill(color)
                .frame(width: 2.5, height: 5.5)
                .offset(x: 10.2)
            // 闪电
            Image(systemName: "bolt.fill")
                .font(.system(size: 7.5, weight: .black))
                .foregroundStyle(.white)
                .offset(x: -1.5)
        }
        .frame(width: 26, height: 16)
        .accessibilityHidden(true)
    }
}

struct StudioNavRow: View {
    let icon: String
    let iconBg: Color
    var useBatteryHealthIcon: Bool = false
    let title: String
    let subtitle: String
    let theme: StudioTheme

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(iconBg.opacity(0.15))
                    .frame(width: 32, height: 32)
                if useBatteryHealthIcon {
                    BatteryHealthIcon(color: iconBg)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(iconBg)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.primaryText)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.tertiaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

// MARK: - Telemetry Pill Bar

struct TelemetryPillBar: View {
    let car: Vehicle
    let snapshot: VehicleSnapshot
    let theme: StudioTheme
    var slots: [TelemetrySlotConfig] = HomeTopLayoutConfig.defaultSlots

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                if idx > 0 {
                    divider
                }
                let resolved = TelemetryFieldResolver.resolve(
                    slot: slot,
                    car: car,
                    snapshot: snapshot,
                    theme: theme
                )
                slotColumn(resolved)
            }
        }
        .padding(.vertical, 10)
        .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 8, y: 3)
    }

    @ViewBuilder
    private func slotColumn(_ resolved: ResolvedTelemetrySlot) -> some View {
        VStack(spacing: 4) {
            if let dotColor = resolved.statusDotColor {
                HStack(spacing: 4) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                    Text(resolved.value)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(resolved.valueColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
            } else {
                Text(resolved.value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(resolved.valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }

            if let pct = resolved.progressPercent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.divider)
                        Capsule()
                            .fill(pct > 20 ? theme.statusReady : theme.statusWarn)
                            .frame(width: max(0, geo.size.width * min(1, max(0, pct / 100))))
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 12)
            }

            Text(resolved.bottomLabel)
                .font(.system(size: 10))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(resolved.accessibilityLabel)
        .accessibilityValue(resolved.accessibilityValue)
    }

    private var divider: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(width: 1, height: 24)
    }
}

// MARK: - Studio 3D Car Stage

private struct StudioCarStage: View {
    let theme: StudioTheme
    let isFlashing: Bool
    let isEngineRunning: Bool
    let updatedAt: String

    var body: some View {
        VStack(spacing: 4) {
            Image(theme.carImageName)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 225)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.10),
                            .init(color: .black, location: 0.90),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .brightness(isFlashing ? 0.08 : 0)
                .shadow(
                    color: isEngineRunning ? theme.statusReady.opacity(0.22) : .clear,
                    radius: 24,
                    y: 8
                )

            Text("更新于 \(updatedAt)")
                .font(.system(size: 10))
                .foregroundStyle(theme.tertiaryText)
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - Dock Controls

private struct HybridElectricStrip: View {
    let snapshot: VehicleSnapshot
    let theme: StudioTheme

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accent)
                Text("电池 \(snapshot.batteryPercent)%")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)
            }

            let pct = Double(snapshot.batteryPercent) ?? 0
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.divider)
                    Capsule()
                        .fill(theme.accent)
                        .frame(width: max(0, geo.size.width * min(1, max(0, pct / 100))))
                }
            }
            .frame(height: 3.5)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("纯电")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.secondaryText)
                Text(snapshot.electricRangeKm)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)
                Text("km")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.pillSurface, in: Capsule())
        .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
    }
}

private struct DockHeroStartButton: View {
    let title: String
    var icon: String = "power"
    let theme: StudioTheme
    let isRunning: Bool
    let isLoading: Bool
    let disabled: Bool
    let requiresHold: Bool
    let action: () -> Void

    @State private var holdProgress: CGFloat = 0
    @State private var isPressing = false
    @State private var pulse = false
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // Breathing studio halo
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                (isRunning ? theme.statusReady : theme.accent).opacity(isPressing ? 0.30 : (isRunning ? 0.22 : 0.11)),
                                .clear
                            ],
                            center: .center,
                            startRadius: 24,
                            endRadius: 48
                        )
                    )
                    .frame(width: 92, height: 92)
                    .scaleEffect(isRunning && pulse ? 1.08 : 1.0)
                    .animation(isRunning ? .easeInOut(duration: 1.8).repeatForever(autoreverses: true) : .default, value: pulse)

                // Machined metallic outer bevel ring
                Circle()
                    .fill(theme.tileSurface)
                    .frame(width: 72, height: 72)
                    .overlay(
                        Circle().stroke(
                            isRunning
                                ? AnyShapeStyle(theme.statusReady.opacity(0.75))
                                : AnyShapeStyle(
                                    LinearGradient(
                                        colors: theme.isDark
                                            ? [Color.white.opacity(0.32), Color.white.opacity(0.06)]
                                            : [Color.black.opacity(0.14), Color.black.opacity(0.04)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                ),
                            lineWidth: 1.6
                        )
                    )
                    .shadow(color: theme.cardShadow, radius: 8, y: 4)

                if holdProgress > 0 {
                    Circle()
                        .trim(from: 0, to: holdProgress)
                        .stroke(isRunning ? theme.statusWarn : theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 72, height: 72)
                        .rotationEffect(.degrees(-90))
                }

                if isLoading {
                    ProgressView().tint(theme.primaryText)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 25, weight: .light))
                        .foregroundStyle(isRunning ? theme.statusReady : theme.primaryText)
                }
            }
            .scaleEffect(isPressing ? 0.93 : 1.0)
            .contentShape(Circle())
            .onAppear { pulse = true }
            .onTapGesture {
                guard !disabled, !requiresHold else { return }
                action()
            }
            .onLongPressGesture(minimumDuration: requiresHold ? 0.45 : 0.01, maximumDistance: 28, pressing: { pressing in
                guard !disabled, requiresHold else {
                    isPressing = pressing
                    return
                }
                isPressing = pressing
                if pressing {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    startHold()
                } else {
                    cancelHold()
                }
            }, perform: {
                guard !disabled, requiresHold else { return }
                cancelHold()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                action()
            })

            VStack(spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isRunning ? theme.statusReady : theme.primaryText)
                if requiresHold {
                    Text("长按触发")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.tertiaryText)
                }
            }
        }
        .opacity(disabled && !isLoading ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: isPressing)
    }

    private func startHold() {
        timer?.invalidate()
        holdProgress = 0
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { t in
            let p = min(1.0, Date().timeIntervalSince(start) / 0.45)
            holdProgress = p
            if p >= 1.0 { t.invalidate() }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
    }
}

private struct DockCircleButton: View {
    let title: String
    let icon: String
    let size: CGFloat
    let theme: StudioTheme
    let isActive: Bool
    let isLoading: Bool
    let disabled: Bool
    var requiresHold: Bool = false
    let action: () -> Void

    @State private var holdProgress: CGFloat = 0
    @State private var isPressing = false
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(theme.tileSurface)
                    .frame(width: size, height: size)
                    .overlay(
                        Circle().stroke(
                            isActive ? AnyShapeStyle(theme.statusWarn.opacity(0.6)) : AnyShapeStyle(theme.borderGradient),
                            lineWidth: 1
                        )
                    )
                    .shadow(color: theme.cardShadow, radius: 4, y: 2)

                if holdProgress > 0 {
                    Circle()
                        .trim(from: 0, to: holdProgress)
                        .stroke(theme.statusWarn, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .frame(width: size, height: size)
                        .rotationEffect(.degrees(-90))
                }

                if isLoading {
                    ProgressView().controlSize(.small).tint(theme.primaryText)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(isActive ? theme.statusWarn : theme.primaryText)
                }
            }
            .scaleEffect(isPressing ? 0.93 : 1.0)
            .contentShape(Circle())
            .onTapGesture {
                guard !disabled, !requiresHold else { return }
                action()
            }
            .onLongPressGesture(minimumDuration: requiresHold ? 0.45 : 0.01, maximumDistance: 24, pressing: { pressing in
                guard !disabled, requiresHold else {
                    isPressing = pressing
                    return
                }
                isPressing = pressing
                if pressing { startHold() } else { cancelHold() }
            }, perform: {
                guard !disabled, requiresHold else { return }
                cancelHold()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                action()
            })

            Text(requiresHold ? "\(title)(长按)" : title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(theme.secondaryText)
        }
        .opacity(disabled && !isLoading ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: isPressing)
    }

    private func startHold() {
        timer?.invalidate()
        holdProgress = 0
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { t in
            let p = min(1.0, Date().timeIntervalSince(start) / 0.45)
            holdProgress = p
            if p >= 1.0 { t.invalidate() }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
    }
}

private struct DockGridButton: View {
    let title: String
    let icon: String
    let theme: StudioTheme
    let isActive: Bool
    let isLoading: Bool
    let disabled: Bool
    var requiresHold: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isPressing = false
    @State private var holdProgress: CGFloat = 0
    @State private var spin = false
    @State private var timer: Timer?

    var body: some View {
        ZStack(alignment: .leading) {
            if holdProgress > 0 {
                GeometryReader { geo in
                    theme.accent.opacity(0.22)
                        .frame(width: geo.size.width * holdProgress)
                }
            }

            VStack(spacing: 6) {
                if isLoading {
                    ProgressView().controlSize(.small).tint(theme.accent).frame(height: 18)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isActive ? theme.accent : theme.primaryText.opacity(0.9))
                        .frame(height: 18)
                        .rotationEffect(.degrees(isSpinning && spin ? 360 : 0))
                        .animation(isSpinning ? .linear(duration: 2.2).repeatForever(autoreverses: false) : .default, value: spin)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isActive ? theme.accent : theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
        }
        .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isActive ? AnyShapeStyle(theme.accent.opacity(0.45)) : AnyShapeStyle(theme.borderGradient), lineWidth: 1)
        )
        .scaleEffect(isPressing ? 0.96 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .opacity(disabled && !isLoading ? 0.45 : 1)
        .onAppear { spin = true }
        .onTapGesture {
            guard !disabled, !requiresHold else { return }
            action()
        }
        .onLongPressGesture(minimumDuration: requiresHold ? 0.45 : 0.01, maximumDistance: 24, pressing: { pressing in
            guard !disabled, requiresHold else {
                isPressing = pressing
                return
            }
            isPressing = pressing
            if pressing {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                startHold()
            } else {
                cancelHold()
            }
        }, perform: {
            guard !disabled, requiresHold else { return }
            cancelHold()
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            action()
        })
        .animation(.easeOut(duration: 0.15), value: isPressing)
    }

    private func startHold() {
        timer?.invalidate()
        holdProgress = 0
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { t in
            let p = min(1.0, Date().timeIntervalSince(start) / 0.45)
            holdProgress = p
            if p >= 1.0 { t.invalidate() }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
    }
}

private struct FloatingToast: View {
    let banner: CommandBannerState
    let theme: StudioTheme
    let onQuery: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            switch banner {
            case .idle:
                EmptyView()
            case .working(let text):
                ProgressView().controlSize(.small).tint(theme.accent)
                Text(text).font(.caption.weight(.medium))
            case .success(let text):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.statusReady)
                Text(text).font(.caption.weight(.medium))
            case .failure(let text):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                Text(text).font(.caption.weight(.medium)).lineLimit(2)
            case .pending(_, let text):
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(theme.statusWarn)
                Text(text).font(.caption).lineLimit(2)
                Button("查询", action: onQuery)
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
                Button("忽略", action: onDismiss)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .foregroundStyle(theme.primaryText)
        .background(theme.dockSurface.opacity(0.96), in: Capsule())
        .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.12), radius: 12, y: 5)
    }
}

// MARK: - Sheets

private struct ClimateSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var thermalColor: Color {
        let t = Double(model.airTemperature - 16) / 14.0
        if t < 0.4 { return Color(red: 0.35, green: 0.78, blue: 1.0) }
        if t > 0.65 { return Color(red: 0.98, green: 0.56, blue: 0.24) }
        return Color(red: 0.28, green: 0.84, blue: 0.65)
    }

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            ZStack {
                theme.background.ignoresSafeArea()

                RadialGradient(
                    colors: [thermalColor.opacity(0.18), .clear],
                    center: .top,
                    startRadius: 10,
                    endRadius: 240
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.3), value: model.airTemperature)

                VStack(spacing: 20) {
                    // Temperature Readout + Stepper
                    VStack(spacing: 14) {
                        HStack(spacing: 28) {
                            Button {
                                if model.airTemperature > 16 {
                                    model.airTemperature -= 1
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            } label: {
                                Image(systemName: "minus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                    .frame(width: 44, height: 44)
                                    .background(theme.tileSurface, in: Circle())
                                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                            }
                            .disabled(model.airTemperature <= 16)

                            Text("\(model.airTemperature)°C")
                                .font(.system(size: 52, weight: .light, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(thermalColor)
                                .frame(minWidth: 120)

                            Button {
                                if model.airTemperature < 30 {
                                    model.airTemperature += 1
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                    .frame(width: 44, height: 44)
                                    .background(theme.tileSurface, in: Circle())
                                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                            }
                            .disabled(model.airTemperature >= 30)
                        }

                        // Quick Thermal Presets
                        HStack(spacing: 8) {
                            presetPill("18° 极速制冷", temp: 18, theme: theme)
                            presetPill("24° 舒适", temp: 24, theme: theme)
                            presetPill("28° 暖风", temp: 28, theme: theme)
                        }
                    }
                    .padding(18)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.borderGradient, lineWidth: 1))

                    // Duration Selector
                    VStack(alignment: .leading, spacing: 10) {
                        Text("运行时长")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                        HStack(spacing: 8) {
                            ForEach([5, 10, 15, 30], id: \.self) { mins in
                                Button {
                                    model.airMinutes = mins
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Text("\(mins) 分")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(model.airMinutes == mins ? thermalColor.opacity(0.2) : theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(model.airMinutes == mins ? AnyShapeStyle(thermalColor.opacity(0.6)) : AnyShapeStyle(theme.borderGradient), lineWidth: 1)
                                        )
                                        .foregroundStyle(model.airMinutes == mins ? thermalColor : theme.primaryText)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))

                    // Action Buttons
                    HStack(spacing: 12) {
                        Button {
                            dismiss()
                            Task { await model.perform(.airOff) }
                        } label: {
                            Text("关闭空调")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.borderGradient, lineWidth: 1))
                                .foregroundStyle(.red)
                        }

                        Button {
                            dismiss()
                            Task { await model.perform(.airOn, airTemp: model.airTemperature, airMinutes: model.airMinutes) }
                        } label: {
                            Text("开启空调")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(thermalColor, in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)
                        }
                    }

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle("空调控制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
        }
    }

    private func presetPill(_ title: String, temp: Int, theme: StudioTheme) -> some View {
        let active = model.airTemperature == temp
        return Button {
            model.airTemperature = temp
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? thermalColor.opacity(0.18) : theme.tileSurface, in: Capsule())
                .overlay(Capsule().stroke(active ? AnyShapeStyle(thermalColor.opacity(0.6)) : AnyShapeStyle(theme.borderGradient), lineWidth: 1))
                .foregroundStyle(active ? thermalColor : theme.secondaryText)
        }
    }
}

private struct LocationSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var loading = true

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在获取车辆位置…")
                } else if let coordinate {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                    ))) {
                        Marker(model.selected?.name ?? "爱车", systemImage: "car.fill", coordinate: coordinate)
                            .tint(theme.accent)
                    }
                    .ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView(
                        "暂无位置信息",
                        systemImage: "location.slash",
                        description: Text(model.locationError ?? "请确认车辆已开启定位上报。")
                    )
                }
            }
            .navigationTitle("车辆位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
            .task {
                coordinate = await model.fetchLocation()
                loading = false
            }
        }
    }
}

#if BLUETOOTH_KEYS_ENABLED
/// Read-only status. Remote controls keep their existing execution path.
private struct HomeKeyConnectionNotice: View {
    let vin: String
    let theme: StudioTheme
    let openKey: () -> Void
    @ObservedObject private var channel = SelfKeyChannel.shared

    var body: some View {
        if channel.vehicleVIN == vin && (channel.running || channel.daemonRunning) {
            Button(action: openKey) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: channel.isConnectionVerified
                          ? "key.radiowaves.forward.fill" : "antenna.radiowaves.left.and.right")
                        .foregroundStyle(channel.isConnectionVerified ? theme.statusReady : theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(channel.userStatusTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primaryText)
                        Text("近场钥匙连接 · 远程按钮仍使用网络")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
                .padding(10)
                .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看数字钥匙连接进度")
        }
    }
}
#endif
