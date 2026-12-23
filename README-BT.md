# 蓝牙钥匙盒子集成说明

把后装数字钥匙盒子（51CarKey，Nordic UART Service）的蓝牙控制 + RSSI 感应模式集成进智联车控（CheryControl）。2026-12-22 合入，基于 commit e359e106。

## 协议要点

- 服务 `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`，RX `6E400002` 写、TX `6E400003` 通知、RANDOM `6E400004`（认证随机数）。**认证不强制**：2026-12-22 车边实测，未做任何认证直发控制帧即执行开/关锁。
- 明文 12 字节帧 `24 <命令> 08 <8 字节参数> 24`，无加密无校验。
- 开锁 `240308000000000000000024`、关锁 `240408000000000000000024`（2026-12-22 车边实测：2403=开锁、2404=关锁）。模块只保留开/关锁与感应模式。
- `2410...` 是认证帧（`24 10 08 <6字节> 00 00 24`）不是状态查询，全零参数等于错密钥，模块已移除该命令、连接后不发。写类型官方恒 Write Without Response，实测直发成功，模块默认已改 withoutResponse。

## 改动清单

- 新增 `CheryControl/Core/AftermarketBoxKeyService.swift`：全局单例，扫描（51CarKey 前缀 + 服务 UUID）、连接、订阅 TX、发帧、响应日志、断线重连、感应模式引擎。Aftermarket 前缀避开仓内原有数字钥匙逻辑。
- 新增 `CheryControl/UI/AftermarketBoxKeyView.swift`：「蓝牙钥匙」页，连接状态、感应模式设置、命令按钮、响应日志。
- `CheryControl/UI/ContentView.swift`：底部 Tab 新增「蓝牙钥匙」（爱车/车辆/蓝牙钥匙/我的）。
- `CheryControl/UI/CheryControlApp.swift`：感应模式开启时 App 启动即开始扫描连接。
- 新增 `.github/workflows/build-unsigned-ipa.yml`：手动触发，macos-14 未签名构建（仓库未共享 CheryControl scheme，故用 `-target CheryControl`）打包 IPA artifact。
- 工程为文件系统同步组（PBXFileSystemSynchronizedRootGroup），新文件自动纳入 CheryControl target，未改 project.pbxproj。
- `Config/AppInfo.plist` 原有 `NSBluetoothAlwaysUsageDescription` 与 `UIBackgroundModes: bluetooth-central + bluetooth-peripheral`，保留原文未改。后台蓝牙会增加耗电；自签名安装与 App Store 审核无关。

## 感应模式

走近自动开锁、走远自动上锁，设置在「蓝牙钥匙」页，存 UserDefaults：

- 开关、开锁阈值（滑杆 -90…-40 dBm）、上锁阈值（-100…-50 dBm）。
- 默认开锁 **-65 dBm**、上锁 **-85 dBm**。掌车帝脱壳材料静态查看未找到感应档位数值（无「感应」相关字符串），此为经验默认值，**必须车边校准**。
- 连接后每 1 秒 readRSSI，5 点滑动平均；连续 3 次满足条件才触发（防抖）；开锁阈值强于上锁阈值形成滞回区；同方向动作后 30 秒冷却；锁状态持久化（断线/重连/状态恢复不重置），已上锁绝不重发。
- 设置页实时显示当前 RSSI 与感应锁状态。校准法：站在想开锁的距离记下信号值，开锁阈值设在该值附近；走远到想上锁的距离同理。注意开锁阈值必须大于上锁阈值（-65 > -85），设反会互相打架。
- 上锁只保留走远阈值一条路径：原「断开后重连补发」与阈值上锁重复致离车锁两次（2026-12-22 实测），已删除。日志每帧标注发送原因（手动/感应阈值）。
- 后台（2026-12-22 修复 v0.1 后台无法使用）：① 后台扫描必须指定服务 UUID，`withServices:nil` 在后台不投递结果——现前台全扫按名字过滤、进后台切服务 UUID 扫描；② 首次连上后记住盒子 identifier，后台/断线优先 `retrievePeripherals` + `connect` 直连挂起等待（设备出现即唤醒 App），不依赖广播是否带服务 UUID；③ `CBCentralManager` 带 restore identifier，App 启动即创建，系统回收后蓝牙事件可拉起并走 `willRestoreState` 恢复连接；④ RSSI 轮询改 DispatchSourceTimer。
- 后台使用条件：感应开关保持开启；首次在前台连上一次完成授权并记住盒子；**不要上滑杀掉 App**——用户主动杀掉后 iOS 不做状态恢复，感应必停（系统限制，无解）；锁屏、切后台、系统回收均可恢复。
- 连接状态刷新（2026-12-22 用户截图：显示已连接但信号未连接）：连接状态区有「刷新状态」按钮，以 peripheral.state 为准复核并纠正 stale 显示，实际已断开则按自动重连设置重新直连/扫描；页面出现与 App 回前台自动刷新一次；readRSSI 报错也会触发复核（此前静默吞错是状态脱节主因）。

