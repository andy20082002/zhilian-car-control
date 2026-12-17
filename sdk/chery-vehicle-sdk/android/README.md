# Android / Kotlin 0.10.1

新增 [STSP平台2车况、权限、常用控制与原始指令实验入口](../docs/stsp.md)，新增控制尚未实车验证。

原生 Android Library，Android 8.0 / API 26+，JDK 17，Kotlin 2.1.20，AGP 8.9.2。无第三方运行时依赖，输出 AAR。

## 构建与接入

安装 Gradle 8.14 和 Android SDK 35，配置 `JAVA_HOME` 与 `ANDROID_HOME`（若设置 ANDROID_SDK_ROOT，必须与之相同）：

```sh
cd android
gradle testReleaseUnitTest assembleRelease
# build/outputs/aar/chery-vehicle-sdk-release.aar
```

可将源码作为 Gradle 子项目 `implementation(project(":chery-sdk"))`，或复制 AAR 到应用的 `libs/` 后 `implementation(files("libs/chery-vehicle-sdk-release.aar"))`。AAR 包含协议配置 assets，Manifest 声明 INTERNET 权限；仅使用 HTTPS。

```kotlin
import io.github.cheryvehiclesdk.*
val client = CheryClient(Config.bundled(context))
// 同步接口：在 Dispatchers.IO / Executor 等后台线程调用，禁止主线程。
client.login(phoneFromUser, passwordFromUser)
val cars = client.vehicles()
val state = client.state(selectedVIN)
val permissions = client.permissions(selectedVIN)
```

```kotlin
// 仅在用户主动要求锁车时下发。
val ticket = client.lock(selectedVIN)
val receipt = client.waitForCommand(ticket)
```

API 与其他版本保持同样语义：`refreshAppToken`、`refreshSDKToken`、`query`、`lock`、`unlock`、`startEngine(minutes,vin)`、`stopEngine`、`controlWindows("open"/"close"/"vent",vin)`、`controlTailgate`、`submitUnverified`、`commandResult`、`waitForCommand`。

解锁、熄火、尾门和 raw 控制必须显式 `allowUnverified=true`。客户端方法串行执行；不要在主线程等待。`JSONObject` 保留协议类型，发动机时长必须正整数，空调时长必须数字字符串。

默认只有内存 session；`exportSession().toJson()` 含 token，交由应用的 Android Keystore 加密存储。`importSession` 做副本恢复，`clearSession` 不会删除应用自行存储的数据。不得日志输出导出的 JSON。

`CheryException.kind == "uncertain"` 或 `"timeout"` 时保留 `ticket`，用 `commandResult` 继续查询，禁止自动重发。可注入 `HTTPTransport` 做离线测试；自定义 HTTP 必须禁止重定向与命令自动重试。

云端 SDK 不实现 BLE 钥匙；[验证边界](../docs/native-sdks.md)。AAR 尚未上传 Maven Central，可用 `gradle publishToMavenLocal` 发布到本机 Maven。

## 验证码登录

0.4.0 新增发送登录短信与验证码登录接口，见 [调用流程、方法名与滑块参数说明](../docs/sms-login.md)。短信只在显式调用时发送；验证码保留为字符串，失败保留原会话，不自动重试。

## 全量 NTSP 车控

0.5.0 补齐 53 个车控任务变体、47 条请求路径。新增统一生成的命名控制入口、嵌套计划参数校验与只在内存保存的 opaque 控制凭证，见 [全部动作和调用示例](../docs/vehicle-controls.md)。本轮只扩展车控，不新增社区/商城/签到。

## DTSP 平台适配

0.6.0 新增车辆 `platform=1` 的车况、权限和六类常用车控；原方法自动分流，无需强改平台。受理票据使用服务端 seq，回执按票据 platform 分流。其他 NTSP 动作在 DTSP 上明确拒绝，详见 [DTSP 参数、验证与限制](../docs/dtsp.md)。

## 智云互联（0.7.0）

新增独立 `ZhiyunClient`，支持短信登录、设备验证、车况与16种车控请求变体。登录态与原奇瑞汽车客户端隔离，控制不自动重试，详情见 [跨端接入和验证范围](../docs/zhiyun.md)。

## 混动电量（0.7.1）

补齐 `electricitySurplus`、`electricitymileage` 的数值映射；0%有效，未知值为空，原始字段不变。见 [各端调用示例](../docs/vehicle-energy.md)。

## 智云返回规范（0.7.2）

新增规范车况查询、车控回执和业务错误格式；旧原始返回保持兼容。见 [字段、状态和各端调用方式](../docs/zhiyun-responses.md)。

## 权限与车型能力（0.8.0）

新增智云权限972查询、三态权限解析、动力类型与后备箱能力信息；机械后备箱解锁与电动尾门升降分开，未确认硬件保持未知。见 [接入与验证边界](../docs/vehicle-capabilities.md)。

