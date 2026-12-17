import AppIntents
import SwiftUI
import WidgetKit

struct VehicleWidgetEntry: TimelineEntry {
    let date: Date
    let cache: WidgetCache
    let vehicle: WidgetVehicleRecord?
    var standalone = false
    var buttons: [WidgetCommand] = [.lock, .windowClose, .airOn, .findCar]
    var buttonLayout = ""
    var sticker: WidgetSticker = .none
    var stickerCode = ""
}
struct VehicleWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> VehicleWidgetEntry {
        VehicleWidgetEntry(date: .now, cache: WidgetCache(), vehicle: nil)
    }
    func snapshot(for configuration: ConfigureVehicleWidget, in context: Context) async -> VehicleWidgetEntry { entry(configuration) }
    func timeline(for configuration: ConfigureVehicleWidget, in context: Context) async -> Timeline<VehicleWidgetEntry> {
        Timeline(entries: [entry(configuration)], policy: .after(Date().addingTimeInterval(900)))
    }
    private func entry(_ configuration: ConfigureVehicleWidget) -> VehicleWidgetEntry {
        let cache = WidgetStore().load()
        // No implicit first-vehicle fallback. Each widget is bound to its configured VIN.
        let vehicle = cache.vehicle(id: configuration.vehicle?.id)
        return VehicleWidgetEntry(date: .now, cache: cache, vehicle: vehicle, buttons: configuration.buttons, buttonLayout: configuration.buttonLayout, sticker: configuration.sticker, stickerCode: configuration.stickerCode)
    }
}
struct VehicleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: VehicleWidgetEntry
    private let mint = Color(red: 0.62, green: 0.94, blue: 0.71)
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var selected: [WidgetCommand] {
        WidgetLayoutPolicy.commands(selection: entry.buttons.map(\.rawValue), code: entry.buttonLayout, allowed: Set(WidgetCommand.allCases.map(\.rawValue))).compactMap(WidgetCommand.init(rawValue:))
    }
    private var shown: [WidgetCommand] { Array(selected.prefix(WidgetLayoutPolicy.capacity(small: small, large: large))) }
    private var hasSticker: Bool { entry.sticker != .none }
    private var stickerOnSide: Bool { !small && !large && hasSticker && !shown.isEmpty && shown.count <= 4 }
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: small ? 5 : 7) {
                if let car = entry.vehicle {
                    HStack(spacing: 5) {
                        Image(systemName: "car.side.fill").foregroundStyle(mint)
                        Text(car.name).font(.caption.bold()).lineLimit(1).privacySensitive()
                        Spacer(minLength: 0)
                        if hasSticker && !large && !stickerOnSide && shown.count > 2 {
                            stickerView.frame(width: small ? 28 : 48, height: 22)
                        }
                    }
                    if !entry.standalone {
                        Text("\(car.range) km · 油量 \(car.fuel)% · \(car.locked.map { $0 ? "已锁" : "未锁" } ?? "未知")")
                            .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).privacySensitive()
                    } else if !small || shown.count <= 2 {
                        Text("VIN 尾号 \(car.shortVIN)").font(.system(size: 10)).foregroundStyle(.secondary).privacySensitive()
                    }
                    if large || shown.isEmpty || (small && shown.count <= 2) {
                        if hasSticker {
                            stickerView.frame(maxWidth: .infinity, maxHeight: .infinity)
                                .layoutPriority(-1)
                        } else { Spacer(minLength: 0) }
                    }
                    if stickerOnSide {
                        HStack(spacing: 10) {
                            stickerView.frame(width: min(110, geometry.size.width * 0.34), height: max(30, geometry.size.height - 44))
                            buttonGrid(car, commands: shown, columns: min(2, max(1, shown.count)))
                        }.frame(maxHeight: .infinity)
                    } else if !shown.isEmpty {
                        buttonGrid(car, commands: shown, columns: WidgetLayoutPolicy.columns(count: shown.count, small: small))
                            .frame(maxHeight: large ? nil : .infinity)
                    } else if !hasSticker {
                        Text("长按组件 → 编辑小组件，自选按钮和顺序")
                            .font(.caption2).foregroundStyle(.secondary).frame(maxHeight: .infinity)
                    }
                    if selected.count > shown.count {
                        Text("另有 \(selected.count - shown.count) 项未显示，请减少按钮或换大号组件")
                            .font(.system(size: 9)).foregroundStyle(.orange).lineLimit(2)
                    } else if !small && !entry.standalone {
                        Text(car.message.isEmpty ? "上报 \(car.reportTime)" : car.message)
                            .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if entry.sticker == .custom && WidgetStickerCode.imageData(entry.stickerCode) == nil {
                        Text("贴纸码无效，请在 App 中重新导入 PNG")
                            .font(.system(size: 9)).foregroundStyle(.orange).lineLimit(1)
                    }
                } else {
                    Label("奇瑞车控", systemImage: "car.side.fill").font(.headline).foregroundStyle(mint)
                    Spacer()
                    Text(entry.standalone ? "长按组件 → 编辑小组件，填写完整的 17 位 VIN" : entry.cache.loggedIn ? "长按组件 → 编辑小组件，选择车辆" : entry.cache.message)
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }.foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .containerBackground(Color(red: 0.055, green: 0.07, blue: 0.075), for: .widget)
    }
    private func buttonGrid(_ car: WidgetVehicleRecord, commands: [WidgetCommand], columns: Int) -> some View {
        // Eager rows give all button counts a deterministic, non-scrolling layout.
        VStack(spacing: 5) {
            ForEach(0..<((commands.count + columns - 1) / columns), id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(Array(commands.dropFirst(row * columns).prefix(columns)), id: \.rawValue) { command in
                        commandButton(command, car: car)
                    }
                }
            }
        }
    }
    @ViewBuilder private func commandButton(_ command: WidgetCommand, car: WidgetVehicleRecord) -> some View {
        Group {
            switch command {
            case .refresh:
                Button(intent: WidgetRefreshIntent(vehicleID: car.id)) { buttonLabel(command) }
            case .receipt:
                Button(intent: WidgetReceiptIntent(vehicleID: car.id)) { buttonLabel(command) }
            default:
                Button(intent: WidgetControlIntent(vehicleID: car.id, command: command)) { buttonLabel(command) }
                    .disabled(car.platform == "zhiyun" && [.tailgateOpen, .tailgateClose].contains(command))
            }
        }.buttonStyle(.plain).foregroundStyle(mint)
            .background(mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityLabel(command.title)
    }
    private func buttonLabel(_ command: WidgetCommand) -> some View {
        VStack(spacing: 3) {
            Image(systemName: command.icon).font(.system(size: large ? 17 : 14))
            Text(command.title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity).padding(.vertical, large ? 8 : 5)
    }
    @ViewBuilder private var stickerView: some View {
        switch entry.sticker {
        case .none: EmptyView()
        case .car, .suv:
            Image(systemName: entry.sticker == .suv ? "suv.side.fill" : "car.side.fill")
                .resizable().scaledToFit().foregroundStyle(mint.opacity(0.85)).padding(4).accessibilityLabel("车辆贴纸")
        case .custom:
            if let data = WidgetStickerCode.imageData(entry.stickerCode), let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("自定义车辆贴纸")
            }
        }
    }
}

