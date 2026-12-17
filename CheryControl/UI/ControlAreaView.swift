import SwiftUI
import CheryVehicleSDK

struct ControlAreaView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    let car: Vehicle
    var onlyControlID: UUID? = nil

    @State private var searchText = ""
    @State private var selectedCategory: ControlCategory? = nil
    @State private var collapsedCategories: Set<ControlCategory> = []
    @State private var showingEditor = false
    @State private var selectedForConfig: ConfiguredControl?
    @State private var pendingControl: ConfiguredControl?
    @State private var pendingResolved: ConfiguredControl?
    @State private var confirmControl = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var allItems: [ConfiguredControl] {
        let common = VehicleAction.allCases
            .filter { ControlLibrary.allows("basic:" + $0.rawValue, vehicle: car) }
            .map { ConfiguredControl(title: $0.title, action: "basic:" + $0.rawValue) }

        let extras: [ConfiguredControl] = car.isZhiyun
            ? ["zhiyun:trunkUnlock", "zhiyun:electricTailgateOpen", "zhiyun:electricTailgateClose", "zhiyun:sunroofOpen", "zhiyun:sunroofVent", "zhiyun:sunroofClose"]
                .map { ConfiguredControl(title: ControlLibrary.title($0), action: $0) }
            : ControlLibrary.definitions(for: car)
                .map { ConfiguredControl(title: car.isSTSP && $0.0 == "air" ? "空调温度与开关" : $0.1.label, action: $0.0) }

        let tailored = extras.flatMap { item -> [ConfiguredControl] in
            guard ["sunroof", "tailgate"].contains(item.action) else { return [item] }
            let choices: [(String, String)] = item.action == "sunroof" ? [("1", "打开天窗"), ("0", "关闭天窗"), ("2", "天窗通风")] : [("1", "打开尾门"), ("0", "关闭尾门")]
            return choices.map { value, title in
                var params: [String: JSON] = ["controlType": .string(value)]
                if item.action == "sunroof" { params["skylightType"] = .string(car.sunroofType ?? "0") }
                return ConfiguredControl(title: title, action: item.action, parameters: params)
            }
        }
        let pages = car.isQQ ? [ConfiguredControl(title: "预约充电", action: ConfiguredControl.qqChargingPageAction)] : []

        return (common + tailored + pages).filter { model.permissions(for: car).allows($0.action, vehicle: car) }.filter { item in
            searchText.isEmpty ||
            item.title.localizedCaseInsensitiveContains(searchText) ||
            ControlCategory.category(for: item.action).title.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var visibleCategories: [ControlCategory] {
        if let selectedCategory { return [selectedCategory] }
        return ControlCategory.allCases
    }

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        ZStack(alignment: .top) {
            theme.background.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Category Filter Chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            categoryChip(title: "全部", isSelected: selectedCategory == nil, theme: theme) {
                                withAnimation(.snappy(duration: 0.2)) { selectedCategory = nil }
                            }
                            ForEach(ControlCategory.allCases) { category in
                                let count = allItems.filter { ControlCategory.category(for: $0.action) == category }.count
                                if count > 0 {
                                    categoryChip(title: category.title, isSelected: selectedCategory == category, theme: theme) {
                                        withAnimation(.snappy(duration: 0.2)) {
                                            selectedCategory = (selectedCategory == category) ? nil : category
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                    }

                    // Two-Level Grouped Sections
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(visibleCategories) { category in
                            let items = allItems.filter { ControlCategory.category(for: $0.action) == category }
                            if !items.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    // Level 1: Category Header (Tap to collapse/expand)
                                    Button {
                                        withAnimation(.snappy(duration: 0.22)) {
                                            if collapsedCategories.contains(category) {
                                                collapsedCategories.remove(category)
                                            } else {
                                                collapsedCategories.insert(category)
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: category.icon)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(theme.accent)
                                            Text(category.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(theme.primaryText)
                                            Text("\(items.count)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(theme.secondaryText)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(theme.pillSurface, in: Capsule())
                                            Spacer()
                                            Image(systemName: collapsedCategories.contains(category) ? "chevron.right" : "chevron.down")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(theme.tertiaryText)
                                        }
                                        .padding(.horizontal, 4)
                                    }

                                    // Level 2: Action Grid
                                    if !collapsedCategories.contains(category) {
                                        LazyVGrid(columns: gridColumns, spacing: 10) {
                                            ForEach(items) { item in
                                                if item.opensQQChargeSchedule {
                                                    NavigationLink {
                                                        QQChargingView(car: car)
                                                    } label: {
                                                        groupedActionCard(item: item, theme: theme)
                                                    }
                                                } else {
                                                    Button {
                                                        handleTap(item)
                                                    } label: {
                                                        groupedActionCard(item: item, theme: theme)
                                                    }
                                                    .disabled(model.isBusy || model.pendingTicket != nil)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(14)
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                                .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                                .shadow(color: theme.cardShadow, radius: 8, y: 3)
                            }
                        }

                        if allItems.isEmpty {
                            ContentUnavailableView("暂无匹配功能", systemImage: "magnifyingglass", description: Text("试试其他关键词。"))
                                .padding(.top, 40)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
                .padding(.top, 8)
            }
        }
        .navigationTitle("全部功能")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索车控功能")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink {
                    VehicleDataBrowser(car: car)
                } label: {
                    Image(systemName: "list.bullet.rectangle")
                }
                Button {
                    showingEditor = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            NavigationStack { ControlAreaEditor(car: car) }
        }
        .sheet(item: $selectedForConfig) { control in
            NavigationStack { ControlConfigurationView(car: car, control: control, save: nil) }
        }
        .confirmationDialog("执行「\(pendingResolved?.title ?? "操作")」？", isPresented: $confirmControl, titleVisibility: .visible) {
            Button("确认执行", role: .destructive) {
                guard let item = pendingControl, let expected = pendingResolved?.action else { return }
                Task { await model.performDIYControl(item, confirmedAction: expected, expectedVehicleID: car.controlID) }
            }
            Button("调整参数") { selectedForConfig = pendingControl }
            Button("取消", role: .cancel) {}
        } message: {
            Text("\(car.name) · VIN 尾号 \(car.shortVIN)\n" + (pendingResolved?.basicAction?.confirmHint(for: car) ?? "将按默认或已选参数执行。"))
        }
    }

    private func handleTap(_ item: ConfiguredControl) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if item.basicAction != nil {
            if model.confirmAllActions {
                pendingControl = item
                pendingResolved = ControlTileState(control: item, snapshot: model.snapshot).resolved
                confirmControl = true
            } else {
                Task { await model.performConfigured(item, expectedVehicleID: car.controlID) }
            }
        } else {
            selectedForConfig = item
        }
    }

    private func categoryChip(title: String, isSelected: Bool, theme: StudioTheme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? (theme.isDark ? .black : .white) : theme.secondaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? theme.accent : theme.pillSurface, in: Capsule())
                .overlay(Capsule().stroke(isSelected ? AnyShapeStyle(Color.clear) : AnyShapeStyle(theme.borderGradient), lineWidth: 1))
        }
    }

    private func groupedActionCard(item: ConfiguredControl, theme: StudioTheme) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(width: 24)
            Text(item.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.borderGradient, lineWidth: 0.8))
    }
}

private struct ControlAreaEditor: View {
    let car: Vehicle
    @Environment(\.dismiss) private var dismiss
    @State private var controls: [ConfiguredControl] = []
    @State private var error: String?
    @AppStorage private var autoFill: Bool
    @AppStorage private var freeRows: Int
    @AppStorage private var appearanceData: Data
    private var appearance: ControlAreaAppearance { .decode(appearanceData) }
    init(car: Vehicle) {
        self.car = car
        _autoFill = AppStorage(wrappedValue: true, "chery.controlArea.autoFill." + car.platform + "." + car.controlID)
        _freeRows = AppStorage(wrappedValue: 0, "chery.controlArea.freeRows." + car.platform + "." + car.controlID)
        _appearanceData = AppStorage(wrappedValue: Data(), "chery.controlArea.appearance." + car.platform + "." + car.controlID)
    }
    private let store = ControlAreaStore()
    var body: some View {
        List {
            Section {
                NavigationLink { ControlLibraryView(car: car) { item in controls.append(item); persist() } } label: { Label("添加功能", systemImage: "plus.circle.fill") }
                NavigationLink { DIYGuideView() } label: { Label("DIY 使用引导", systemImage: "questionmark.circle") }
            }
            Section("排布方式") {
                Toggle("自动补位", isOn: Binding(get: { autoFill }, set: { enabled in
                    if !enabled {
                        let pinned = ControlFreeLayout.initialized(controls)
                        do {
                            guard ControlFreeLayout.valid(pinned) else { throw VehicleShortcutError("保存的自由位置与当前尺寸冲突。请先点“按当前排布重设自由位置”。") }
                            try store.save(pinned, for: car)
                            controls = pinned
                            let plan = ControlFreeLayout.placements(dimensions: pinned.map { $0.layoutSize() }, positions: pinned.map(\.position))
                            freeRows = max(freeRows, (plan.map { $0.row + $0.height }.max() ?? 0) + 4)
                        } catch { self.error = ErrorFormatter.message(for: error); return }
                    }
                    autoFill = enabled
                }))
                Button("按当前排布重设自由位置") {
                    let plan = ControlTileLayout.finePlacements(dimensions: controls.map { $0.layoutSize() })
                    controls = controls.enumerated().map { index, item in
                        var item = item; item.position = .init(column: plan[index].column, row: plan[index].row); return item
                    }
                    persist()
                }
                if !autoFill {
                    Stepper("预留画布高度：\(freeRows) 格", value: $freeRows, in: 1...1000, step: 4)
                    Button("增加底部空白区域") { freeRows = min(1000, freeRows + 8) }
                    Text("长按卡片拖到空白位置，松手保存。碰到的卡片会局部让位，不相关卡片及空白区域保持不动。开启自动补位不会删除自由布局坐标。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("外观与密度") {
                DisclosureGroup("调整间距、圆角、字号与显示") {
                    appearanceSlider("卡片间距", path: \.spacing, range: 4...24)
                    appearanceSlider("卡片高度基准", path: \.rowHeight, range: 20...50)
                    appearanceSlider("卡片圆角", path: \.cornerRadius, range: 0...36)
                    appearanceSlider("内容边距", path: \.padding, range: 4...24)
                    appearanceSlider("按钮字号", path: \.fontSize, range: 12...24)
                    Toggle("显示图标", isOn: appearanceBinding(\.showIcons))
                    Toggle("显示操作说明", isOn: appearanceBinding(\.showHints))
                    Toggle("内容居中", isOn: appearanceBinding(\.centered))
                    Button("恢复默认外观") { appearanceData = Data() }
                }
            }
            Section("拖拽布局") {
                ControlLayoutCanvas(controls: $controls, autoFill: autoFill, minimumRows: freeRows, appearance: appearance, onCommit: persist)
                Text((autoFill ? "长按卡片中部拖动排序。" : "长按卡片拖到指定空白位置，松手固定。") + "拖角落手柄改变宽高：左侧卡片向右拉宽，右侧卡片向左拉宽；按细网格吸附。编辑不会发送车控指令。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("已添加 · 拖动排序，左滑删除") {
                ForEach(controls) { item in
                    NavigationLink {
                        ControlConfigurationView(car: car, control: item) { updated in
                            if let i = controls.firstIndex(where: { $0.id == updated.id }) { controls[i] = updated; persist() }
                        }
                    } label: {
                        HStack {
                            Label(item.title, systemImage: item.icon)
                            Spacer()
                            Text(item.sizeLabel).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.onMove { controls.move(fromOffsets: $0, toOffset: $1); persist() }
                    .onDelete { controls.remove(atOffsets: $0); persist() }
            }
            Section { Button("恢复默认功能") { store.reset(for: car); controls = store.load(for: car) } }
        }
        .navigationTitle("自定义功能区")
        .toolbar { ToolbarItem(placement: .topBarLeading) { EditButton() }; ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        .onAppear { if controls.isEmpty { controls = store.load(for: car) } }
        .alert("无法保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") {} } message: { Text(error ?? "") }
    }
    private func appearanceBinding<Value>(_ path: WritableKeyPath<ControlAreaAppearance, Value>) -> Binding<Value> {
        Binding(get: { appearance[keyPath: path] }, set: { value in
            var updated = appearance; updated[keyPath: path] = value
            if let data = try? JSONEncoder().encode(updated.clamped) { appearanceData = data }
        })
    }
    private func appearanceSlider(_ title: String, path: WritableKeyPath<ControlAreaAppearance, Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack { Text(title); Spacer(); Text("\(Int(appearance[keyPath: path])) pt").foregroundStyle(.secondary) }
            Slider(value: appearanceBinding(path), in: range, step: 1)
        }
    }
    private func persist() {
        if !autoFill { controls = ControlFreeLayout.initialized(controls) }
        do { try store.save(controls, for: car) }
        catch { self.error = ErrorFormatter.message(for: error); controls = store.load(for: car) }
    }
}

struct ControlLibraryView: View {
    let car: Vehicle
    let save: (ConfiguredControl) -> Void
    @State private var search = ""
    @AppStorage("chery.controlLibrary.categorized") private var categorized = true
    @AppStorage("chery.controlLibrary.hiddenCategories") private var hiddenCategories = ""
    private var hidden: Set<String> { Set(hiddenCategories.split(separator: ",").map(String.init)) }
    private func visible(_ category: ControlCategory) -> Binding<Bool> {
        Binding(get: { !hidden.contains(category.rawValue) }, set: { enabled in
            var next = hidden
            if enabled { next.remove(category.rawValue) } else { next.insert(category.rawValue) }
            hiddenCategories = next.sorted().joined(separator: ",")
        })
    }
    private var items: [ConfiguredControl] {
        let common = VehicleAction.allCases.filter { ControlLibrary.allows("basic:" + $0.rawValue, vehicle: car) }.map { ConfiguredControl(title: $0.title, action: "basic:" + $0.rawValue) }
        let extras = car.isZhiyun
            ? ["zhiyun:trunkUnlock", "zhiyun:electricTailgateOpen", "zhiyun:electricTailgateClose", "zhiyun:sunroofOpen", "zhiyun:sunroofVent", "zhiyun:sunroofClose"].map { ConfiguredControl(title: ControlLibrary.title($0), action: $0) }
            : ControlLibrary.definitions(for: car).map { ConfiguredControl(title: car.isSTSP && $0.0 == "air" ? "空调温度与开关" : $0.1.label, action: $0.0) }
        let tailored = extras.flatMap { item -> [ConfiguredControl] in
            guard ["sunroof", "tailgate"].contains(item.action) else { return [item] }
            let choices: [(String, String)] = item.action == "sunroof" ? [("1", "打开天窗"), ("0", "关闭天窗"), ("2", "天窗通风")] : [("1", "打开尾门"), ("0", "关闭尾门")]
            return choices.map { value, title in
                var params: [String: JSON] = ["controlType": .string(value)]
                if item.action == "sunroof" { params["skylightType"] = .string(car.sunroofType ?? "0") }
                return ConfiguredControl(title: title, action: item.action, parameters: params)
            }
        }
        let pages = car.isQQ ? [ConfiguredControl(title: "预约充电", action: ConfiguredControl.qqChargingPageAction)] : []
        return (common + tailored + pages).filter {
            let category = ControlCategory.category(for: $0.action)
            return !hidden.contains(category.rawValue) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || category.title.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        List {
            Section {
                Text("\(car.platformLabel) · \(car.name)").font(.subheadline)
                Toggle("按二级分类浏览", isOn: $categorized)
                DisclosureGroup("分类显示开关") {
                    ForEach(ControlCategory.allCases) { category in Toggle(category.title, isOn: visible(category)) }
                    Button("显示全部分类") { hiddenCategories = "" }
                    Text("只控制功能库展示，不影响已保存按钮或车辆权限。").font(.caption).foregroundStyle(.secondary)
                }
                Text("天窗和电动尾门支持分别保存打开、关闭按钮。后备箱解锁不是电动开闭；蓝牙功能码也不代表云端权限。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("保存配置不会发送指令。功能是否可执行仍取决于车型设备及服务端权限。").font(.caption).foregroundStyle(.secondary)
            }
            if categorized {
                Section("完整功能 · 选择分类") {
                    ForEach(ControlCategory.allCases) { category in
                        let grouped = items.filter { ControlCategory.category(for: $0.action) == category }
                        if !grouped.isEmpty {
                            NavigationLink {
                                List {
                                    ForEach(grouped) { item in destination(item) }
                                }.navigationTitle(category.title)
                            } label: {
                                HStack { Label(category.title, systemImage: category.icon); Spacer(); Text("\(grouped.count)").foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            } else {
                Section("全部功能") { ForEach(items) { item in destination(item) } }
            }
            if items.isEmpty { ContentUnavailableView("暂无匹配功能", systemImage: "line.3.horizontal.decrease.circle", description: Text("请调整搜索条件或开启分类显示开关。")) }
            Section("当前边界") {
                Text("STSP 增加座椅、寻车、天窗、充电启停、方向盘加热与前挡除霜适配，具体硬件和账号权限以车辆及服务端为准。智云电动尾门待硬件确认，机械解锁单独提供。")
            }
        }.navigationTitle("功能库").searchable(text: $search, prompt: "搜索功能或分类")
    }
    private func destination(_ item: ConfiguredControl) -> some View {
        NavigationLink { ControlConfigurationView(car: car, control: item, save: save) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(item.title, systemImage: item.icon)
                Text(item.opensQQChargeSchedule ? "打开预约设置，可查询后确认修改" : item.basicAction != nil ? "常用操作" : "可配置参数").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ControlConfigurationView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let car: Vehicle
    let control: ConfiguredControl
    let save: ((ConfiguredControl) -> Void)?
    @State private var title = ""
    @State private var tileSize: ControlTileSize = .standard
    @State private var customSize: ControlTileDimensions?
    @State private var values: [String: String] = [:]
    @State private var failure: String?
    @State private var confirmation = false
    @State private var prepared: ConfiguredControl?
    @State private var preparedResolved: ConfiguredControl?
    @State private var equipmentConfirmed = false
    @State private var followsVehicleState = true
    @State private var seatMode = "Heating"
    private var spec: ControlDefinition? { control.basicAction == nil ? ControlLibrary.definition(control.action) : nil }
    private var fields: [String] {
        let available = (spec?.fields.keys.map { $0 } ?? []).filter {
            spec?.constants[$0] == nil && (!car.isSTSP || STSPFeatureOptions.feature(control.action) != nil || ControlLibrary.stspFields(for: control.action).contains($0)) && (control.action != "seat" || $0 == "times" || ControlParameterOptions.seatKeys(platform: car.protocolPlatform).contains($0))
        }
        if control.action == "seat" {
            let ordered = ControlParameterOptions.seats.flatMap { [$0.key + "Heating", $0.key + "Airy"] } + ["times"]
            return ordered.filter { available.contains($0) }
        }
        return available.sorted()
    }
    var body: some View {
        Form {
            Section("功能配置") {
                if save != nil {
                TextField("按钮名称", text: $title)
                if control.supportsStateFollowing {
                    Toggle("根据车况切换操作", isOn: $followsVehicleState)
                    Text("开启后根据最近车况切换锁车/解锁、空调开/关等操作。状态未知时仍执行原操作；关闭后固定执行所选操作。自定义名称保持不变。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if customSize != nil { LabeledContent("当前尺寸", value: "拖拽自定义（选择预设将重置）") }
                if customSize != nil { Button("恢复预设尺寸") { customSize = nil } }
                Picker("卡片大小预设", selection: Binding(get: { tileSize }, set: { tileSize = $0; customSize = nil })) {
                    ForEach(ControlTileSize.allCases, id: \.self) { size in Text(size.title).tag(size) }
                }
                } else { LabeledContent("功能", value: control.title) }
                LabeledContent("车辆", value: car.name)
                LabeledContent("VIN 尾号", value: car.shortVIN)
            }
            if save != nil { sizeSection }
            if control.opensQQChargeSchedule {
                Section { Text("这是预约设置页入口。加入功能区、编辑布局或点按卡片都不会直接修改车辆预约；在预约页面确认替换后才提交。") }
            }
            if control.basicAction == nil && !control.opensQQChargeSchedule {
                Section {
                    Text("请确认车辆具备相应设备和账号权限。部分功能尚未实车验证，服务端拒绝或回执不确定时不会自动重发。").font(.caption)
                    if control.action.contains("ota") { Text("OTA 需要有效任务编号；升级期间请遵守车辆官方要求。").foregroundStyle(.orange) }
                    if control.action == "zhiyun:trunkUnlock" { Text("仅解锁后备箱，不代表尾门会自动升起。执行前会查询后备箱解锁权限。") }
                    if control.action.hasPrefix("zhiyun:sunroof") { Text("天窗类型将读取本次车辆信息；类型存在不代表已确认硬件。") }
                    if let hint = STSPFeatureOptions.hint(control.action) { Text(hint).foregroundStyle(.orange) }
                    Toggle("我已确认车辆具备此功能", isOn: $equipmentConfirmed)
                }
            }
            if let action = control.basicAction { Section { Text(action.confirmHint(for: car)) } }
            parameterSections
            Section {
                if save != nil {
                    Button("保存到功能区") { prepare(send: false) }
                        .disabled(control.basicAction == nil && !control.opensQQChargeSchedule && !equipmentConfirmed)
                }
                if control.opensQQChargeSchedule {
                    NavigationLink("打开预约设置") { QQChargingView(car: car) }
                        .disabled(model.isBusy || model.pendingTicket != nil || model.selected?.controlID != car.controlID)
                } else {
                    Button("执行此操作", role: .destructive) { prepare(send: true) }
                        .disabled(model.isBusy || model.pendingTicket != nil || model.selected?.controlID != car.controlID || (control.basicAction == nil && !equipmentConfirmed))
                }
            } footer: { Text("执行前会再次确认。配置不会改变车辆能力，不能绕过服务端权限。") }
        }
        .navigationTitle(control.title).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            title = control.title
            followsVehicleState = control.followsVehicleState
            tileSize = control.tileSize
            customSize = control.customSize
            if control.action == "seat", control.parameters.keys.contains(where: { $0.hasSuffix("Airy") }) { seatMode = "Airy" }
            values = control.parameters.mapValues { value in
                if case .string(let text) = value { return text }
                return (try? value.compact()) ?? ""
            }
        }
        .alert("请检查配置", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) { Button("好") {} } message: { Text(failure ?? "") }
        .confirmationDialog("对 \(car.name)（\(car.shortVIN)）执行「\(preparedResolved?.title ?? title)」？", isPresented: $confirmation, titleVisibility: .visible) {
            Button("确认执行", role: .destructive) {
                guard let prepared, let expected = preparedResolved?.action else { return }
                do {
                    let resolved = try ControlTileState.confirmed(prepared, snapshot: model.snapshot, expectedAction: expected)
                    dismiss()
                    Task { await model.performConfigured(resolved, expectedVehicleID: car.controlID) }
                } catch { failure = ErrorFormatter.message(for: error) }
            }
        } message: { Text(STSPFeatureOptions.hint(control.action) ?? preparedResolved?.basicAction?.confirmHint(for: car) ?? "将按以上配置发送真实车辆指令。空调、座舱与发动机可能存在车型联动，请确认车辆周围安全。") }
    }
    @ViewBuilder private var parameterSections: some View {
            if control.action == "seat" {
                Section {
                    Picker("调整项目", selection: $seatMode) { Text("加热").tag("Heating"); Text("通风").tag("Airy") }.pickerStyle(.segmented)
                        .onChange(of: seatMode) { _, mode in
                            for key in Array(values.keys) where ControlParameterOptions.seatTitle(key) != nil && !key.hasSuffix(mode) { values.removeValue(forKey: key) }
                        }
                    ForEach(fields.filter { $0.hasSuffix(seatMode) }, id: \.self) { key in
                        if let field = spec?.fields[key] { parameter(key, field: field) }
                    }
                    if fields.contains("times"), let field = spec?.fields["times"] { parameter("times", field: field) }
                } header: { Text("座椅舒适") } footer: { Text(car.isSTSP ? "只调整选中的座位；“不调整”保持原车状态。STSP 不设置时长，通风仅支持前排。请按车辆实际配置选择。" : "只调整选中的座位；“不调整”保持原车状态，不会自动开关空调。请按车辆实际配置选择。") }
            } else if !fields.isEmpty {
                Section("操作选项") {
                    ForEach(fields.filter { ControlParameterOptions.choices(action: control.action, key: $0) != nil }, id: \.self) { key in
                        if let field = spec?.fields[key] { parameter(key, field: field) }
                    }
                }
                let advanced = fields.filter { ControlParameterOptions.choices(action: control.action, key: $0) == nil }
                if !advanced.isEmpty {
                    Section {
                        DisclosureGroup("更多车型设置") {
                            ForEach(advanced, id: \.self) { key in if let field = spec?.fields[key] { parameter(key, field: field) } }
                            Text("未确认含义的车型字段保留原值；不清楚时请留空，不要随意填写。") .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
    }
    private var widthPercent: Int { draftSize.width * 100 / 12 }
    private var sizeSection: some View {
            Section("精细尺寸") {
                VStack(alignment: .leading) {
                    Text("宽度：约 \(widthPercent)%")
                    Slider(value: Binding(get: { Double(draftSize.width) }, set: { value in
                        var size = draftSize; size.width = Int(value); customSize = size.clamped
                    }), in: 1...12, step: 1)
                }
                VStack(alignment: .leading) {
                    Text("高度：\(draftSize.height) 格")
                    Slider(value: Binding(get: { Double(draftSize.height) }, set: { value in
                        var size = draftSize; size.height = Int(value); customSize = size.clamped
                    }), in: 1...12, step: 1)
                }
                Text("与画布拖拽使用同一尺寸；保存后应用到首页。字号、间距等可在自定义页统一调整。")
                    .font(.caption).foregroundStyle(.secondary)
            }
    }
    private var draftSize: ControlTileDimensions {
        if let customSize { return customSize.clamped }
        let span = tileSize.span(columns: 2)
        return .init(width: span.width * 6, height: span.height * 2)
    }
    @ViewBuilder private func parameter(_ key: String, field: ControlField) -> some View {
        let binding = Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
        let label = ControlFieldLabels.label(key) + (field.required ? " *" : "")
        if let choices = ControlParameterOptions.choices(action: control.action, key: key) {
            Picker(ControlParameterOptions.seatTitle(key) ?? ControlFieldLabels.label(key), selection: binding) {
                Text(control.action == "seat" && key != "times" ? "不调整" : (field.required ? "请选择" : "不设置")).tag("")
                ForEach(choices, id: \.0) { value, title in Text(title).tag(value) }
                if !binding.wrappedValue.isEmpty && !choices.contains(where: { $0.0 == binding.wrappedValue }) { Text("原设置：" + binding.wrappedValue).tag(binding.wrappedValue) }
            }
        } else if let enums = field.enumValues {
            Picker(label, selection: binding) { Text("不设置").tag(""); ForEach(enums, id: \.self) { Text($0).tag($0) } }
        } else if ["array", "object"].contains(field.type) {
            VStack(alignment: .leading) {
                Text(label)
                TextEditor(text: binding).font(.caption.monospaced()).frame(minHeight: 90)
                Text(field.type == "array" ? "计划列表（JSON 数组）" : "配置（JSON 对象）").font(.caption2).foregroundStyle(.secondary)
            }
        } else if key.lowercased().contains("password") {
            SecureField(label, text: binding)
        } else {
            TextField(label, text: binding).keyboardType(field.type == "integer" ? .numbersAndPunctuation : .default)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }
    private func schema(_ field: ControlField) -> String {
        if field.type == "array" { return "[" + (field.items.map(schema) ?? "…") + "]" }
        if field.type == "object" { return "{\n" + (field.fields ?? [:]).sorted(by: { $0.key < $1.key }).map { "\($0.key)\($0.value.required ? " *" : ""): \(schema($0.value))" }.joined(separator: "\n") + "\n}" }
        return field.enumValues?.joined(separator: " / ") ?? (field.type == "integer" ? "整数" : "文本")
    }
    private func prepare(send: Bool) {
        do {
            var params: [String: JSON] = [:]
            for key in fields {
                let text = values[key] ?? ""
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let field = spec?.fields[key] else { continue }
                if field.type == "string" { params[key] = .string(text) }
                else { params[key] = try JSON.parse(text) }
            }
            if control.action == "seat", !params.keys.contains(where: { ControlParameterOptions.seatTitle($0) != nil }) {
                throw VehicleShortcutError("请至少选择一个座位和档位；选择“关闭”也是有效操作。")
            }
            params = STSPFeatureOptions.normalized(params, action: control.action)
            let item = ConfiguredControl(id: control.id, title: title, action: control.action, parameters: params, tileSize: tileSize, customSize: customSize, position: control.position, followsVehicleState: followsVehicleState)
            try ControlLibrary.validate(item, vehicle: car)
            // Saving must enforce the same persistence constraints as the editor.
            if send { prepared = item; preparedResolved = ControlTileState(control: item, snapshot: model.snapshot).resolved; confirmation = true }
            else {
                guard !params.keys.contains(where: { $0.lowercased().contains("password") || $0.lowercased().contains("token") }) else { throw VehicleShortcutError("含密码的操作不能保存，可临时执行。") }
                save?(item); dismiss()
            }
        } catch { failure = ErrorFormatter.message(for: error) }
    }
}

private enum ControlFieldLabels {
    static func label(_ key: String) -> String {
        let names = ["enabled":"操作", "soc":"充电上限", "controlType":"操作", "lockType":"车锁", "times":"持续时间（分钟）", "temperature":"温度（℃）", "airType":"空调类型", "airControlType":"空调", "skylightType":"天窗类型", "skylightPosition":"天窗位置协议值", "mainSwitch":"主开关值", "mainSwitcher":"主开关值", "duration":"持续时间", "depth":"充电深度", "switchState":"开关状态值", "startTime":"开始时间", "executeTime":"执行时间", "plan":"预约计划", "planList":"计划列表", "chargeAppointPlans":"充电计划", "level":"档位", "password":"手套箱密码（不保存）", "otaTaskId":"升级任务编号", "reqNo":"任务请求编号", "time":"计划时间", "frontWindshieldHeat":"前挡加热值", "frontDefrosting":"前挡除霜", "backDefrosting":"后挡除霜值", "airPurControlType":"空气净化值", "value":"操作协议值", "mode":"模式值", "prepareCarSwitch":"备车开关值", "theftAlarmSwitch":"防盗提醒开关值", "lfType":"左前车窗值", "rfType":"右前车窗值", "lbType":"左后车窗值", "rbType":"右后车窗值"]
        if let name = names[key] { return name }
        let seats = ["mSeat":"主驾", "pSeat":"副驾", "blSeat":"二排左侧", "brSeat":"二排右侧", "bmSeat":"二排中间", "thrLeftSeat":"三排左侧", "thrRightSeat":"三排右侧"]
        for (prefix, label) in seats where key.hasPrefix(prefix) { return label + (key.hasSuffix("Heating") ? "座椅加热档位" : "座椅通风档位") }
        return key
    }
}

struct VehicleDataBrowser: View {
    @EnvironmentObject var model: AppModel
    let car: Vehicle
    @State private var key = "state"
    @State private var input = "{}"
    @State private var tripResult: JSON?
    @State private var tripQueryKey: String?
    @State private var output = "选择查询项目后点击查询。不会发送车辆控制。"
    @State private var loading = false
    var body: some View {
        Form {
            Section("查询项目") {
                Picker("数据", selection: $key) {
                    ForEach(VehicleDataLibrary.keys(for: car), id: \.self) { Text(VehicleDataLibrary.titles[$0] ?? $0).tag($0) }
                }.disabled(loading)
                if car.isNTSP && !["state", "permissions"].contains(key) {
                    DisclosureGroup("附加查询条件（高级）") {
                        TextEditor(text: $input).font(.caption.monospaced()).frame(minHeight: 80)
                        Text("使用该查询接口要求的 JSON 条件；默认空对象。车辆标识由 App 绑定，不能覆盖。服务端可能要求日期或记录编号。").font(.caption)
                    }
                }
                if car.platform == "1" && ["driveState", "driveLast", "driveDetail"].contains(key) {
                    Text("仅查询行程设置或最近行程，不会开启记录或修改设置。详情可能包含轨迹和起止时间。未知角色权限不等于拒绝，查询结果以服务器返回为准。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(loading ? "正在查询…" : "查询") {
                    loading = true
                    tripResult = nil
                    let queriedKey = key
                    Task {
                        do {
                            let value = try JSON.parse(!car.isNTSP || ["state", "permissions"].contains(key) ? "{}" : input)
                            guard let parameters = value.object else { throw CheryError.invalidInput }
                            let result = try await model.readVehicleData(queriedKey, parameters: parameters, expectedVehicleID: car.controlID)
                            output = try result.compact()
                            if car.isDTSP && ["driveLast", "driveDetail"].contains(queriedKey) {
                                tripResult = result; tripQueryKey = queriedKey
                            }
                        } catch { output = ErrorFormatter.message(for: error) }
                        loading = false
                    }
                }.disabled(loading || model.isBusy)
            }
            if let tripResult, tripQueryKey == key {
                RecentTripCard(value: tripResult)
            } else {
                Section("原始车辆数据") { Text(output).font(.caption.monospaced()).textSelection(.enabled) }
            }
        }.navigationTitle("数据与权限")
            .onChange(of: key) { _, _ in tripResult = nil; output = "选择查询项目后点击查询。不会发送车辆控制。" }
    }
}

struct ControlTilePositionKey: LayoutValueKey {
    static let defaultValue: ControlTilePosition? = nil
}

struct ControlTileDimensionsKey: LayoutValueKey {
    static let defaultValue = ControlTileDimensions(width: 6, height: 4)
}

struct AdaptiveControlTileLayout: Layout {
    let rowHeight: CGFloat
    let spacing: CGFloat
    var autoFill = true
    var minimumRows = 0
    var forceSingleColumn = false
    private var count: Int { 12 }
    private func plan(_ subviews: Subviews) -> [ControlTilePlacement] {
        let sizes = subviews.map { view in
            var size = view[ControlTileDimensionsKey.self]
            if forceSingleColumn { size.width = 12 }
            return size
        }
        if autoFill || forceSingleColumn { return ControlTileLayout.finePlacements(dimensions: sizes) }
        return ControlFreeLayout.placements(dimensions: sizes, positions: subviews.map { $0[ControlTilePositionKey.self] })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = max(autoFill || forceSingleColumn ? 0 : minimumRows, plan(subviews).map { $0.row + $0.height }.max() ?? 0)
        return CGSize(width: proposal.width ?? 340, height: max(0, CGFloat(rows) * (rowHeight + spacing) - spacing))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cellWidth = max(0, (bounds.width - CGFloat(count - 1) * spacing) / CGFloat(count))
        for (index, tile) in plan(subviews).enumerated() {
            let size = CGSize(width: CGFloat(tile.width) * (cellWidth + spacing) - spacing,
                              height: CGFloat(tile.height) * (rowHeight + spacing) - spacing)
            subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(tile.column) * (cellWidth + spacing),
                                             y: bounds.minY + CGFloat(tile.row) * (rowHeight + spacing)),
                                  anchor: .topLeading, proposal: ProposedViewSize(size))
        }
    }
}
