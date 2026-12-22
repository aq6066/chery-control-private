# 智联车控（云控/蓝牙钥匙版）
## iOS

需要 macOS、Xcode 和 iOS 17+。打开 `CheryControl.xcodeproj`，选择 CheryControl Scheme，在 Signing & Capabilities 中设置自己的开发团队和唯一 Bundle ID 后运行。未签名包需自行签名安装。

命令行检查：`swift test`。SDK 位于 `sdk/chery-vehicle-sdk`，基于公开上游版本，保留 App 所需的小程序登录兼容补丁。许可证见 SDK 的 LICENSE。

面容二次验证默认开启，取消验证不发送指令。车辆状态缓存仅供展示，不代表实时状态。诊断日志可能包含账号和车辆隐私，分享前应脱敏。

## 范围与验证

本次 iOS 核心测试、iOS 模拟器构建、Android 单元测试和调试构建已通过。设备安装和真实车辆操作需自行验证。

非官方独立项目，使用者须拥有对应账号和车辆授权。软件免费，MIT 许可证。

## 蓝牙钥匙源码

见 [详细实现与接入说明](docs/BLUETOOTH_KEY.md)。无需开发者云端授权码，使用本地配置；官方车辆授权和车端认证仍保留。厂商二进制须自行合法取得，自研协议路径仍有车型/设备兼容边界。
