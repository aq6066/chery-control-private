# 蓝牙钥匙盒子集成说明

把后装数字钥匙盒子（51CarKey，Nordic UART Service）的蓝牙控制 + RSSI 感应模式集成进智联车控（CheryControl）。2026-12-22 合入，基于 commit e359e106。

## 协议要点

- 服务 `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`，RX `6E400002` 写、TX `6E400003` 通知、RANDOM `6E400004`（认证相关，未实测）。
- 明文 12 字节帧 `24 <命令> 08 <8 字节参数> 24`，无加密无校验。
- 开锁 `240408000000000000000024`、关锁 `240308...`、尾箱 `240508...`、寻车 `240608...`、启动 `240108...`、熄火 `240208...`、升窗 `24070803...`、降窗 `24070804...`、状态查询 `241008...`。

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
- 后台限制：靠 bluetooth-central 后台模式，App 在后台可保持连接与 RSSI 轮询；App 被用户上滑杀掉后感应失效；长时间后台可能被系统回收。首次使用需在前台打开一次页面完成蓝牙授权与连接。

## 构建与签名安装

1. Fork 仓库到自己账号并推上这些改动，Actions 页手动运行 “Build unsigned IPA”。
2. 下载 artifact 里的 `CheryControl-unsigned.ipa`。
3. 用自己的签名器签名后安装，或导入 LiveContainer。免费签名 7 天续签，续签需 Wi-Fi + 回环 VPN。

## 车边实测清单

1. 官方 App 完全退出（后台划掉），避免占连接。
2. 打开「蓝牙钥匙」页，确认连上 51CarKey，日志出现 RANDOM 值与状态查询响应。
3. 先手动点「开锁」：车动 = 无强制认证；不动但有响应帧 = 记录响应字节回头逆握手；无响应 = 切换 withResponse 开关再试。
4. 手动依次测关锁、尾箱、寻车、升/降窗，记录响应帧。
5. 感应模式：开启后站在车边看实时 RSSI 校准开锁阈值，走近确认自动开锁；走远（约 10–20 米）确认自动上锁；临界距离站一会儿确认不反复开关；锁屏放口袋走近/走远各测一次后台感应。

## 已知未验证项

- 认证握手是否强制（最关键）、写类型 withResponse/withoutResponse、响应帧状态字节含义。
- 感应默认阈值为经验值，未实测；RSSI 受手机位置、车身遮挡影响大。
- 本机 Linux 无 Xcode/swiftc，代码未编译验证，仅静态核对（引用、括号、工程同步组、plist 现状）。
- workflow 未实际运行；-target 构建含 Watch 依赖的 unsigned 构建结果待 Actions 实测。

> 构建触发：2026-12-22 第二次 Actions 运行因 macOS runner 容量不足未获机器，本行提交用于重新触发编译。
