import SwiftUI

struct WatchSettingsStore {
    static let choices: [VehicleAction] = [.lock, .unlock, .airOn, .airOff, .findCar, .windowClose]
    private let defaults = UserDefaults.standard
    var actions: [VehicleAction] {
        guard let values = defaults.stringArray(forKey: "chery.watch.actions") else { return [.lock, .airOn, .airOff, .findCar] }
        return Array(values.compactMap(VehicleAction.init(rawValue:)).filter { Self.choices.contains($0) }.prefix(6))
    }
    var revision: String { defaults.string(forKey: "chery.watch.revision") ?? "initial" }
    func save(_ actions: [VehicleAction]) {
        defaults.set(actions.map(\.rawValue), forKey: "chery.watch.actions")
        defaults.set(UUID().uuidString, forKey: "chery.watch.revision")
    }
}
struct WatchSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var actions = WatchSettingsStore().actions
    var body: some View {
        List {
            Section("表盘组件") {
                NavigationLink { WatchComplicationHelpView() } label: {
                    Label("添加到 Apple Watch 表盘", systemImage: "applewatch.watchface")
                }
                Text("圆形、矩形和单行入口，抬腕看缓存续航，轻点进入手表 App。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("手表快捷按钮 · 最多 6 项") {
                ForEach(actions) { action in Label(action.title, systemImage: action.icon) }
                    .onMove { indices, destination in actions.move(fromOffsets: indices, toOffset: destination); save() }
                    .onDelete { indices in actions.remove(atOffsets: indices); save() }
            }
            Section("添加操作") {
                ForEach(WatchSettingsStore.choices.filter { !actions.contains($0) }) { action in
                    Button { actions.append(action); save() } label: { Label(action.title, systemImage: "plus.circle") }
                        .disabled(actions.count >= 6)
                }
            }
            Section {
                Text("手表跟随手机当前车辆，仅显示该车型支持的操作。每次控车都需在手表确认；空调使用手机当前温度和时长。参数变更后请重新同步。")
                Text("首次使用请在 iPhone 登录并选择车辆，再打开手表 App。手机不可达时只能查看缓存，控车不会排队补发。")
                Button("同步到 Apple Watch") { WatchPhoneBridge.shared.publish(model: model) }
            }
        }.navigationTitle("Apple Watch").toolbar { EditButton() }
    }
    private func save() { WatchSettingsStore().save(actions); WatchPhoneBridge.shared.publish(model: model) }
}

struct WatchComplicationHelpView: View {
    var body: some View {
        List {
            Section("支持的表盘位置") {
                Label("圆形 · 续航数字与车辆入口", systemImage: "circle")
                Label("矩形 · 续航、门锁及上报时间", systemImage: "rectangle")
                Label("单行 · 简要续航与入口", systemImage: "text.alignleft")
                Text("不同表盘提供的位置不同，请选择支持复杂功能的位置。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("在手表上添加") {
                step("1", title: "先同步车辆", detail: "在手机登录并选择车辆，打开手表 App，确认概览里已有车况。")
                step("2", title: "编辑当前表盘", detail: "按住表盘，轻点“编辑”，轻扫到“复杂功能”。")
                step("3", title: "选择奇瑞车控", detail: "轻点一个支持的位置，选择“奇瑞车控”，按下数码表冠保存。")
            }
            Section("在 iPhone 上添加") {
                Text("也可以打开系统 Watch App，在“我的手表”中选择当前表盘，在复杂功能位置选择“奇瑞车控”。")
                Text("本 App 提供组件内容；实际放在哪个表盘、哪个位置，需要在系统表盘编辑中选择。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("更新与使用") {
                Text("组件跟随手机当前车辆。轻点组件进入手表 App，查看详情或确认控车；表盘上不会直接执行控车。")
                Text("显示的是最近同步的云端快照。后台更新由系统调度，续航和门锁不能作为实时状态，请留意上报时间。")
                Text("找不到组件时，请先确认手表 App 已安装并至少打开过一次，再尝试编辑支持的位置。")
                Link("Apple 官方添加说明", destination: URL(string: "https://support.apple.com/zh-hans/guide/watch/apd8d0b9c582/27/watchos/27")!)
            }
        }.navigationTitle("表盘组件")
    }
    private func step(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.caption.weight(.semibold)).frame(width: 24, height: 24)
                .background(Color.accentColor.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
}