## 构建与签名安装

1. Fork 仓库到自己账号并推上这些改动，Actions 页手动运行 “Build unsigned IPA”。
2. 下载 artifact 里的 `CheryControl-unsigned.ipa`。
3. 用自己的签名器签名后安装，或导入 LiveContainer。免费签名 7 天续签，续签需 Wi-Fi + 回环 VPN。

## 车边实测清单

1. 官方 App 完全退出（后台划掉），避免占连接。
2. 打开「蓝牙钥匙」页，确认连上 51CarKey，日志出现 RANDOM 值。
3. 开/关锁已实测通过（2403 开、2404 关，无认证）。
5. 感应模式：开启后站在车边看实时 RSSI 校准开锁阈值，走近确认自动开锁；走远（约 10–20 米）确认自动上锁；临界距离站一会儿确认不反复开关；锁屏放口袋走近/走远各测一次后台感应。

## 已知未验证项

- 响应帧状态字节含义。
- 感应默认阈值为经验值，未实测；RSSI 受手机位置、车身遮挡影响大。
- 本机 Linux 无 Xcode/swiftc，代码未编译验证，仅静态核对（引用、括号、工程同步组、plist 现状）。
- workflow 未实际运行；-target 构建含 Watch 依赖的 unsigned 构建结果待 Actions 实测。

- 感应开锁判定：走近触发前查 App 内已有车况（AppModel.snapshot 的 isLocked/isEngineRunning，不另开请求）；车辆已开锁且发动机发动中则跳过开锁指令。车况缺失/过期（>5 分钟）照常开锁。手动开锁按钮不受限。
- 感应关锁确认：感应关锁指令发出 20 秒后，用 App 内已有刷新（AppModel.refresh）更新车辆状态核对 isLocked；显示已锁（且车况时间不早于关锁指令）只记日志，未锁/未知/未更新则发本地通知「感应关锁未确认」。同一次关锁只查一次、只通知一次；期间又开锁则取消确认。手动关锁不触发。通知权限在感应开启时请求，未授权只记日志。
- 关锁未确认自动补发：确认未锁/未知/未更新（或未登录无法确认）时，先自动补发一次关锁帧（日志原因「关锁未确认补发」）并再次延迟 20 秒确认，仍未确认才发通知。只补发一次；盒子未连接无法补发时直接通知。
- 借鉴简车（红树河熊/原厂钥匙）设计（本地未上传，用户选加 2–6、本地绑定校验不用）：①发动机守卫补全——走远上锁前新鲜快照（≤5 分钟）显示发动机发动中则跳过上锁、不置已上锁，熄火后仍走远会重新命中，日志 60 秒节流；车况缺失/过期照常上锁。②状态帧看门狗——本连接收到过 TX 状态帧后启用，超过 35 秒无状态帧判定假连接断开重连；从未收到状态帧不启用（盒子推帧周期未实证），10 分钟内已看门狗重连过则本连接解除启用，防断-连循环。③重连失败退避——连接失败/带错误断开连续 5 次转低频待命 60 秒，待命后只放行一次复检、再失败回待命，连接成功清零；回前台/打开页面刷新/手动扫描立即取消待命补挂。④离车守护——感应开启时蓝牙断开且 5 分钟内快照显示未锁（且未发出关锁）或未熄火，发本地通知，关锁确认进行中不重复报，10 分钟内只报一次；只提醒不补发关锁帧。⑤判定日志细化——感应触发/跳过日志带平滑 RSSI、阈值、命中计数与快照锁/发动机/车况年龄，被已锁/已开/冷却挡下只在命中刚达标时记一次。
- 阈值校准向导：「蓝牙钥匙」页感应区「站车门边记录」「走开记录」各采集约 5 秒 RSSI 多点平均，「按记录自动设置阈值」按开锁=车门值-3、上锁=走开值+3 写入阈值，间隔不足 10 dB 或站位信号不合理时提示不设置。
- 快捷指令：新增「蓝牙开锁」「蓝牙关锁」两个 App Intent（Shortcuts/AftermarketBoxKeyIntents.swift，已加入 CheryAppShortcuts），执行时等连上盒子（最多约 8 秒）再发帧，需设备解锁认证；可添加到主屏幕。桌面小组件未做：工程主 App 定义 WIDGETS_DISABLED、用 CheryAppNoWidgets.entitlements、CheryWidgets target 未嵌入主 App，硬改工程配置风险大。
- 日志导出：「响应日志」区「导出日志」ShareLink 分享日志文本（带连接状态/阈值/锁状态）。
- 自动发布 workflow：本地新增 `.github/workflows/release.yml`（tag `v*` 触发，macos-26-intel 编译未签名 IPA，softprops/action-gh-release 建 Release 上传）。**只写本地未上传**；Muse GitHub App 无 workflows 权限，需用户手动粘贴到 GitHub 才生效。

