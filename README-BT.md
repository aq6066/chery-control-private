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

- 开关、开锁阈值（滑杆 -90…-40 dBm）、上锁阈值（-100…-50 dBm）、断开自动上锁开关。
- 默认开锁 **-65 dBm**、上锁 **-85 dBm**。掌车帝脱壳材料静态查看未找到感应档位数值（无「感应」相关字符串），此为经验默认值，**必须车边校准**。
- 连接后每 1 秒 readRSSI，5 点滑动平均；连续 3 次满足条件才触发（防抖）；开锁阈值强于上锁阈值形成滞回区；动作后 10 秒冷却；状态机记录锁状态不重复发帧。
- 设置页实时显示当前 RSSI 与感应锁状态。校准法：站在想开锁的距离记下信号值，开锁阈值设在该值附近；走远到想上锁的距离同理。注意开锁阈值必须大于上锁阈值（-65 > -85），设反会互相打架。
- 「断开自动上锁」：断开后物理上无法再发帧，实现为重连后若信号仍弱于上锁阈值则补发上锁。可靠上锁靠走远阈值在断开前触发。
- 后台（2026-12-22 修复 v0.1 后台无法使用）：① 后台扫描必须指定服务 UUID，`withServices:nil` 在后台不投递结果——现前台全扫按名字过滤、进后台切服务 UUID 扫描；② 首次连上后记住盒子 identifier，后台/断线优先 `retrievePeripherals` + `connect` 直连挂起等待（设备出现即唤醒 App），不依赖广播是否带服务 UUID；③ `CBCentralManager` 带 restore identifier，App 启动即创建，系统回收后蓝牙事件可拉起并走 `willRestoreState` 恢复连接；④ RSSI 轮询改 DispatchSourceTimer。
- 后台使用条件：感应开关保持开启；首次在前台连上一次完成授权并记住盒子；**不要上滑杀掉 App**——用户主动杀掉后 iOS 不做状态恢复，感应必停（系统限制，无解）；锁屏、切后台、系统回收均可恢复。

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
