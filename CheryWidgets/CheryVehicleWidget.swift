import AppIntents
import SwiftUI
import WidgetKit

struct VehicleWidgetEntry: TimelineEntry {
    let date: Date
    let cache: WidgetCache
    let vehicle: WidgetVehicleRecord?
    var standalone = false
    var buttons: [WidgetCommand] = [.bluetoothUnlock, .bluetoothLock, .lock, .windowClose, .airOn, .findCar]
    var sticker: WidgetSticker = .none
    var stickerCode = ""
    var settings = WidgetDisplaySettings()
}
// StaticConfiguration + plain TimelineProvider: no configuration intent
// for WidgetKit to resolve, so the widget renders under signing profiles
// whose identifier does not match the bundle ID (LCSign). Vehicle,
// buttons and sticker come from WidgetDisplaySettings in the shared
// cache, edited in the app; buttons stay interactive via Button(intent:).
struct VehicleWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> VehicleWidgetEntry {
        VehicleWidgetEntry(date: .now, cache: WidgetCache(), vehicle: nil)
    }
    func getSnapshot(in context: Context, completion: @escaping (VehicleWidgetEntry) -> Void) {
        completion(entry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<VehicleWidgetEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(900))))
    }
    private func entry() -> VehicleWidgetEntry {
        let cache = WidgetStore().load()
        let settings = cache.displaySettings
        return VehicleWidgetEntry(
            date: .now, cache: cache, vehicle: cache.sharedVehicle(),
            buttons: WidgetCommand.list(from: settings.buttons)
                ?? WidgetCommand.list(from: WidgetDisplaySettings.defaultButtons) ?? [],
            sticker: WidgetSticker(rawValue: settings.sticker ?? "") ?? .none,
            stickerCode: settings.stickerCode ?? "", settings: settings)
    }
}
struct VehicleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemScheme
    let entry: VehicleWidgetEntry
    // In-app theme setting wins over the system appearance.
    private var colorScheme: ColorScheme {
        switch entry.settings.themeStyle {
        case "light": return .light
        case "dark": return .dark
        default: return systemScheme
        }
    }
    private var densityScale: CGFloat {
        switch entry.settings.densityStyle {
        case "compact": return 0.8
        case "roomy": return 1.2
        default: return 1
        }
    }
    private var minimal: Bool { entry.settings.layoutStyle == "minimal" }
    private var cockpit: Bool { entry.settings.layoutStyle == "cockpit" }
    // Tank-style layout in the chosen light, minimal palette: model and
    // update time top-left, a large range figure with status capsules,
    // the studio car image on the right, configurable buttons along the
    // bottom. Dark mode mirrors it in neutral grays for readability.
    private var mint: Color {
        colorScheme == .dark ? Color(red: 0.45, green: 0.85, blue: 0.55)
                             : Color(red: 0.10, green: 0.55, blue: 0.30)
    }
    private var background: Color {
        colorScheme == .dark ? Color(red: 0.11, green: 0.11, blue: 0.12)
                             : Color(red: 0.97, green: 0.98, blue: 1.00)
    }
    private var buttonBackground: Color {
        colorScheme == .dark ? Color(red: 0.17, green: 0.17, blue: 0.18)
                             : Color(red: 1.00, green: 1.00, blue: 1.00)
    }
    private var capsuleBackground: Color {
        colorScheme == .dark ? Color(red: 0.20, green: 0.20, blue: 0.21)
                             : Color(red: 0.92, green: 0.94, blue: 0.96)
    }
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var selected: [WidgetCommand] {
        // 蓝牙按钮只给共享车况组件；独立控制即使设置里选了也不显示。
        entry.standalone ? entry.buttons.filter { $0 != .bluetoothUnlock && $0 != .bluetoothLock } : entry.buttons
    }
    private var shown: [WidgetCommand] { Array(selected.prefix(WidgetLayoutPolicy.capacity(small: small, large: large))) }
    private var hasSticker: Bool { entry.sticker != .none }
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: CGFloat(small ? 5 : 7) * densityScale) {
                if let car = entry.vehicle {
                    heroView(car)
                    if entry.settings.showsDivider && !shown.isEmpty {
                        Divider().opacity(0.6)
                    }
                    if shown.isEmpty {
                        Text("在 App「我的 → 桌面小组件」里自选按钮和顺序")
                            .font(.caption2).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        // Medium keeps up to six buttons on one bottom row,
                        // like the reference; more wrap to two rows.
                        let columns = small ? min(2, shown.count)
                            : large ? min(4, shown.count)
                            : shown.count <= 6 ? shown.count : 4
                        let rows = (shown.count + columns - 1) / columns
                        if large && rows <= 2 {
                            Spacer(minLength: 0)
                            buttonGrid(car, commands: shown, columns: columns)
                                .frame(height: CGFloat(rows) * 78 + CGFloat(rows - 1) * 8)
                            Spacer(minLength: 0)
                        } else {
                            buttonGrid(car, commands: shown, columns: columns)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    if selected.count > shown.count {
                        Text("另有 \(selected.count - shown.count) 项未显示，请减少按钮或换大号组件")
                            .font(.system(size: 9)).foregroundStyle(.orange).lineLimit(2)
                    } else if !small && !entry.standalone && !car.message.isEmpty {
                        Text(car.message)
                            .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if entry.sticker == .custom && WidgetStickerCode.imageData(entry.stickerCode) == nil {
                        Text("贴纸无效，请在 App「桌面小组件」中重新导入 PNG")
                            .font(.system(size: 9)).foregroundStyle(.orange).lineLimit(1)
                    }
                } else {
                    Label("瑞行车控", systemImage: "car.side.fill").font(.headline).foregroundStyle(mint)
                    Spacer()
                    Text(entry.standalone ? "在 App「我的 → 桌面小组件」填写独立控制的 VIN，或先登录同步当前车辆" : entry.cache.loggedIn ? "在 App 里刷新车辆列表，组件默认显示当前车辆" : entry.cache.message)
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }.padding(CGFloat(small ? 10 : 12) * densityScale)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }.environment(\.colorScheme, colorScheme)
        .containerBackground(background.opacity(entry.settings.opacityValue), for: .widget)
    }
    private func heroView(_ car: WidgetVehicleRecord) -> some View {
      VStack(alignment: .leading, spacing: small ? 3 : 5) {
        HStack(alignment: .top, spacing: small ? 5 : 8) {
            VStack(alignment: .leading, spacing: small ? 2 : 4) {
                HStack(spacing: 6) {
                    Text(car.name)
                        .font(.system(size: small ? 13 : 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75).privacySensitive()
                    if !entry.standalone && entry.settings.showsRefreshButton {
                        Spacer(minLength: 0)
                        Button(intent: WidgetRefreshIntent(vehicleID: car.id)) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(mint)
                                .padding(5)
                                .background(capsuleBackground, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("刷新车况")
                    }
                }
                if entry.standalone {
                    Text("独立控制")
                        .font(.system(size: small ? 22 : 30, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    capsule(icon: "number", text: "VIN 尾号 \(car.shortVIN)", tint: .secondary)
                        .privacySensitive()
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(car.range)
                            .font(.system(size: small ? 26 : large ? 46 : 34, weight: .bold))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .privacySensitive()
                        VStack(alignment: .leading, spacing: 0) {
                            Text("可续航").font(.system(size: small ? 9 : 11))
                            Text("km").font(.system(size: small ? 10 : 13, weight: .semibold))
                        }.foregroundStyle(.secondary)
                    }
                    if !minimal, let fuel = Int(car.fuel) {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Capsule().fill(capsuleBackground)
                                Capsule().fill(mint)
                                    .frame(width: bar.size.width * CGFloat(min(max(fuel, 0), 100)) / 100)
                            }
                        }.frame(height: 3)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !minimal || hasSticker {
                vehicleImage(car)
                    .frame(width: small ? 48 : large ? 184 : cockpit ? 148 : 132,
                           height: small ? 54 : large ? 132 : cockpit ? 88 : 80)
            }
        }
        if !entry.standalone {
            // Status and update time share one full-width row: status
            // keeps priority and wraps instead of truncating, while the
            // time is pushed to the far right by the spacer.
            HStack(spacing: 5) {
                if !small {
                    capsule(icon: "fuelpump.fill", text: "油量 \(car.fuel)%", tint: .primary)
                }
                lockCapsule(car).layoutPriority(1)
                Spacer(minLength: 4)
                if entry.settings.showsUpdateTime {
                    Text(refreshLabel(car))
                        .font(.system(size: small ? 8.5 : 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7).fixedSize()
                }
            }
        }
      }
    }
    private func capsule(icon: String, text: String, tint: Color, background: Color? = nil, wraps: Bool = false) -> some View {
        // Short capsules (fuel, VIN) stay on one line with scaling.
        // The lock/status capsule wraps to a second line instead of
        // truncating, so the full warning stays readable.
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: small ? 7.5 : 8.5, weight: .semibold))
            Text(text).font(.system(size: small ? 8.8 : 10, weight: .medium))
                .lineLimit(wraps ? 2 : 1)
                .minimumScaleFactor(wraps ? 0.85 : 0.6)
                .allowsTightening(true)
                .fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 2.5)
            .background(background ?? capsuleBackground, in: Capsule())
    }
    private func lockCapsule(_ car: WidgetVehicleRecord) -> some View {
        // Red, naming the exact problem, when unlocked or any door/window/
        // trunk is open; green only when locked with everything confirmed
        // closed. Unreported closure state never reads as all-closed.
        // Engine state rides along in the same capsule (e.g. 未锁车·发动中)
        // so starting the engine after unlocking is visible at a glance;
        // unreported engine state adds nothing rather than guessing.
        let engine = car.engineRunning.map { $0 ? "·发动中" : "·已熄火" } ?? ""
        var problems: [String] = []
        if car.locked == false { problems.append("未锁车") }
        if let detail = car.unclosedDetail, !detail.isEmpty { problems.append(detail) }
        if !problems.isEmpty {
            return capsule(icon: "exclamationmark.triangle.fill",
                           text: problems.joined(separator: "、") + engine,
                           tint: .red,
                           background: Color.red.opacity(colorScheme == .dark ? 0.22 : 0.12), wraps: true)
        }
        if car.locked == true {
            if car.closureUnknown == true {
                return capsule(icon: "lock.fill", text: "门窗状态待确认" + engine, tint: .orange, wraps: true)
            }
            return capsule(icon: "lock.fill", text: "车辆已锁" + engine, tint: mint, wraps: true)
        }
        return capsule(icon: "lock.open.fill", text: "锁状态未知" + engine, tint: .secondary, wraps: true)
    }
    @ViewBuilder private func vehicleImage(_ car: WidgetVehicleRecord) -> some View {
        // Priority: configured sticker > home-page custom photo shared via
        // App Group (same image Studio3DCarView shows, unflipped) >
        // default studio image. The default studio car faces right, so it
        // is mirrored to face left like the home-page car.
        if hasSticker {
            stickerView.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let data = WidgetStore().carImageData(vin: WidgetStore.vin(fromVehicleID: car.id)),
                  let custom = UIImage(data: data) {
            Image(uiImage: custom)
                .resizable().scaledToFit()
                .accessibilityLabel("车辆图")
        } else if let carImage = WidgetCarImage.image(dark: colorScheme == .dark) {
            // Same studio image as the home page (Studio3DCarView), shrunk
            // proportionally: aspectFit shows the whole frame with no
            // stretch or crop, and the same edge-fade masks blend it into
            // the background instead of a clipped rounded card.
            Image(uiImage: carImage)
                .resizable().scaledToFit()
                .scaleEffect(x: -1, y: 1)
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
                .accessibilityLabel("车辆图")
        } else {
            Image(systemName: "car.side.fill")
                .resizable().scaledToFit()
                .accessibilityLabel("车辆图")
        }
    }
    private func refreshLabel(_ car: WidgetVehicleRecord) -> String {
        // Prefer when the app last wrote fresh data; old caches only have the cloud report time.
        if let refreshedAt = car.refreshedAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = Calendar.current.isDateInToday(refreshedAt) ? "HH:mm" : "MM-dd HH:mm"
            return "更新 \(formatter.string(from: refreshedAt))"
        }
        let report = car.reportTime
        guard report.count == 19 else { return report }
        let today = DateFormatter()
        today.locale = Locale(identifier: "en_US_POSIX"); today.dateFormat = "yyyy-MM-dd"
        return report.hasPrefix(today.string(from: Date())) ? "上报 \(report.dropFirst(11).prefix(5))" : "上报 \(report.dropFirst(5).prefix(11))"
    }
    private func buttonGrid(_ car: WidgetVehicleRecord, commands: [WidgetCommand], columns: Int) -> some View {
        // Eager rows give all button counts a deterministic, non-scrolling layout.
        VStack(spacing: small ? 5 : 7) {
            ForEach(0..<((commands.count + columns - 1) / columns), id: \.self) { row in
                HStack(spacing: small ? 5 : 7) {
                    ForEach(Array(commands.dropFirst(row * columns).prefix(columns)), id: \.rawValue) { command in
                        commandButton(command, car: car)
                    }
                    // Keep a short last row the same column width as full rows.
                    if row == (commands.count - 1) / columns && commands.count % columns != 0 {
                        ForEach(0..<(columns - commands.count % columns), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }.frame(maxHeight: .infinity)
            }
        }
    }
    @ViewBuilder private func commandButton(_ command: WidgetCommand, car: WidgetVehicleRecord) -> some View {
        Group {
            switch command {
            case .refresh:
                Button(intent: WidgetRefreshIntent(vehicleID: car.id)) { buttonLabel(command) }
            case .receipt:
                Button(intent: WidgetReceiptIntent(vehicleID: car.id)) { buttonLabel(command) }
            default:
                Button(intent: WidgetControlIntent(vehicleID: car.id, command: command)) { buttonLabel(command) }
                    .disabled(car.platform == "zhiyun" && [.tailgateOpen, .tailgateClose].contains(command))
            }
        }.buttonStyle(.plain).foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(buttonBackground,
                        in: RoundedRectangle(cornerRadius: cockpit ? 999 : small ? 12 : 14))
            .overlay(RoundedRectangle(cornerRadius: cockpit ? 999 : small ? 12 : 14)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
            .accessibilityLabel(command.title)
    }
    private func buttonLabel(_ command: WidgetCommand) -> some View {
        VStack(spacing: 3) {
            Image(systemName: command.icon)
                .font(.system(size: small ? 13 : large ? 18 : 16, weight: .medium))
                .foregroundStyle(mint)
            Text(command.title)
                .font(.system(size: small ? 9.5 : 11, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, small ? 2 : 5).contentShape(Rectangle())
    }
    @ViewBuilder private var stickerView: some View {
        switch entry.sticker {
        case .none: EmptyView()
        case .car, .suv:
            Image(systemName: entry.sticker == .suv ? "suv.side.fill" : "car.side.fill")
                .resizable().scaledToFit().foregroundStyle(mint.opacity(0.85)).padding(4).accessibilityLabel("车辆贴纸")
        case .custom:
            if let data = WidgetStickerCode.imageData(entry.stickerCode), let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("自定义车辆贴纸")
            }
        }
    }
}

struct CheryVehicleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: VehicleWidgetProvider()) { entry in
            VehicleWidgetView(entry: entry)
        }.configurationDisplayName("瑞行车控 · 共享车况").description("直接在桌面控制爱车、刷新车况并查询回执；蓝牙开锁/关锁经后装盒子执行，需在车辆蓝牙范围内。车辆与按钮在 App「我的 → 桌面小组件」设置，默认当前车辆。需登录和解锁设备。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

struct StandaloneVehicleWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> VehicleWidgetEntry {
        VehicleWidgetEntry(date: .now, cache: WidgetCache(), vehicle: nil, standalone: true)
    }
    func getSnapshot(in context: Context, completion: @escaping (VehicleWidgetEntry) -> Void) {
        completion(entry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<VehicleWidgetEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(900))))
    }
    private func entry() -> VehicleWidgetEntry {
        // Static widgets cannot take a long-press VIN, so the standalone
        // target is read from the app-written settings in the shared
        // cache; with no VIN filled in it falls back to the current
        // vehicle (identity only, no cached state shown).
        let cache = WidgetStore().load()
        let settings = cache.displaySettings
        let vehicle = StandaloneWidgetConfiguration.vehicle(
                vin: settings.standaloneVIN ?? "",
                name: settings.standaloneName ?? "",
                provider: settings.standaloneService ?? "chery")
            ?? cache.sharedVehicle().map {
                WidgetVehicleRecord(id: $0.id, name: $0.name, platform: $0.platform,
                                    reportTime: "未共享车况", message: "独立控制 · VIN 尾号 \($0.shortVIN)")
            }
        return VehicleWidgetEntry(
            date: .now, cache: cache, vehicle: vehicle, standalone: true,
            buttons: (WidgetCommand.list(from: settings.standaloneButtons)
                ?? WidgetCommand.list(from: WidgetDisplaySettings.defaultStandaloneButtons) ?? [])
                .filter { $0 != .bluetoothUnlock && $0 != .bluetoothLock },
            sticker: WidgetSticker(rawValue: settings.standaloneSticker ?? "") ?? .none,
            stickerCode: settings.standaloneStickerCode ?? "", settings: settings)
    }
}
struct CheryStandaloneVehicleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.standaloneKind, provider: StandaloneVehicleWidgetProvider()) { entry in
            VehicleWidgetView(entry: entry)
        }.configurationDisplayName("瑞行车控 · 独立控制")
            .description("不显示缓存车况，直接点组件控制车辆。VIN、名称与按钮在 App「我的 → 桌面小组件」设置，不填 VIN 时用当前车辆。需保持 App 登录，操作可能要求设备验证。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

// Lock-screen (accessory) widget, own implementation. The circular
// one-slot form is the primary/recommended layout; rectangular and
// inline remain available. All show lock state, range and 12V battery
// voltage from the same shared cache as the home-screen widget.
// StaticConfiguration like the others (LCSign-safe); tapping opens
// the app (no widgetURL scheme needed for the default behaviour).
struct LockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: VehicleWidgetEntry
    private var car: WidgetVehicleRecord? { entry.vehicle }
    private var lockText: String {
        guard let car else { return "未登录" }
        let engine = car.engineRunning.map { $0 ? "·发动中" : "·已熄火" } ?? ""
        if car.locked == false { return "未锁车" + engine }
        if let detail = car.unclosedDetail, !detail.isEmpty { return detail + engine }
        if car.locked == true {
            return (car.closureUnknown == true ? "门窗待确认" : "车辆已锁") + engine
        }
        return "锁状态未知" + engine
    }
    private var lockIcon: String {
        guard let car else { return "car.side.fill" }
        if car.locked == false || !(car.unclosedDetail ?? "").isEmpty {
            return "exclamationmark.triangle.fill"
        }
        return car.locked == true ? "lock.fill" : "lock.open.fill"
    }
    private var batteryText: String? {
        car?.batteryVoltage.map { String(format: "%.1fV", $0) }
    }
    private var rangeValue: Double? {
        car.flatMap { Double($0.range) }
    }
    private var fuelValue: Double? {
        car.flatMap { Double($0.fuel) }
    }
    /// Ring fill: fuel percentage when reported, otherwise range
    /// against a 600 km full-tank reference, clamped to the ring.
    private var ringProgress: Double {
        if let fuelValue { return min(max(fuelValue / 100, 0), 1) }
        if let rangeValue { return min(max(rangeValue / 600, 0), 1) }
        return 0
    }
    private var closureText: String {
        guard let car else { return "打开 App 登录" }
        if let detail = car.unclosedDetail, !detail.isEmpty { return detail }
        return car.closureUnknown == true ? "门窗待确认" : "车窗已关"
    }
    private var rectangularStatusText: String {
        guard let car else { return "未登录" }
        let lock = car.locked == true ? "已锁" : (car.locked == false ? "未锁车" : "锁状态未知")
        let engine = car.engineRunning == true ? " · 发动中" : ""
        return "\(lock) · \(closureText)\(engine)"
    }
    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label(inlineText, systemImage: lockIcon)
            case .accessoryCircular:
                circular
            default:
                rectangular
            }
        }
        .privacySensitive()
        .containerBackground(.clear, for: .widget)
    }
    private var inlineText: String {
        guard let car else { return "瑞行车控 · 打开 App 登录" }
        var parts = [lockText, "\(car.range)km"]
        if let batteryText { parts.append(batteryText) }
        return parts.joined(separator: " · ")
    }
    // Primary one-slot layout (reference style): a range progress
    // ring around the lock-state icon and range, e.g. "240 km".
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .stroke(.secondary.opacity(0.3), lineWidth: 4)
                .padding(2)
            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(2)
            VStack(spacing: 0) {
                Image(systemName: lockIcon).font(.system(size: 10, weight: .semibold))
                Text(car.map { "\($0.range)" } ?? "—")
                    .font(.system(size: 16, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text("km").font(.system(size: 8.5)).monospacedDigit()
            }
            .padding(.horizontal, 6)
        }
        .widgetAccentable()
        .accessibilityLabel(car.map { "\(lockText)，续航 \($0.range) 公里" } ?? "瑞行车控，未登录")
    }
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: lockIcon).font(.system(size: 12, weight: .semibold))
                Text(car?.name ?? "瑞行车控").font(.headline).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(detailText).font(.subheadline).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(rectangularStatusText).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetAccentable()
    }
    private var detailText: String {
        guard let car else { return "打开 App 登录后显示车况" }
        return "续航 \(car.range) km · 油量 \(car.fuel)%"
    }
}
struct CheryLockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.lockScreenKind, provider: VehicleWidgetProvider()) { entry in
            LockScreenWidgetView(entry: entry)
        }.configurationDisplayName("瑞行车控 · 锁屏一格")
            .description("推荐圆形一格：续航环形进度加锁状态与续航公里数，点按打开 App；矩形显示车型、续航、油量与已锁/车窗状态，也可改行内。车辆跟随 App「我的 → 桌面小组件」设置，默认当前车辆。")
            .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}

@main struct CheryWidgetBundle: WidgetBundle {
    var body: some Widget {
        CheryStandaloneVehicleWidget()
        CheryVehicleWidget()
        CheryLockScreenWidget()
    }
}