## 桌面小组件（2026-12-22 启用）
主 App 已去掉 WIDGETS_DISABLED、entitlements 换回 Config/CheryApp.entitlements（App Group group.f6ec5d42554c0b3a.1（用户证书描述文件授权组）），CheryWidgets（app.serval4238.taurus3258.widgets）已嵌入主 App。组件显示续航/油量/锁状态并带可配置控车按钮，状态行右侧常驻显示数据刷新时间（「更新 HH:mm」，非当天带月日；旧缓存无刷新时刻时退回显示云端「上报」时间，独立控制组件不显示），数据经 App Group 共享、主 App 刷新车况时写入并 reload timeline。设置页「桌面小组件」可同步车辆。共享车况组件新增蓝牙开锁/关锁可配置按钮（默认带上，已添加的组件需长按编辑勾选；独立控制组件不显示这两个按钮）：按钮走 WidgetControlIntent 的蓝牙分支、ForegroundContinuableIntent 在主 App 后台进程调 performBoxKeyCommand 等连接发帧，扩展进程不碰蓝牙；需设备解锁认证、在车辆蓝牙范围内，未连上不发送，结果通知反馈，日志原因记「小组件」。布局（v1.2 本地）：仿坦克小组件版式——左上车型名+更新时间、大号续航数字（可续航 km）+油量进度条、油量/锁状态胶囊标签，右侧车辆图（与首页 Studio3DCarView 同一张 StudioSUV/StudioSUVLight 图等比例缩小，aspectFit 全图显示不拉伸不裁切，套首页同款边缘渐隐；扩展内为 720px 缩小副本约 30KB/张，base64 嵌源码；配置了贴纸则贴纸替代车辆图），底部一排可配置图标按钮（中号 ≤6 个一排、更多两排，小号 2×2，大号 4 列少按钮限高居中）；独立控制组件同版式但不显示续航/油量/锁状态，只显示 VIN 尾号。浅色简洁风（近白底、深色文字、白按钮、克制绿色强调；深色模式中性灰底+深色车辆图保持可读），自带内边距替代系统 content margins。签名注意：主 App Bundle ID 已改为用户证书描述文件的固定标识 app.serval4238.taurus3258，扩展均以其为前缀（.widgets/.watch/.watch.complications），App Group 保持证书授权组 .1（手表 .2）。换证书需同步改 Bundle ID 与 App Group；装上是新 App，需重新登录、感应重设。

<!-- 2026-12-23 重新触发编译 -->

- v1.2（本地未上传，版本号未改）：能源页固定显示平均油耗卡（云端 averageFuel，L/100km，已解析进 snapshot.averageFuelConsumption；纯电不显示，车况条已自选油耗栏位时不重复，云端未上报显示「—」）。无瞬时油耗字段，未用加油后能耗等替代。
