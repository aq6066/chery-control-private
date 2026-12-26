import SwiftUI

/// 当前版本 + 历史版本更新记录（「我的 → 版本与更新记录」）。
/// 记录内容随版本手工维护；当前版本号读 Bundle，不写死。
struct VersionHistoryView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var theme: StudioTheme { StudioTheme(scheme: colorScheme) }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
    }

    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    private struct Entry: Identifiable {
        let version: String
        let title: String
        let items: [String]
        var id: String { version }
    }

    private let entries: [Entry] = [
        Entry(version: "v2.3", title: "离车漏锁修复", items: [
            "修复离车漏锁：信号弱到 -95 左右蓝牙直接断开、上锁阈值 -100 还没凑满就没机会发关锁帧（实测两次）。现信号持续减弱（近 5 秒分段平均单调走弱）到上锁阈值+5（-100 时即 -95）连续命中就提前上锁，赶在断开前；在 -95 附近徘徊、或弱信号时突然增强再减弱的，不提前，仍走边缘感应判定（走远到上锁阈值才锁）；若仍断开未锁，断开 5 秒后刷新车况确认未锁且发动机未发动则自动远程补锁，补不成才通知检查（宽限期、发动机守卫、已上锁不重发不变）",
        ]),
        Entry(version: "v2.2.1", title: "连接与记录修复", items: [
            "修复感应开锁不进操作记录：远程锁车/解锁成功后同步感应锁状态（此前远程锁车后走近会因感应状态仍是已开锁而跳过开锁、不发帧也不留记录）；感应判定命中但跳过发送（已是开锁/上锁状态、车辆已开锁且发动机发动、走远时发动机发动）也在最近操作记录记一条「已记录」说明原因，刚成功发过同方向指令的不重复记；感应发送失败的记录标题由「蓝牙开锁」纠正为「感应开锁」",
            "修复系统蓝牙已连盒子但 App 一直显示「连接中」、当前信号「未连接」：刷新/重连时先接管系统已连接的盒子并发现服务，连接或服务发现卡住超过 15 秒自动重新发现、仍不行取消重连（后台感应挂起等待不受影响），就绪后立即读一次信号；看门狗取消重连计入连续失败、满 5 次转待命防无限循环，状态帧看门狗仅前台断开重连、后台感应不误杀，回前台连接中无看门狗时自动补挂复核",
            "「我的」新增储存空间：显示 App 总占用与本体、文档、应用数据、小组件共享、缓存、临时文件等明细和设备可用空间，可一键清理缓存与临时文件（登录状态、设置与车图不受影响）",
            "「我的」电瓶健康入口换专属图标：电池轮廓加电量填充与闪电，不再是细小的系统图标",
        ]),
        Entry(version: "v2.2", title: "小组件外观定制", items: [
            "感应开锁提速：开锁判定改 3 点中值加连续 2 次确认，信号持续上升走近时趋势预测提前开锁（不等中值爬过阈值），实时信号显示改 3 点平均减小滞后；上锁判定与边缘防抖不变",
            "修复「我的」里最近操作记录与电瓶健康点不进去：两入口改值驱动导航、整行可点，电瓶导出文本不再在页面构建时改状态",
            "首页控车按钮可长按编辑：长按任意按钮进入编辑模式，点按钮更换功能（选已在首页的功能自动交换位置）、拖动排序、点减号删除、点添加补回或新增（一键开窗、远程关闭尾门、开启/关闭空调，按渠道兼容显示），前四个为大卡；选择与顺序保存，重启保留，可恢复默认",
            "新增锁屏小组件，推荐圆形一格：续航环形进度加锁状态与续航公里数；矩形显示车型、续航、油量、已锁与车窗已关等状态，行内保留可选（含发动机、门窗未关部位提示），点按打开 App；长按锁屏自定添加，车辆跟随桌面小组件的显示车辆设置",
            "远程打开尾门补齐入口：全部功能「车门与车窗」类、首页控车、小组件可选动作（智云渠道此前被排除导致没有入口，现按权限自动选电动开尾门或后备箱解锁，发送前服务端校验；QQ 与捷途 NTSP 只读渠道不显示），点按必弹确认防误触",
            "桌面小组件设置页新增卡片预览（小号 2×2/中号/大号，与桌面小号同步：最多 4 个按钮两列、隐藏油量胶囊保留锁状态与更新时间）与外观定制：主题跟随系统/浅色/深色、布局车库/极简/仪表、背景不透明度、显示更新时间、显示刷新按钮、分隔线、排版密度，改完自动同步桌面；共享车况与独立控制桌面组件均支持小号 2×2",
            "自定义动作槽与恢复默认配置（保留显示车辆与独立控制 VIN）；容器与同步显示 App Group 就绪状态、已同步车辆、最近同步与缩略车图缓存，可立即同步并刷新桌面",
            "小组件更新时间默认显示（开关默认开），与状态胶囊同行、靠右后移，小号组件也显示；状态行占满卡片宽度、长文案换行完整显示，不再被更新时间挤截断",
            "「我的」新增最近操作记录：控车、蓝牙开关锁、感应触发、手动刷新的时间与结果（成功/失败/待确认），只保留过去 3 天，过期自动清理，可清空",
            "修复智云互联短信登录设备验证：触发验证后自动清掉已失效的旧登录码，按钮改为「发送设备码/验证本机」并按步骤提示，未发设备码前不能误提交，验证通过后再重新获取登录码",
            "「我的」新增电瓶健康：盒子电压自动记录（只保留过去 7 天，过期自动清理），趋势图、最低/平均/静置/启动前静置/充电电压、启动跌落分析与健康提示（有 2 天以上启动前静置样本时健康判定优先用它，不被熄火后表面电荷抬高），可导出日志与 CSV",
        ]),
        Entry(version: "v2.1", title: "静态小组件与感应边缘优化", items: [
            "小组件改静态组件：不再长按编辑，车辆（默认当前车辆）、按钮、贴纸与独立控制 VIN 都在「我的 → 桌面小组件」设置，按钮点按照常执行；旧组件一直占位的删掉重新添加",
            "感应边缘判定优化：上锁阈值至少比开锁低 8 dB（设置时自动修正），开锁/上锁改中值平滑加连续确认，信号在 -90 多来回抖不再频繁开关锁，走近约 2 秒开锁、走远约 3 秒上锁，开锁后不上锁宽限由 10 秒缩短为 5 秒，拿东西快速离车仍能上锁",
        ]),
        Entry(version: "v2.0", title: "电瓶电压与状态显示优化", items: [
            "车况刷新后统一提醒：未锁、发动机未熄火、车窗/车门/尾箱未关、胎压低、电瓶电压低，多条合并一条通知",
            "同一问题不重复通知，恢复后自动撤掉通知；前台使用时不弹横幅，点通知直达首页状态页",
            "修复钥匙串访问：登录凭据改走系统默认组优先，签名证书的钥匙串组无效时不再报「无法访问本机钥匙串」、不再暂无绑定车辆",
            "新增电瓶电压显示：首页统计卡与蓝牙钥匙页显示盒子实测电压，断开后显示上次值与时间",
            "小组件状态胶囊一行显示，如「车辆已锁·已熄火」不再换行，整体布局更紧凑",
            "首页车辆状态格文案缩短为「已锁·已熄火」，居中单行显示不再溢出",
            "小组件改为动态解析签名证书的 App Group，恢复通用 Bundle ID，换证书签名不用改代码（装上是新 App，需重新登录）",
        ]),
        Entry(version: "v1.5", title: "感应防误锁", items: [
            "绕车防误上锁：开锁后 10 秒宽限期不上锁，上锁须信号持续弱 5 秒，信号回升取消上锁计时（副驾解锁绕车头到主驾不再先闭锁再解锁）",
            "离车守护误报优化：蓝牙断开 5 秒后刷新车况再判定，已锁熄火不通知",
            "删除问题反馈页车端广播采样入口",
        ]),
        Entry(version: "v1.4", title: "发动机状态与开锁提速", items: [
            "首页车辆状态合并显示发动机状态，如「未锁车，发动中」「车辆已锁，已熄火」",
            "小组件锁状态同步显示发动机状态，未锁发动显示「未锁车·发动中」",
            "感应走近开锁提速：采样 0.5 秒、最近 3 点平均判定，走远上锁不变",
            "「我的」页增加当前版本与历史版本更新记录",
        ]),
        Entry(version: "v1.3", title: "瑞行车控", items: [
            "改名瑞行车控，新图标浅色/深色自动切换（简约轿车 + 蓝牙钥匙）",
            "小组件车图同步首页自定义车图，默认图车头朝左",
            "小组件未锁车或门窗未关时红色提示具体部位",
            "启动优化：先显示上次车况快照，车图后台解码，进 App 不再顿一下",
        ]),
        Entry(version: "v1.2", title: "油耗与小组件版式", items: [
            "能源页增加平均油耗（L/100km，云端未上报显示「—」）",
            "小组件改浅色简洁版式：大续航数字、右侧车图等比例、底部按钮",
            "发动机发动时跳过走远自动上锁",
            "蓝牙状态帧看门狗、重连失败退避、离车未锁/未熄火通知",
            "感应判定日志细化（信号、阈值、命中次数、车况依据）",
            "状态页胎压改同款绿色，车窗四扇一排排版",
        ]),
        Entry(version: "v1.1", title: "小组件蓝牙按钮", items: [
            "蓝牙钥匙页删除日志，只保留「我的 → 蓝牙钥匙感应日志」",
            "小组件增加蓝牙开锁/蓝牙关锁按钮与刷新时间",
            "首页右上角蓝牙胶囊点击弹出连接状态与信号强度窗口",
            "状态页四扇车窗逐个显示",
            "组合场景与「全部功能」增加蓝牙开锁/关锁",
        ]),
        Entry(version: "v1.0", title: "蓝牙钥匙版", items: [
            "掌车帝/51CarKey 盒子蓝牙开锁/关锁（只保留开关锁）",
            "蓝牙感应模式：按信号强度走近开锁、走远上锁，带阈值校准向导",
            "感应开锁前车辆已开锁且发动机发动则跳过；感应关锁后确认车况，未确认补发并通知",
            "首页新排布：车辆图与胎压、油量/续航/里程/车辆状态、场景、控车/能源/状态",
            "首页蓝牙开锁/关锁按钮与右上角蓝牙状态强度胶囊",
            "桌面小组件（共享车况版与独立控制版）、蓝牙快捷指令",
            "「我的」页精简，感应日志可导出",
        ]),
    ]

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("当前版本")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                        Text("瑞行车控 v\(Self.currentVersion)（build \(Self.currentBuild)）")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(theme.primaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 10, y: 4)

                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(entry.version)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                Text(entry.title)
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryText)
                                if entry.version == "v\(Self.currentVersion)" {
                                    Text("当前")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(theme.statusReady)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(theme.statusReady.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                            }
                            ForEach(entry.items, id: \.self) { item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("·")
                                        .foregroundStyle(theme.secondaryText)
                                    Text(item)
                                        .font(.subheadline)
                                        .foregroundStyle(theme.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)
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
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
        .navigationTitle("版本与更新记录")
        .navigationBarTitleDisplayMode(.inline)
    }
}