struct CheryVehicleWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetStore.kind, intent: ConfigureVehicleWidget.self, provider: VehicleWidgetProvider()) { entry in
            VehicleWidgetView(entry: entry)
        }.configurationDisplayName("奇瑞车控 · 共享车况").description("直接在桌面控制爱车、刷新车况并查询回执。需登录和解锁设备。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct StandaloneVehicleWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> VehicleWidgetEntry {
        VehicleWidgetEntry(date: .now, cache: WidgetCache(), vehicle: nil, standalone: true)
    }
    func snapshot(for configuration: ConfigureStandaloneWidget, in context: Context) async -> VehicleWidgetEntry { entry(configuration) }
    func timeline(for configuration: ConfigureStandaloneWidget, in context: Context) async -> Timeline<VehicleWidgetEntry> {
        Timeline(entries: [entry(configuration)], policy: .never)
    }
    private func entry(_ configuration: ConfigureStandaloneWidget) -> VehicleWidgetEntry {
        VehicleWidgetEntry(date: .now, cache: WidgetCache(),
            vehicle: StandaloneWidgetConfiguration.vehicle(vin: configuration.vin, name: configuration.name, provider: configuration.service.rawValue), standalone: true, buttons: configuration.buttons, buttonLayout: configuration.buttonLayout, sticker: configuration.sticker, stickerCode: configuration.stickerCode)
    }
}
struct CheryStandaloneVehicleWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CheryStandaloneVehicleWidget", intent: ConfigureStandaloneWidget.self, provider: StandaloneVehicleWidgetProvider()) { entry in
            VehicleWidgetView(entry: entry)
        }.configurationDisplayName("奇瑞车控 · 独立控制")
            .description("无需应用组共享权限。填写完整 VIN，直接点组件控制车辆；不显示缓存车况。需保持 App 登录，操作可能要求设备验证。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
@main struct CheryWidgetBundle: WidgetBundle {
    var body: some Widget {
        CheryStandaloneVehicleWidget()
        CheryVehicleWidget()
    }
}
