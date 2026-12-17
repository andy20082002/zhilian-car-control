#if !WIDGETS_DISABLED
import SwiftUI

struct WidgetHelpView: View {
    @EnvironmentObject private var model: AppModel
    @State private var sharedAvailable = false
    @State private var sharedVehicleCount = 0
    @State private var syncMessage = ""
    @State private var syncing = false
    @State private var notificationStatus = "检查中…"
    @State private var requestingNotifications = false
    @Environment(\.scenePhase) private var scenePhase
    private func checkSharedState() {
        let store = WidgetStore()
        sharedAvailable = store.available
        sharedVehicleCount = store.load().vehicles.count
    }
    var body: some View {
        List {
            Section("自定义布局") {
                Text("长按桌面组件 → 编辑小组件，在“显示按钮”中选择操作。需要自定义顺序时，使用下方布局编辑器拖动排序，复制布局码粘贴到组件的“按钮布局码”；布局码会覆盖按钮选择。刷新和回执也可自由添加或移除，不再固定显示。空列表可只显示车辆与贴纸。")
                Text("小号最多显示 4 项，中号 8 项，大号 14 项；按所选顺序自动排列，超过容量会显示提示。按钮较少时，贴纸填充空白区域。")
                    .font(.caption).foregroundStyle(.secondary)
                NavigationLink("选择按钮并拖动排序") { WidgetLayoutEditorView() }
                NavigationLink("制作自定义 PNG 贴纸") { WidgetStickerImportView() }
                Text("内置轿车和 SUV 贴纸可直接选择。自定义贴纸码随组件配置保存，无需 App Group；每个组件可以使用不同的按钮与贴纸。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("签名兼容检查") {
                LabeledContent("主 App", value: WidgetSigningCheck.status(bundle: .main).title)
                LabeledContent("小组件", value: WidgetSigningCheck.embeddedWidgetBundle.map { WidgetSigningCheck.status(bundle: $0).title } ?? "未找到扩展")
                Text("独立控制无需 App Group，但仍需要主 App 和小组件各自具有匹配 Bundle ID 的签名与描述文件。将同一份固定应用标识的描述文件套给两者，可能导致组件停留在占位状态，配置和按钮的 App Intent 无法解析。请使用分别匹配两者标识的描述文件，或使用 Xcode 个人账号自动签名。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("此处只核对包内描述文件标识，不能代替系统签名校验；显示匹配也不代表所有权限均有效。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("组件操作反馈") {
                LabeledContent("结果通知", value: notificationStatus)
                Button("开启组件结果通知") {
                    requestingNotifications = true
                    Task {
                        do { try await WidgetFeedback.shared.requestAuthorization() }
                        catch { syncMessage = error.localizedDescription }
                        notificationStatus = await WidgetFeedback.shared.authorizationText()
                        requestingNotifications = false
                    }
                }.disabled(requestingNotifications)
                Button("打开系统通知设置") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                Text("组件操作使用本地通知反馈，无需 App Group 或推送证书。提交后先提示受理，再查询原回执约 15 秒；未取得最终结果会明确提示待确认，不会重发控制。查询车况和回执也会通知结果。请允许横幅通知；专注模式、静音及系统通知设置可能影响显示。通知可能显示车况信息。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("无应用组权限：独立控制组件") {
                Text("添加“奇瑞车控 · 独立控制”。在账号页长按复制车辆的完整 VIN，编辑桌面组件，选择与 App 一致的车辆服务并粘贴 VIN，可另填组件显示名称。此组件不读取共享文件，也不要求先创建快捷指令。")
                Text("按钮直接调用主 App 后台操作，并校验登录账号、车辆归属和未确认指令。刷新与回执通过结果通知反馈，桌面不显示共享车况；别名需要在组件配置里手动填写。此模式不解决签名工具删除扩展或系统不允许运行扩展的问题。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("有应用组权限：车况组件") {
                Text("先在 App 登录并刷新车辆列表。长按 iPhone 桌面空白处，点编辑 → 添加小组件，搜索“奇瑞车控”。添加后长按组件 → 编辑小组件，选择目标车辆。")
                Text("各尺寸均支持自选按钮与顺序。刷新用于更新云端快照，回执用于查询原指令；二者需自行添加到按钮列表。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("后台操作") {
                Text("点击组件按钮会在后台执行，无需先进入 App 页面。设备需解锁；登录过期时请进入 App 重新登录。开启“车控前弹窗确认”后可能显示系统确认。")
                Text("空调沿用 App 当前设置，默认 24℃、10 分钟。提交受理不等于执行成功，请查询回执。存在未确认指令时不会重复发送；组件展示的是云端快照，上报时间可能较早。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("共享状态") {
                LabeledContent("主 App 共享容器", value: sharedAvailable ? "可读写" : "不可用")
                LabeledContent("App 车辆数", value: "\(model.vehicles.count)")
                LabeledContent("已同步可控车辆", value: "\(sharedVehicleCount)")
                Button(syncing ? "正在同步…" : "重新同步组件车辆") {
                    syncing = true
                    Task {
                        await model.resyncWidgets()
                        checkSharedState()
                        if !sharedAvailable { syncMessage = "共享容器无法写入，请检查 App Group 签名权限。" }
                        else if sharedVehicleCount == 0 { syncMessage = "没有同步到可控车辆，请确认已登录且车辆平台受支持。" }
                        else { syncMessage = "已同步，请关闭并重新打开桌面组件的车辆选择器。若仍无车辆，请检查组件扩展是否使用相同的 App Group。" }
                        syncing = false
                    }
                }.disabled(syncing || model.isBusy)
                if !syncMessage.isEmpty { Text(syncMessage).font(.caption) }
                Text("这里只能检查主 App 的共享权限；组件扩展也必须具有同一个有效应用组权限。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("自行签名时需同时签名主 App 和组件扩展，并为两者保留同一个有效 App Group 权限。共享权限不完整时，组件无法读取车辆。登录令牌保存在主 App 钥匙串，组件共享文件不包含凭证。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("桌面小组件").navigationBarTitleDisplayMode(.inline)
            .onAppear { checkSharedState() }
            .task { notificationStatus = await WidgetFeedback.shared.authorizationText() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { notificationStatus = await WidgetFeedback.shared.authorizationText() } }
            }
    }
}

#endif
