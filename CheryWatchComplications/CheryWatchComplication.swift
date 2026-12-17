import SwiftUI
import WidgetKit

struct CarEntry: TimelineEntry {
    var date: Date
    var state: WatchVehicleState?
}
struct CarProvider: TimelineProvider {
    func placeholder(in context: Context) -> CarEntry { CarEntry(date: Date(), state: nil) }
    func getSnapshot(in context: Context, completion: @escaping (CarEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CarEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(1800))))
    }
    private func entry() -> CarEntry {
        let data = UserDefaults(suiteName: "group.cn.local.CheryControl.watch")?.data(forKey: "watch.state")
        return CarEntry(date: Date(), state: data.flatMap { try? JSONDecoder().decode(WatchVehicleState.self, from: $0) })
    }
}
struct CarComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: CarEntry
    private var range: String {
        guard let dashboard = entry.state?.dashboard else { return "—" }
        return dashboard.pureElectric ? dashboard.electricRange : dashboard.range
    }
    private var locked: String { entry.state?.dashboard?.locked.map { $0 ? "已锁车" : "未锁车" } ?? "门锁未知" }
    var body: some View {
        Group {
            if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Label(entry.state?.name ?? "奇瑞车控", systemImage: "car.side.fill").lineLimit(1)
                        Spacer(minLength: 2)
                        Image(systemName: entry.state?.dashboard?.locked == true ? "lock.fill" : entry.state?.dashboard?.locked == false ? "lock.open" : "questionmark")
                            .accessibilityLabel(locked)
                    }.font(.caption)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(range).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                        Text("km · 缓存续航").font(.caption2)
                    }
                    Text(entry.state.map { "上报 " + $0.reportTime } ?? "打开 App 连接车辆").font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                }
            } else if family == .accessoryInline {
                Label(entry.state == nil ? "奇瑞车控" : range + "km · 缓存", systemImage: "car.side.fill")
            } else {
                VStack(spacing: 0) {
                    Image(systemName: "car.side.fill").font(.caption)
                    Text(range).font(.system(.body, design: .rounded).weight(.semibold)).minimumScaleFactor(0.5).lineLimit(1)
                }.widgetLabel("缓存续航 km")
            }
        }.containerBackground(.fill.tertiary, for: .widget)
    }
}
@main struct CheryWatchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CheryWatchVehicle", provider: CarProvider()) { CarComplicationView(entry: $0) }
            .configurationDisplayName("奇瑞车控").description("抬腕查看缓存续航，轻点进入手表 App。")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
