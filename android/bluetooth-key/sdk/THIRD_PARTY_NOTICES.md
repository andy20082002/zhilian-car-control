# 来源与许可保留

本 Android 蓝牙移植主要依据智联 App 中自行实现的 Swift 协议代码与独立实验组件，不携带或链接厂商银基 SDK、native .so 或框架。

复用了既有 SDK 的部分协议结构和测试思路，既有 MIT 版权与许可全文保留在 licenses/MIT-existing-sdk.txt。

Gradle wrapper 的 Apache2.0 许可及通知随包保留在 licenses/Gradle-LICENSE.txt、licenses/Gradle-NOTICE.txt。Android Gradle Plugin、Kotlin编译器、JUnit、org.json测试运行库均为构建时下载依赖；测试库与编译器未装入发布AAR。Kotlin运行库由宿主提供。

此说明没有授权使用厂家服务或为车辆签发钥匙的含义；相关服务仍使用调用者自己的有效账号和车辆权限。