## 控制回执错误说明（0.8.1）

DTSP 回执新增 `message`（Go 为 `Message`），透传服务端 `codeMsg`；结果码和原因列表不变。缺失或非字符串说明返回空字符串，VIN/序号不匹配的回执不会暴露说明。详见 [错误说明](../docs/control-result-messages.md)。

### STSP 实验控制

平台 2 的锁车、解锁、发动机启动/停止、尾门、车窗及空调已提供协议映射，新增映射尚未实车验证。空调温度为 16～32℃；`times` 不映射 STSP 时长。底层请求使用 `command: {code, value, extCmd}` 对象，温度与四窗扩展使用 `extCmd` 指令数组。

`submitSTSPCommand` 必须指定当前账号车辆 VIN，且仅接受平台 2。返回的票据可复用 `commandResult`/`waitForCommand`；提交结果不明确时返回 uncertain，不自动重发。

```kotlin
val ticket = client.submitSTSPCommand(vin,
    JSONObject().put("code", "REMOTE_START_UP").put("value", 0))
val result = client.commandResult(ticket)
```

`REMOTE_START_UP` 的值 `0` 是单向整车启动，不能用于关闭车辆；`POWER_ON_OFF` 的值 `1`/`2` 表示上下电。上述操作的真实车辆支持情况需要自行验证。原始指令的 `code` 必填，`value` 为可选 JSON 标量；`extCmd` 必须为指令对象数组，子指令可递归包含 `extCmd` 数组。允许如 `preOutTime` 的额外安全名称标量字段，拒绝覆盖 `userId`、`vin`、`path`；最大深度 8、指令节点 128、单数组 32 项、总 JSON 64 KiB。
### 本仓库应用侧票据保护扩展

`CheryClient` 追加可选参数 `beforeSubmit: ((CommandTicket) -> Unit)?`，兼容已有调用。创建 VIN / seq 后、发送控制 HTTP 前调用；回调收到 `accepted=false` 的原始票据。宿主应同步加密持久化，失败时抛异常以阻止发送。回调不自动重试，回执仍用原 VIN / seq 查询。

### 本地与 iOS 同步修复

Android 本地扩展：DTSP 控制在发送前同样调用 beforeSubmit，空 seq 占位持久化失败就不发送；DTSP 回执 1008 仅在回执接口返回 pending，原有有限等待及禁止重发语义不变。CommandResult 增加可选 message 保留 DTSP codeMsg，reasons 原样保留 codeList。HTTPResponse 可选 headers 用于宿主诊断；NativeHTTPTransport 保留重定向关闭和 POST 固定长度流模式。

刷新令牌接口仅在 HTTP 400 或 HTTP 2xx / 业务 400 且明确失效消息或 OAuth 失效码时转 authentication。其他端点、普通参数 400 和 500 不做此转换。宿主负责清理失效会话，SDK 不删除宿主票据。

### 本项目的 iOS 非组件同步补丁（0.8.1）

宿主继续保留 beforeSubmit 和原票据保护等本地扩展。新增 DTSPWakeupException / DTSPParameterException，用于区分 616 云端唤醒拒绝、DTSP 业务 401 参数错误与 HTTP 401 认证失效；控制提交超时至少 60 秒，空调只继承当前车辆实际返回的 airType。这是本工作区与 iOS 宿主对齐的本地扩展，不声称是上游发行版的新增 API。0.8.1 上游的严格 codeMsg 回执保留逻辑不改写。

## 小程序登录测试通道

构造 `CheryClient(..., loginChannel = CheryLoginChannel.MINI_PROGRAM)` 后，`sendSmsCode` / `loginSms` 使用 source=21 的纯 JSON 协议；验证码保持字符串，支持前导零。不支持密码登录。会话新增可选 auth_channel，禁止跨通道导入；旧会话仍按 App 通道处理。认证失败不会自动重放或刷新，需重新登录。客户端的 App 网关读取会使用此通道，无真实车辆验证，调用方应将会话与 App 通道分开存储，并共享未确认指令日志。

## 0.11.0 同步

新增跨平台座椅、命名 STSP 功能、车辆健康与告警归一化；保留本地 App / 小程序登录通道和原回执保护。命名功能在发送前严格验证参数，不接入蓝牙 SDK。

## 0.12.0 滑块验证

`SliderSession(phone)` 配合 `SliderCaptchaDialog.show` 展示官方页面，由用户手动验证；成功后调用 `sendSmsCodeWithSlider`，会在发送前消费一次证明。会话不落盘、不记录日志，取消/过期不发送，失败不自动重放。宿主需要 AndroidX WebKit，模块已声明传递依赖。

## 0.13.0
默认使用轻量腾讯滑块页面，保留官方页面选项。来源及随机 nonce 双重校验，凭证限次使用。App 仅在明确要求验证时展示。
