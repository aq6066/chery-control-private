import SwiftUI

@main struct CheryWatchApp: App {
    @StateObject private var model = WatchModel()
    var body: some Scene { WindowGroup { WatchHomeView().environmentObject(model).tint(WatchDesign.mint).modifier(WatchPreviewTextSize()) } }
}

private enum WatchPage: Int, CaseIterable {
    case overview, controls, details
    var title: String { ["概览", "控车", "详情"][rawValue] }
}

struct WatchHomeView: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: WatchPage = .overview
    @State private var proposal: WatchConfirmation?
    @State private var showingOperation = false
    @State private var acknowledge = false

    var body: some View {
        NavigationStack {
            Group {
                if let state = model.state {
                    TabView(selection: $page) {
                        overview(state)
                            .tag(WatchPage.overview)
                        controls(state)
                            .tag(WatchPage.controls)
                        details(state)
                            .tag(WatchPage.details)
                    }
                    .tabViewStyle(.page)
                } else {
                    emptyState
                }
            }
            .background(WatchDesign.background.ignoresSafeArea())
            .navigationTitle(model.state?.name ?? "瑞行车控")
            .navigationBarTitleDisplayMode(.inline)
        }
            .sheet(isPresented: $showingOperation) {
                if let proposal {
                    WatchConfirmView(proposal: proposal) {
                        self.proposal = nil
                        model.command(proposal)
                    } cancel: { showingOperation = false }
                } else {
                    WatchOperationView(acknowledge: { acknowledge = true }, close: { showingOperation = false })
                        .environmentObject(model)
                        .confirmationDialog("已在手机核实结果？", isPresented: $acknowledge, titleVisibility: .visible) {
                            Button("已核实，解除提醒") { model.acknowledge(); showingOperation = false }
                            Button("取消", role: .cancel) {}
                        } message: { Text("仅解除手表提醒，手机中未确认的指令仍需处理。") }
                }
            }
            .onChange(of: phase) { _, value in if value == .active { model.sync() } }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--watch-page=controls") { page = .controls }
                if ProcessInfo.processInfo.arguments.contains("--watch-page=details") { page = .details }
                if ProcessInfo.processInfo.arguments.contains("--watch-screen=confirm"), let state = model.state, let button = state.buttons.first(where: { $0.id == "airOn" }) {
                    proposal = model.proposal(button); showingOperation = true
                }
                if ProcessInfo.processInfo.arguments.contains("--watch-screen=feedback") { showingOperation = true }
                #endif
            }
    }

    private var overviewLayout: AnyLayout {
        textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 6))
    }
    private var energyLayout: AnyLayout {
        textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
    }
    private func identity(_ state: WatchVehicleState) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: state.name).font(.caption2.weight(.medium)).foregroundColor(.white).lineLimit(1)
            Spacer(minLength: 2)
            Text(verbatim: (model.isPreview ? "演示 · " : "") + state.suffix)
                .font(.caption2).foregroundColor(WatchDesign.secondary).lineLimit(1).fixedSize()
        }.frame(minHeight: 20)
    }
    private func overview(_ state: WatchVehicleState) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                // Studio SUV Stage with Lock Status Badge
                ZStack(alignment: .topTrailing) {
                    Image("StudioSUV")
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 74)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .black, location: 0.16),
                                    .init(color: .black, location: 0.84),
                                    .init(color: .clear, location: 1.0),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )

                    HStack(spacing: 3) {
                        Circle()
                            .fill(lockColor(state))
                            .frame(width: 5, height: 5)
                        Text(lockLabel(state))
                            .watchFont(9.5, weight: .semibold)
                            .foregroundStyle(lockColor(state))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(WatchDesign.surface.opacity(0.9), in: Capsule())
                    .overlay(Capsule().stroke(lockColor(state).opacity(0.4), lineWidth: 0.8))
                }
                .padding(.top, 2)

                // Range Hero + Suffix
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(primaryRange(state))
                        .watchFont(30, weight: .light, design: .rounded)
                        .tracking(-1)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("km")
                        .watchFont(11, weight: .medium)
                        .foregroundStyle(WatchDesign.secondary)
                    Spacer()
                    Text((model.isPreview ? "演示 · " : "") + state.suffix)
                        .watchFont(10)
                        .foregroundStyle(WatchDesign.secondary)
                }

                energyLayout {
                    if state.dashboard?.pureElectric != true { energyCell("油量", icon: "fuelpump.fill", value: state.dashboard?.fuel) }
                    if state.dashboard?.pureElectric == true || state.dashboard?.battery != "—" && state.dashboard?.battery != nil {
                        energyCell("电量", icon: "bolt.fill", value: state.dashboard?.battery)
                    }
                }
                Button { model.sync(refresh: true) } label: {
                    HStack(spacing: 4) {
                        if model.busy { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "arrow.clockwise").watchFont(9) }
                        Text(compactReport(state.reportTime)).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: model.reachable ? "iphone" : "iphone.slash").foregroundStyle(model.reachable ? WatchDesign.secondary : WatchDesign.amber)
                    }.watchFont(10).foregroundStyle(WatchDesign.secondary)
                        .frame(minHeight: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.busy)
                if model.pending != nil || model.feedback != nil { feedbackButton }
            }.padding(.horizontal, 10).padding(.bottom, 8)
        }
    }
    private func controls(_ state: WatchVehicleState) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                if model.pending != nil { feedbackButton }
                else if !model.reachable {
                    HStack(spacing: 4) {
                        Image(systemName: "iphone.slash")
                        Text("手机未连接")
                    }
                    .watchFont(10, weight: .medium)
                    .foregroundStyle(WatchDesign.amber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(WatchDesign.amber.opacity(0.14), in: Capsule())
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 7) {
                    ForEach(state.buttons) { button in
                        let activeColor = activeControlColor(for: button.id, state: state)
                        Button {
                            if model.reachable { proposal = model.proposal(button) }
                            else { proposal = nil; model.showOfflineFeedback() }
                            showingOperation = true
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: button.icon)
                                        .watchFont(18, weight: .medium)
                                        .foregroundStyle(activeColor ?? WatchDesign.mint)
                                    Spacer()
                                    if let activeColor {
                                        Circle()
                                            .fill(activeColor)
                                            .frame(width: 5, height: 5)
                                    }
                                }
                                Text(shortTitle(button.id, fallback: button.title))
                                    .watchFont(12, weight: .semibold)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                            .background(
                                (activeColor ?? Color.clear).opacity(activeColor != nil ? 0.14 : 0),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(activeColor != nil ? AnyShapeStyle(activeColor!.opacity(0.45)) : AnyShapeStyle(Color.clear), lineWidth: 1)
                            )
                        }
                        .buttonStyle(WatchPressStyle())
                        .disabled(model.busy || model.pending != nil)
                        .opacity(model.pending != nil ? 0.45 : 1)
                        .accessibilityLabel(button.title)
                        .accessibilityHint("打开车辆与参数确认页面")
                    }
                }

                if state.buttons.isEmpty {
                    VStack(spacing: 4) {
                        Label("还没有快捷按钮", systemImage: "square.grid.2x2").font(.footnote)
                        Text("在手机端「车辆 → 全部车控」中添加").font(.caption2).foregroundStyle(WatchDesign.secondary)
                    }
                    .padding(.vertical, 12)
                } else {
                    Text("轻点选择，确认后发送")
                        .watchFont(10)
                        .foregroundStyle(WatchDesign.secondary)
                }

                if model.feedback != nil, model.pending == nil { feedbackButton }
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
    }

    private func details(_ state: WatchVehicleState) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 0) {
                    statusRow("门锁", value: lockLabel(state), icon: "lock.fill", tint: lockColor(state))
                    Divider().overlay(Color.white.opacity(0.08))
                    let airOn = state.dashboard?.airOn
                    statusRow("空调", value: airOn.map { $0 ? "已开启" : "已关闭" } ?? "未知", icon: "fan.fill", tint: airOn == true ? WatchDesign.mint : WatchDesign.secondary)
                    Divider().overlay(Color.white.opacity(0.08))
                    statusRow("车窗", value: state.dashboard?.windows ?? "未知", icon: "window.ceiling", tint: WatchDesign.mint)
                }
                .padding(.horizontal, 10)
                .background(WatchDesign.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(WatchDesign.border, lineWidth: 1))

                let extraDetails = Array(state.details.dropFirst(3))
                if !extraDetails.isEmpty {
                    Text("更多车况")
                        .watchFont(10, weight: .semibold)
                        .foregroundStyle(WatchDesign.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        ForEach(Array(extraDetails.enumerated()), id: \.offset) { index, detail in
                            Text(detail)
                                .watchFont(12)
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                            if index < extraDetails.count - 1 {
                                Divider().overlay(Color.white.opacity(0.08))
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .background(WatchDesign.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(WatchDesign.border, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Label("上报时间", systemImage: "clock")
                        .watchFont(10, weight: .medium)
                        .foregroundStyle(WatchDesign.secondary)
                    Text(state.reportTime)
                        .watchFont(12, weight: .medium)
                        .monospacedDigit()
                    Text("云端快照仅供参考，请以实车为准")
                        .watchFont(9.5)
                        .foregroundStyle(WatchDesign.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WatchDesign.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(WatchDesign.border, lineWidth: 1))

                WatchPrimaryButton(title: "刷新车况", icon: "arrow.clockwise") { model.sync(refresh: true) }
                    .disabled(model.busy)

                Button {
                    model.sync()
                } label: {
                    Text("同步手机配置")
                        .watchFont(12, weight: .medium)
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(WatchPressStyle(filled: false))
                .disabled(model.busy)

                if !model.message.isEmpty {
                    Text(model.message)
                        .watchFont(10)
                        .foregroundStyle(WatchDesign.secondary)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
    }

    private func activeControlColor(for id: String, state: WatchVehicleState) -> Color? {
        switch id {
        case "lock": return state.dashboard?.locked == true ? WatchDesign.ready : nil
        case "unlock": return state.dashboard?.locked == false ? WatchDesign.amber : nil
        case "airOn": return state.dashboard?.airOn == true ? WatchDesign.mint : nil
        default: return nil
        }
    }
    private var feedbackButton: some View {
        Button { proposal = nil; showingOperation = true } label: {
            HStack(spacing: 6) {
                Image(systemName: model.feedback?.kind.icon ?? "clock")
                Text(model.feedback?.kind.title ?? "查询原指令")
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").watchFont(9, weight: .semibold)
            }.watchFont(12, weight: .medium).foregroundStyle(model.feedback?.kind.color ?? WatchDesign.amber)
                .padding(.horizontal, 10).frame(minHeight: 44)
                .background(WatchDesign.surface, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "applewatch.and.arrow.forward").watchFont(34).foregroundStyle(WatchDesign.mint).padding(.top, 12)
                Text("先连接你的车").watchFont(19, weight: .semibold, design: .rounded)
                Text("在 iPhone 登录并选择车辆，\n再同步到手表。").watchFont(12).foregroundStyle(WatchDesign.secondary).multilineTextAlignment(.center)
                WatchPrimaryButton(title: model.busy ? "正在连接…" : "连接 iPhone", icon: "iphone") { model.sync() }.disabled(model.busy)
                Text(model.message).watchFont(10).foregroundStyle(WatchDesign.secondary).multilineTextAlignment(.center)
            }.padding(.horizontal, 12)
        }
    }
    private func energyCell(_ title: String, icon: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    Image(systemName: icon).watchFont(10)
                    Text(title).watchFont(10).foregroundStyle(WatchDesign.secondary).fixedSize()
                    Spacer(minLength: 3)
                    Text((value ?? "—") + "%").watchFont(13, weight: .semibold, design: .rounded).monospacedDigit().fixedSize()
                }
                HStack(spacing: 4) {
                    Image(systemName: icon).watchFont(11)
                    Spacer(minLength: 0)
                    Text((value ?? "—") + "%").watchFont(14, weight: .semibold, design: .rounded).monospacedDigit().fixedSize()
                }
            }
            GeometryReader { geometry in
                Capsule().fill(Color.white.opacity(0.08))
                    .overlay(alignment: .leading) {
                        if let number = value.flatMap(Double.init), number.isFinite, (0...100).contains(number) {
                            Capsule().fill(WatchDesign.mint).frame(width: geometry.size.width * number / 100)
                        }
                    }
            }.frame(height: 3)
        }.foregroundStyle(WatchDesign.mint).padding(6).frame(maxWidth: .infinity)
            .background(WatchDesign.surface, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .ignore).accessibilityLabel(title + "，" + (value.flatMap { $0 == "—" ? nil : $0 }.map { $0 + "百分比" } ?? "未知"))
    }
    private func statusRow(_ title: String, value: String, icon: String, tint: Color = WatchDesign.secondary) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).watchFont(12).foregroundStyle(tint).frame(width: 16)
            Text(title).foregroundStyle(WatchDesign.secondary)
            Spacer(minLength: 4)
            Text(value).foregroundStyle(.white).multilineTextAlignment(.trailing)
        }.watchFont(12).padding(.vertical, 10).accessibilityElement(children: .combine)
    }
    private func primaryRange(_ state: WatchVehicleState) -> String {
        guard let dashboard = state.dashboard else { return "—" }
        return dashboard.pureElectric ? dashboard.electricRange : dashboard.range
    }
    private func lockLabel(_ state: WatchVehicleState) -> String { state.dashboard?.locked.map { $0 ? "已锁车" : "未锁车" } ?? "门锁未知" }
    private func lockColor(_ state: WatchVehicleState) -> Color { state.dashboard?.locked == true ? WatchDesign.ready : state.dashboard?.locked == false ? WatchDesign.amber : WatchDesign.secondary }
    private func compactReport(_ value: String) -> String {
        // Keep the calendar date: an old cloud snapshot must not look like today's data.
        if value.count == 19, value.hasPrefix(String(Calendar.current.component(.year, from: Date())) + "-") { return String(value.dropFirst(5).prefix(11)) }
        return value
    }
    private func shortTitle(_ id: String, fallback: String) -> String {
        ["airOn": "开启空调", "airOff": "关闭空调", "findCar": "鸣笛寻车"][id] ?? fallback
    }
}
