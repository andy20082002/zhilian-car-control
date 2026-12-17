import CheryVehicleSDK
import SwiftUI

enum HomeTopOrder: String, Codable, CaseIterable, Identifiable {
    case telemetryFirst
    case carFirst

    var id: String { rawValue }

    var title: String {
        switch self {
        case .telemetryFirst: return "车况条在上 · 展台在下"
        case .carFirst: return "展台在上 · 车况条在下"
        }
    }

    var shortTitle: String {
        switch self {
        case .telemetryFirst: return "车况在上"
        case .carFirst: return "车辆在上"
        }
    }
}

struct TelemetrySlotConfig: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var unit: String
    var fieldKey: String
    var showProgress: Bool = false

    var isRawField: Bool { fieldKey.hasPrefix("raw:") }
    var rawFieldName: String {
        isRawField ? String(fieldKey.dropFirst(4)) : ""
    }
}

struct StageBadgeConfig: Identifiable, Codable, Equatable {
    var id: String // "frontLeft", "frontRight", "backLeft", "backRight"
    var enabled: Bool = true
    var title: String = ""
    var unit: String = ""
    var fieldKey: String

    var positionName: String {
        switch id {
        case "frontLeft": return "左前角标"
        case "frontRight": return "右前角标"
        case "backLeft": return "左后角标"
        case "backRight": return "右后角标"
        default: return id
        }
    }

    var isDefaultTyre: Bool { fieldKey == "tyre:\(id)" }
    var isRawField: Bool { fieldKey.hasPrefix("raw:") }
    var rawFieldName: String { isRawField ? String(fieldKey.dropFirst(4)) : "" }
}

struct HomeTopLayoutConfig: Codable, Equatable {
    var order: HomeTopOrder = .telemetryFirst
    var slots: [TelemetrySlotConfig] = HomeTopLayoutConfig.defaultSlots
    var stageBadges: [StageBadgeConfig] = HomeTopLayoutConfig.defaultStageBadges

    static let defaultSlots: [TelemetrySlotConfig] = [
        TelemetrySlotConfig(title: "", unit: "%", fieldKey: "auto_energy", showProgress: true),
        TelemetrySlotConfig(title: "", unit: "km", fieldKey: "auto_range", showProgress: false),
        TelemetrySlotConfig(title: "里程", unit: "km", fieldKey: "odometer", showProgress: false),
        TelemetrySlotConfig(title: "车辆状态", unit: "", fieldKey: "lock", showProgress: false),
    ]

    static let defaultStageBadges: [StageBadgeConfig] = [
        StageBadgeConfig(id: "frontLeft", enabled: true, title: "", unit: "", fieldKey: "tyre:frontLeft"),
        StageBadgeConfig(id: "frontRight", enabled: true, title: "", unit: "", fieldKey: "tyre:frontRight"),
        StageBadgeConfig(id: "backLeft", enabled: true, title: "", unit: "", fieldKey: "tyre:backLeft"),
        StageBadgeConfig(id: "backRight", enabled: true, title: "", unit: "", fieldKey: "tyre:backRight"),
    ]

    static let `default` = HomeTopLayoutConfig()

    init(
        order: HomeTopOrder = .telemetryFirst,
        slots: [TelemetrySlotConfig] = HomeTopLayoutConfig.defaultSlots,
        stageBadges: [StageBadgeConfig] = HomeTopLayoutConfig.defaultStageBadges
    ) {
        self.order = order
        self.slots = slots
        self.stageBadges = stageBadges
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        order = (try? c.decode(HomeTopOrder.self, forKey: .order)) ?? .telemetryFirst
        slots = (try? c.decode([TelemetrySlotConfig].self, forKey: .slots)) ?? Self.defaultSlots
        let badges = (try? c.decode([StageBadgeConfig].self, forKey: .stageBadges)) ?? Self.defaultStageBadges
        stageBadges = badges.count == 4 ? badges : Self.defaultStageBadges
    }
}

