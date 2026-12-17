# 智联车控（云控/蓝牙钥匙版）

**[写在开源这一天](docs/写在开源这一天.md)**

原生 iOS、Android、HarmonyOS 车控客户端及 Home Assistant 示例。支持云端车控，并提供 iOS 和 Android 蓝牙钥匙源码；不包含原项目历史、厂商二进制、个人车辆授权材料或服务器管理工具。

## iOS

需要 macOS、Xcode 和 iOS 17+。打开 `CheryControl.xcodeproj`，选择 CheryControl Scheme，在 Signing & Capabilities 中设置自己的开发团队和唯一 Bundle ID 后运行。未签名包需自行签名安装。

命令行检查：`swift test`。SDK 位于 `sdk/chery-vehicle-sdk`，基于公开上游版本，保留 App 所需的小程序登录兼容补丁。许可证见 SDK 的 LICENSE。

面容二次验证默认开启，取消验证不发送指令。车辆状态缓存仅供展示，不代表实时状态。诊断日志可能包含账号和车辆隐私，分享前应脱敏。

## Android

需要 JDK 17、Android SDK 35。进入 android 目录执行 `./gradlew :app:assembleDebug`。正式签名请使用自己的本机/CI 配置，不包含开发者证书。地图功能需配置自己的地图 Key。Android 默认启用蓝牙钥匙模块。详情见 [Android 蓝牙钥匙](android/bluetooth-key/README.md)。

## HarmonyOS

使用 DevEco Studio 打开 harmony，安装 ohpm 依赖并配置自己的签名；本仓库不包含签名凭据。

## 范围与验证

本次 iOS 核心测试、iOS 模拟器构建、Android 单元测试和调试构建已通过。设备安装和真实车辆操作需自行验证。

非官方独立项目，使用者须拥有对应账号和车辆授权。软件免费，MIT 许可证。

## 蓝牙钥匙源码

见 [详细实现与接入说明](docs/BLUETOOTH_KEY.md)。无需开发者云端授权码，使用本地配置；官方车辆授权和车端认证仍保留。厂商二进制须自行合法取得，自研协议路径仍有车型/设备兼容边界。
