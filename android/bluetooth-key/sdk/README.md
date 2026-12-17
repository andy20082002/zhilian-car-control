# Android BLE SDK

智联 Android 蓝牙钥匙使用本目录中的 `:chery-bluetooth-key` 源码模块。原有许可和第三方声明随源码保留。

车型配置及校验入口：`src/main/java/cn/wfsever/chery/blekey/protocol/VehicleTarget.kt`。
当前复制不扩展车型映射，M1EPHEV 配对类型仍待可靠依据确认。
不要仅根据相似车型把缺失类型改成默认值。