@MainActor
final class HomeTopLayoutStore: ObservableObject {
    static let shared = HomeTopLayoutStore()
    private static let storageKey = "chery.homeTopLayout.v1"

    @Published var config: HomeTopLayoutConfig {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(HomeTopLayoutConfig.self, from: data),
           (2...4).contains(decoded.slots.count) {
            self.config = decoded
        } else {
            self.config = .default
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    func reset() {
        config = .default
    }
}

struct TelemetryFieldPreset: Identifiable {
    let key: String
    let name: String
    let defaultTitle: String
    let defaultUnit: String
    let defaultProgress: Bool

    var id: String { key }

    static let all: [TelemetryFieldPreset] = [
        .init(key: "auto_energy", name: "自动油量/电量（按车型适配）", defaultTitle: "", defaultUnit: "%", defaultProgress: true),
        .init(key: "auto_range", name: "自动续航（按车型适配）", defaultTitle: "", defaultUnit: "km", defaultProgress: false),
        .init(key: "fuel", name: "燃油油量", defaultTitle: "油量", defaultUnit: "%", defaultProgress: true),
        .init(key: "battery", name: "动力电池电量", defaultTitle: "电量", defaultUnit: "%", defaultProgress: true),
        .init(key: "range", name: "剩余续航 (mileageSurplus)", defaultTitle: "续航", defaultUnit: "km", defaultProgress: false),
        .init(key: "electric_range", name: "纯电续航", defaultTitle: "纯电", defaultUnit: "km", defaultProgress: false),
        .init(key: "cltc_range", name: "CLTC 纯电续航", defaultTitle: "CLTC", defaultUnit: "km", defaultProgress: false),
        .init(key: "wltc_range", name: "WLTC 纯电续航", defaultTitle: "WLTC", defaultUnit: "km", defaultProgress: false),
        .init(key: "odometer", name: "总里程", defaultTitle: "里程", defaultUnit: "km", defaultProgress: false),
        .init(key: "average_fuel", name: "平均油耗", defaultTitle: "油耗", defaultUnit: "L", defaultProgress: false),
        .init(key: "lock", name: "门锁状态", defaultTitle: "车辆状态", defaultUnit: "", defaultProgress: false),
        .init(key: "air", name: "空调状态", defaultTitle: "空调", defaultUnit: "", defaultProgress: false),
        .init(key: "engine", name: "发动机状态", defaultTitle: "发动机", defaultUnit: "", defaultProgress: false),
        .init(key: "windows", name: "车窗状态", defaultTitle: "车窗", defaultUnit: "", defaultProgress: false),
    ]

    static func displayName(for fieldKey: String) -> String {
        if fieldKey.hasPrefix("tyre:") {
            let map = ["frontLeft": "左前胎压", "frontRight": "右前胎压", "backLeft": "左后胎压", "backRight": "右后胎压"]
            let pos = String(fieldKey.dropFirst(5))
            return "默认 · " + (map[pos] ?? pos) + "（自动兼容低压报警）"
        }
        if fieldKey.hasPrefix("raw:") {
            return "原始字段 · " + String(fieldKey.dropFirst(4))
        }
        return all.first(where: { $0.key == fieldKey })?.name ?? fieldKey
    }
}

struct ResolvedTelemetrySlot {
    let value: String
    let bottomLabel: String
    let progressPercent: Double?
    let statusDotColor: Color?
    let valueColor: Color
    let accessibilityLabel: String
    let accessibilityValue: String
}

enum TelemetryFieldResolver {
    static func resolve(
        slot: TelemetrySlotConfig,
        car: Vehicle,
        snapshot: VehicleSnapshot,
        theme: StudioTheme
    ) -> ResolvedTelemetrySlot {
        let customTitle = slot.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let customUnit = slot.unit.trimmingCharacters(in: .whitespacesAndNewlines)

        func combine(_ baseTitle: String) -> String {
            let t = customTitle.isEmpty ? baseTitle : customTitle
            if customUnit.isEmpty { return t }
            if t.isEmpty { return customUnit }
            return "\(t) \(customUnit)"
        }

        let value: String
        let autoTitle: String
        var dotColor: Color? = nil
        var valueColor: Color = theme.primaryText

        if slot.isRawField {
            let rawKey = slot.rawFieldName
            value = snapshot.rawFields[rawKey] ?? "—"
            autoTitle = rawKey
        } else {
            switch slot.fieldKey {
            case "auto_energy":
                value = car.isPureElectric ? snapshot.batteryPercent : snapshot.fuelPercent
                autoTitle = car.isPureElectric ? "电量" : "油量"
            case "auto_range":
                value = car.isPureElectric ? snapshot.effectiveElectricRangeKm : snapshot.rangeKm
                autoTitle = car.isPureElectric ? "纯电" : "续航"
            case "fuel":
                value = snapshot.fuelPercent
                autoTitle = "油量"
            case "battery":
                value = snapshot.batteryPercent
                autoTitle = "电量"
            case "range":
                value = snapshot.rangeKm
                autoTitle = "续航"
            case "electric_range":
                value = snapshot.effectiveElectricRangeKm
                autoTitle = "纯电"
            case "cltc_range":
                value = snapshot.electricRangeCltcKm
                autoTitle = "CLTC"
            case "wltc_range":
                value = snapshot.electricRangeWltcKm
                autoTitle = "WLTC"
            case "odometer":
                value = snapshot.odometerKm
                autoTitle = "里程"
            case "average_fuel":
                value = snapshot.averageFuelConsumption
                autoTitle = "油耗"
            case "lock":
                if let locked = snapshot.isLocked {
                    value = locked ? "已锁车" : "未锁车"
                    dotColor = locked ? theme.statusReady : theme.statusWarn
                    valueColor = dotColor!
                } else {
                    value = "未知"
                    dotColor = theme.tertiaryText
                    valueColor = theme.tertiaryText
                }
                autoTitle = "车辆状态"
            case "air":
                if let on = snapshot.isAirOn {
                    value = on ? "已开启" : "已关闭"
                    dotColor = on ? theme.accent : theme.tertiaryText
                    valueColor = on ? theme.accent : theme.primaryText
                } else {
                    value = "未知"
                    dotColor = theme.tertiaryText
                    valueColor = theme.tertiaryText
                }
                autoTitle = "空调"
            case "engine":
                if let on = snapshot.isEngineRunning {
                    value = on ? "运行中" : "已熄火"
                    dotColor = on ? theme.statusWarn : theme.tertiaryText
                    valueColor = on ? theme.statusWarn : theme.primaryText
                } else {
                    value = "未知"
                    dotColor = theme.tertiaryText
                    valueColor = theme.tertiaryText
                }
                autoTitle = "发动机"
            case "windows":
                value = snapshot.windowState ?? "未知"
                autoTitle = "车窗"
            default:
                value = snapshot.rawFields[slot.fieldKey] ?? "—"
                autoTitle = slot.fieldKey
            }
        }

        let bottomLabel = combine(autoTitle)
        let progress: Double? = slot.showProgress ? (Double(value).map { min(100, max(0, $0)) }) : nil
        let a11yLabel = customTitle.isEmpty ? autoTitle : customTitle
        let a11yValue = value == "—" ? "未知" : (customUnit.isEmpty ? value : "\(value)\(customUnit)")

        return ResolvedTelemetrySlot(
            value: value,
            bottomLabel: bottomLabel,
            progressPercent: progress,
            statusDotColor: dotColor,
            valueColor: valueColor,
            accessibilityLabel: a11yLabel,
            accessibilityValue: a11yValue
        )
    }
}

struct ResolvedStageBadge {
    let valueText: String
    let unitText: String
    let subtitleText: String
    let dotColor: Color
    let isWarning: Bool
}

enum StageBadgeResolver {
    private static let lowCallKeys: [String: String] = [
        "frontLeft": "lFrontTyreLowCall",
        "frontRight": "rFrontTyreLowCall",
        "backLeft": "lBackTyreLowCall",
        "backRight": "rBackTyreLowCall",
    ]
    private static let wheelTitles: [String: String] = [
        "frontLeft": "左前",
        "frontRight": "右前",
        "backLeft": "左后",
        "backRight": "右后",
    ]

    static func resolve(
        badge: StageBadgeConfig,
        car: Vehicle,
        snapshot: VehicleSnapshot,
        tyreUnit: TyrePressureUnit,
        showTyreTemperature: Bool = true,
        theme: StudioTheme
    ) -> ResolvedStageBadge {
        if badge.fieldKey.hasPrefix("tyre:") {
            let pos = String(badge.fieldKey.dropFirst(5))
            let wheelName = badge.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (wheelTitles[pos] ?? pos)
                : badge.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let tyre = snapshot.tyres.first(where: { $0.id == pos })

            if let tyre, let kpa = tyre.pressureKPa {
                let isLow = kpa < 200 || tyre.warning == true
                return ResolvedStageBadge(
                    valueText: tyre.pressureText(unit: tyreUnit),
                    unitText: tyreUnit.rawValue,
                    subtitleText: showTyreTemperature ? "\(wheelName) · \(tyre.temperatureText)" : wheelName,
                    dotColor: isLow ? theme.statusWarn : theme.statusReady,
                    isWarning: isLow
                )
            }

            let rawLowCall = lowCallKeys[pos].flatMap { snapshot.rawFields[$0] }
            if let warning = tyre?.warning {
                return ResolvedStageBadge(
                    valueText: warning ? "低压报警" : "正常",
                    unitText: "",
                    subtitleText: "\(wheelName)胎压",
                    dotColor: warning ? theme.statusWarn : theme.statusReady,
                    isWarning: warning
                )
            }
            if rawLowCall == "0" || rawLowCall == "1" {
                let isLow = rawLowCall == "1"
                return ResolvedStageBadge(
                    valueText: isLow ? "低压报警" : "正常",
                    unitText: "",
                    subtitleText: "\(wheelName)胎压",
                    dotColor: isLow ? theme.statusWarn : theme.statusReady,
                    isWarning: isLow
                )
            }

            return ResolvedStageBadge(
                valueText: "—",
                unitText: tyreUnit.rawValue,
                subtitleText: showTyreTemperature ? "\(wheelName) · — ℃" : wheelName,
                dotColor: theme.tertiaryText,
                isWarning: false
            )
        }

        let slot = TelemetrySlotConfig(
            title: badge.title,
            unit: "",
            fieldKey: badge.fieldKey,
            showProgress: false
        )
        let resolved = TelemetryFieldResolver.resolve(slot: slot, car: car, snapshot: snapshot, theme: theme)
        let unitText = badge.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasValue = resolved.value != "—" && resolved.value != "未知"
        let dot = resolved.statusDotColor ?? (hasValue ? theme.statusReady : theme.tertiaryText)
        return ResolvedStageBadge(
            valueText: resolved.value,
            unitText: hasValue ? unitText : "",
            subtitleText: resolved.bottomLabel,
            dotColor: dot,
            isWarning: resolved.statusDotColor == theme.statusWarn
        )
    }
}

// MARK: - Settings View

struct HomeTopLayoutSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = HomeTopLayoutStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var editingIndex: Int?
    @State private var editingBadgeIndex: Int?
    @State private var showingResetConfirm = false

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        ZStack {
            theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Live Preview
                    if let car = model.selected {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("实时预览")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)
                            TelemetryPillBar(
                                car: car,
                                snapshot: model.snapshot,
                                theme: theme,
                                slots: store.config.slots
                            )
                        }
                    }

