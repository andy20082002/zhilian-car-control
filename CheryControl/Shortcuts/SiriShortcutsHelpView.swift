import AppIntents
import SwiftUI

struct SiriShortcutsHelpView: View {
    var body: some View {
        List {
            Section("开始使用") {
                ShortcutsLink()
                Text("智云互联请先在 App 选择智云服务并登录，再重新选择对应车辆。车辆标识区分服务，同一 VIN 不会自动跨服务提交。智云空调时长为 5、10、15 分钟，关闭空调可能同时熄火；当前位置和电动尾门暂不开放。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("先在本 App 登录真实账号，再到“快捷指令”的 App 操作中选择“奇瑞车控”，添加操作并选择车辆。多车账号请明确选择目标车辆。")
                    .font(.subheadline)
            }
            Section("可以对 Siri 说") {
                Text("“用奇瑞车控查询车况”")
                Text("“用奇瑞车控锁车”")
                Text("“用奇瑞车控关窗”")
                Text("“用奇瑞车控开启空调”")
                Text("“用奇瑞车控鸣笛闪灯”")
                Text("“用奇瑞车控查询车控回执”")
                Text("也可创建自己的快捷指令，为解锁、开窗、尾门、发动机等操作设置自定义名称。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("可组合的操作") {
                Text("查询车辆状态；读取续航、油量、里程、锁车、发动机、空调、车窗或上报时间；执行全部现有车控；查询原指令回执；获取 NTSP 车辆位置链接。")
                Text("开启空调支持 16～30℃、5～30 分钟。DTSP 暂不支持位置查询。未知车况不会当作已锁车或已关闭。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("执行方式") {
                Text("运行时会打开本 App，并要求运行设备已解锁。登录过期会提示重新登录；确认弹窗沿用设置中的“车控前弹窗确认”。")
                Text("车控返回“已受理”不代表车辆已执行。可等待片刻后运行“查询车控回执”；存在待确认指令时禁止重复提交，超时不会自动重发。车况为云端快照，请核对上报时间。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Siri 与快捷指令").navigationBarTitleDisplayMode(.inline)
    }
}