                    // Section 1: Top 2 Component Order
                    VStack(alignment: .leading, spacing: 10) {
                        Text("首页顶部组件上下顺序")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 4)

                        VStack(spacing: 8) {
                            ForEach(HomeTopOrder.allCases) { option in
                                let selected = store.config.order == option
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        store.config.order = option
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: option == .telemetryFirst ? "rectangle.topthird.inset.filled" : "car.side.fill")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(selected ? theme.accent : theme.secondaryText)
                                            .frame(width: 26)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(option.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(theme.primaryText)
                                            Text(option == .telemetryFirst ? "默认布局：先看关键数据，再看爱车展台" : "视觉优先：大号车模居中置顶，车况条紧随其下")
                                                .font(.caption2)
                                                .foregroundStyle(theme.secondaryText)
                                        }
                                        Spacer()
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected ? theme.accent : theme.tertiaryText)
                                    }
                                    .padding(14)
                                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 16))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16)
                                            .stroke(selected ? theme.accent.opacity(0.6) : theme.divider, lineWidth: selected ? 1.5 : 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Section 2: Telemetry Bar Slots (2-4)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("车况数据条栏位（\(store.config.slots.count)/4）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                            Spacer()
                            if store.config.slots.count < 4 {
                                Button {
                                    store.config.slots.append(
                                        TelemetrySlotConfig(title: "油耗", unit: "L", fieldKey: "average_fuel", showProgress: false)
                                    )
                                    editingIndex = store.config.slots.count - 1
                                } label: {
                                    Label("添加栏位", systemImage: "plus.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accent)
                                }
                            }
                        }
                        .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(store.config.slots.enumerated()), id: \.element.id) { idx, slot in
                                slotRow(idx: idx, slot: slot, theme: theme)
                                if idx < store.config.slots.count - 1 {
                                    Divider().overlay(theme.divider).padding(.leading, 48)
                                }
                            }
                        }
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))

                        Text("提示：点击任意栏位可修改标题、单位，或绑定当前车辆返回的任意原始 JSON 字段（例如 QQ / 混动车型的专属电量或续航字段）。长按首页车况条也可快速打开此页。")
                            .font(.caption2)
                            .foregroundStyle(theme.tertiaryText)
                            .padding(.horizontal, 4)
                    }

                    // Section 3: 4-Corner Car Stage Badges
                    VStack(alignment: .leading, spacing: 10) {
                        Text("车模四角标签（可自定义绑定车况字段）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(store.config.stageBadges.enumerated()), id: \.element.id) { idx, badge in
                                stageBadgeRow(idx: idx, badge: badge, theme: theme)
                                if idx < store.config.stageBadges.count - 1 {
                                    Divider().overlay(theme.divider).padding(.leading, 48)
                                }
                            }
                        }
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))

                        Text("默认显示四轮胎压（无胎压数值但有低压报警字段时自动显示「正常 / 低压报警」）。也可点击任意角标绑定电池温度、总电压、CLTC 续航等任意原始车况字段，或单独关闭隐藏。")
                            .font(.caption2)
                            .foregroundStyle(theme.tertiaryText)
                            .padding(.horizontal, 4)
                    }

                    Button(role: .destructive) {
                        showingResetConfirm = true
                    } label: {
                        Text("恢复默认首页顶部布局")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.divider, lineWidth: 1))
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
        .navigationTitle("首页顶部自定义")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: Binding(
            get: { editingIndex != nil },
            set: { if !$0 { editingIndex = nil } }
        )) {
            if let idx = editingIndex, store.config.slots.indices.contains(idx) {
                TelemetrySlotEditorSheet(
                    slot: $store.config.slots[idx],
                    rawFields: model.snapshot.rawFields
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { editingBadgeIndex != nil },
            set: { if !$0 { editingBadgeIndex = nil } }
        )) {
            if let idx = editingBadgeIndex, store.config.stageBadges.indices.contains(idx) {
                StageBadgeEditorSheet(
                    badge: $store.config.stageBadges[idx],
                    rawFields: model.snapshot.rawFields
                )
            }
        }
        .confirmationDialog("恢复默认布局？", isPresented: $showingResetConfirm, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { store.reset() }
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func slotRow(idx: Int, slot: TelemetrySlotConfig, theme: StudioTheme) -> some View {
        let titleDisplay = slot.title.isEmpty ? "自动标题" : slot.title
        let unitDisplay = slot.unit.isEmpty ? "" : " · \(slot.unit)"
        HStack(spacing: 10) {
            Button {
                editingIndex = idx
            } label: {
                HStack(spacing: 10) {
                    Text("\(idx + 1)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.accent)
                        .frame(width: 24, height: 24)
                        .background(theme.accent.opacity(0.14), in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(titleDisplay)\(unitDisplay)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primaryText)
                        Text(TelemetryFieldPreset.displayName(for: slot.fieldKey))
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button {
                    guard idx > 0 else { return }
                    withAnimation { store.config.slots.swapAt(idx, idx - 1) }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(idx > 0 ? theme.secondaryText : theme.tertiaryText.opacity(0.35))
                        .frame(width: 28, height: 28)
                        .background(theme.tileSurface, in: Circle())
                }
                .disabled(idx == 0)

                Button {
                    guard idx < store.config.slots.count - 1 else { return }
                    withAnimation { store.config.slots.swapAt(idx, idx + 1) }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(idx < store.config.slots.count - 1 ? theme.secondaryText : theme.tertiaryText.opacity(0.35))
                        .frame(width: 28, height: 28)
                        .background(theme.tileSurface, in: Circle())
                }
                .disabled(idx == store.config.slots.count - 1)

                if store.config.slots.count > 2 {
                    Button {
                        withAnimation { _ = store.config.slots.remove(at: idx) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(width: 28, height: 28)
                            .background(Color.red.opacity(0.12), in: Circle())
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func stageBadgeRow(idx: Int, badge: StageBadgeConfig, theme: StudioTheme) -> some View {
        HStack(spacing: 10) {
            Button {
                editingBadgeIndex = idx
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: badge.isDefaultTyre ? "gauge.with.dots.needle.33percent" : "tag.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(badge.enabled ? theme.accent : theme.tertiaryText)
                        .frame(width: 24, height: 24)
                        .background((badge.enabled ? theme.accent : theme.tertiaryText).opacity(0.14), in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        let titleDisplay = badge.title.isEmpty ? badge.positionName : "\(badge.positionName) · \(badge.title)"
                        let unitDisplay = badge.unit.isEmpty ? "" : " (\(badge.unit))"
                        Text("\(titleDisplay)\(unitDisplay)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(badge.enabled ? theme.primaryText : theme.tertiaryText)
                        Text(TelemetryFieldPreset.displayName(for: badge.fieldKey))
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { store.config.stageBadges[idx].enabled },
                set: { store.config.stageBadges[idx].enabled = $0 }
            ))
            .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct StageBadgeEditorSheet: View {
    @Binding var badge: StageBadgeConfig
    let rawFields: [String: String]
    @Environment(\.dismiss) private var dismiss
    @State private var manualRawKey = ""
    @State private var rawSearch = ""

    private var filteredRawKeys: [(key: String, value: String)] {
        let sorted = rawFields.map { (key: $0.key, value: $0.value) }.sorted { $0.key < $1.key }
        let q = rawSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.key.lowercased().contains(q) || $0.value.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("角标设置") {
                    Toggle("在车模上显示此角标", isOn: $badge.enabled)
                    TextField("自定义标题（留空用默认名）", text: $badge.title)
                    TextField("单位（如 ℃、V、km、%，可留空）", text: $badge.unit)
                }

                Section("快捷恢复") {
                    Button {
                        badge.fieldKey = "tyre:\(badge.id)"
                        badge.title = ""
                        badge.unit = ""
                    } label: {
                        HStack {
                            Text("默认胎压（自动兼容低压报警）")
                                .foregroundStyle(.primary)
                            Spacer()
                            if badge.isDefaultTyre {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }

                Section("常用标准字段") {
                    ForEach(TelemetryFieldPreset.all) { preset in
                        Button {
                            badge.fieldKey = preset.key
                            badge.title = preset.defaultTitle
                            badge.unit = preset.defaultUnit
                        } label: {
                            HStack {
                                Text(preset.name).foregroundStyle(.primary)
                                Spacer()
                                if badge.fieldKey == preset.key {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        TextField("手动输入原始字段名（如 totalVoltage）", text: $manualRawKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("绑定") {
                            let k = manualRawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !k.isEmpty else { return }
                            badge.fieldKey = "raw:\(k)"
                            if badge.title.isEmpty { badge.title = k }
                        }
                        .disabled(manualRawKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !rawFields.isEmpty {
                        TextField("搜索当前车辆最新上报的原始字段…", text: $rawSearch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        ForEach(filteredRawKeys, id: \.key) { item in
                            Button {
                                badge.fieldKey = "raw:\(item.key)"
                                if badge.title.isEmpty { badge.title = item.key }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.key)
                                            .font(.system(.subheadline, design: .monospaced))
                                            .foregroundStyle(.primary)
                                        Text("当前值：\(item.value)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if badge.fieldKey == "raw:\(item.key)" {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    } else {
                        Text("刷新一次实车车况后，这里会自动列出服务端返回的所有原始字段供直接点选。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("绑定当前车辆最新原始 JSON 字段")
                }
            }
            .navigationTitle("编辑\(badge.positionName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                if badge.isRawField {
                    manualRawKey = badge.rawFieldName
                }
            }
        }
    }
}

private struct TelemetrySlotEditorSheet: View {
    @Binding var slot: TelemetrySlotConfig
    let rawFields: [String: String]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var manualRawKey = ""
    @State private var rawSearch = ""

    private var filteredRawKeys: [(key: String, value: String)] {
        let sorted = rawFields.map { (key: $0.key, value: $0.value) }.sorted { $0.key < $1.key }
        let q = rawSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.key.lowercased().contains(q) || $0.value.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("显示设置") {
                    TextField("自定义标题（留空使用字段默认名）", text: $slot.title)
                    TextField("单位（如 %、km、V、℃，可留空）", text: $slot.unit)
                    Toggle("数值下方显示百分比进度条", isOn: $slot.showProgress)
                }

                Section("常用标准字段") {
                    ForEach(TelemetryFieldPreset.all) { preset in
                        Button {
                            slot.fieldKey = preset.key
                            slot.title = preset.defaultTitle
                            slot.unit = preset.defaultUnit
                            slot.showProgress = preset.defaultProgress
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .foregroundStyle(.primary)
                                    if !preset.defaultUnit.isEmpty {
                                        Text("默认单位：\(preset.defaultUnit)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if slot.fieldKey == preset.key {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        TextField("手动输入原始字段名（如 soc）", text: $manualRawKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("绑定") {
                            let k = manualRawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !k.isEmpty else { return }
                            slot.fieldKey = "raw:\(k)"
                            if slot.title.isEmpty { slot.title = k }
                        }
                        .disabled(manualRawKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !rawFields.isEmpty {
                        TextField("搜索当前车辆上报的原始字段…", text: $rawSearch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        ForEach(filteredRawKeys, id: \.key) { item in
                            Button {
                                slot.fieldKey = "raw:\(item.key)"
                                if slot.title.isEmpty { slot.title = item.key }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.key)
                                            .font(.system(.subheadline, design: .monospaced))
                                            .foregroundStyle(.primary)
                                        Text("当前值：\(item.value)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if slot.fieldKey == "raw:\(item.key)" {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    } else {
                        Text("刷新一次实车车况后，这里会自动列出服务端返回的所有原始字段供直接点选。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("绑定车辆原始 JSON 字段")
                }
            }
            .navigationTitle("编辑车况栏位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                if slot.isRawField {
                    manualRawKey = slot.rawFieldName
                }
            }
        }
    }
}
