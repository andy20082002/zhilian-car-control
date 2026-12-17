import SwiftUI
import UniformTypeIdentifiers

/// Keeps drafts local until Save; the injected renderer continues using existing control checks.
struct HomeCanvasView<Content: View>: View {
    let editRequest: Int
    let catalog: [String: String]
    let values: [String: String]
    let render: (String) -> Content
    @AppStorage private var data: Data
    @State private var editorPresented = false
    @State private var confirmingDiscard = false
    @State private var fallback = HomeCanvasConfiguration.defaults
    @State private var draft: HomeCanvasConfiguration?
    @State private var selected: UUID?
    @State private var library = false
    @State private var pageEditor = false
    @State private var dragging: UUID?
    @State private var error: String?
    @State private var undo: [HomeCanvasConfiguration] = []
    @State private var redo: [HomeCanvasConfiguration] = []
    @State private var replaying = false
    @Environment(\.appAccent) private var themeAccent
    @Environment(\.dynamicTypeSize) private var typeSize
    init(scope: String, editRequest: Int = 0, catalog: [String: String], values: [String: String], @ViewBuilder content: @escaping (String) -> Content) {
        self.editRequest = editRequest; self.catalog = catalog; self.values = values; render = content
        _data = AppStorage(wrappedValue: Data(), "chery.homeCanvas.v1." + scope)
    }
    private var stored: HomeCanvasConfiguration { (try? HomeCanvasConfiguration.decode(data)) ?? fallback }
    private var configuration: HomeCanvasConfiguration { draft ?? stored }
    private func rows(configuration: HomeCanvasConfiguration, editing: Bool) -> [[HomeCanvasBlock]] {
        var result: [[HomeCanvasBlock]] = []; var row: [HomeCanvasBlock] = []; var used = 0
        for b in configuration.blocks where editing || !b.style.resolved(values).hidden {
            let span = effectiveSpan(b)
            if used + span > 12 { result.append(row); row = []; used = 0 }
            row.append(b); used += span
        }
        if !row.isEmpty { result.append(row) }; return result
    }
    private func effectiveSpan(_ b: HomeCanvasBlock) -> Int {
        typeSize.isAccessibilitySize || ["overview", "tyres", "windows", "custom"].contains(b.kind) ? 12 : b.span
    }
    var body: some View {
        canvas(editable: false)
            .accessibilityHidden(editorPresented)
            .onChange(of: editRequest) { _, _ in beginEditing() }
            .fullScreenCover(isPresented: $editorPresented) { editorScreen }
            .onChange(of: draft) { old, new in
                guard let old, new != nil else { undo = []; redo = []; replaying = false; return }
                if replaying { replaying = false; return }
                undo.append(old); if undo.count > 60 { undo.removeFirst() }; redo = []
            }
    }
    private func canvas(editable: Bool) -> some View {
        let configuration = editable ? self.configuration : stored
        return VStack(alignment: .leading, spacing: 12) {
            if !data.isEmpty && (try? HomeCanvasConfiguration.decode(data)) == nil {
                Label("布局无法读取，暂用默认布局。", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            ForEach(Array(rows(configuration: configuration, editing: editable).enumerated()), id: \.offset) { _, row in
                HomeCanvasRow(spans: row.map { effectiveSpan($0) }) {
                    ForEach(row) { block in card(block, editing: editable) }
                }
            }
            if configuration.blocks.isEmpty {
                ContentUnavailableView {
                    Label("搭建你的主页", systemImage: "square.grid.2x2")
                } description: { Text("添加车况、常用操作或车辆贴纸，自由搭配。") }
                actions: { Button("添加第一个组件") { if !editable { beginEditing() }; library = true }.buttonStyle(.borderedProminent) }
            }
        }
        .foregroundStyle(canvasForeground(configuration.page.resolved(values)))
        .padding(configuration.page.resolved(values).background.isEmpty ? 0 : 12)
        .background(canvasColor(configuration.page.resolved(values).background, fallback: .clear).opacity(configuration.page.resolved(values).opacity), in: RoundedRectangle(cornerRadius: 20))
    }
    private func beginEditing() { draft = stored; editorPresented = true }
    private func finishEditing() { editorPresented = false; draft = nil; selected = nil }
    private var editorScreen: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("点组件调样式，长按拖动排序").font(.subheadline.weight(.medium))
                            Text("预览中的车控已暂停").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Menu {
                            Button("恢复默认布局") { draft?.blocks = HomeCanvasConfiguration.defaults.blocks }
                            Button("主页背景") { pageEditor = true }
                            Button("清空画布", role: .destructive) { draft?.blocks = [] }
                        } label: { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel("布局方案")
                    }
                    canvas(editable: true)
                }.padding(16)
            }
            .background(Color(red: 0.055, green: 0.07, blue: 0.075).ignoresSafeArea())
            .navigationTitle("编辑主页").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if draft != stored { confirmingDiscard = true } else { finishEditing() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { data = try configuration.encoded(); finishEditing() }
                        catch { self.error = "保存失败，请检查配置后重试。" }
                    }.bold()
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        guard let previous = undo.popLast(), let current = draft else { return }
                        redo.append(current); replaying = true; draft = previous
                    } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                    .accessibilityLabel("撤销").disabled(undo.isEmpty)
                    Button {
                        guard let next = redo.popLast(), let current = draft else { return }
                        undo.append(current); replaying = true; draft = next
                    } label: { Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44) }
                    .accessibilityLabel("重做").disabled(redo.isEmpty)
                    Button { library = true } label: {
                        Label("添加组件", systemImage: "plus").font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.borderedProminent).tint(themeAccent).foregroundStyle(themeAccent.legibleForeground).disabled(configuration.blocks.count >= 80)
                }.padding(.horizontal, 16).padding(.vertical, 8).background(.ultraThinMaterial)
            }
        }
        .interactiveDismissDisabled()
        .confirmationDialog("放弃本次主页调整？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("放弃更改", role: .destructive) { finishEditing() }
            Button("继续编辑", role: .cancel) {}
        }
        .sheet(isPresented: $library) {
            HomeComponentLibrary(catalog: catalog, blocks: configuration.blocks) { kind in
                guard configuration.blocks.count < 80 else { return }
                draft?.blocks.append(.init(kind: kind, span: ["lock", "air", "engine", "find", "range", "fuel", "battery", "odometer"].contains(kind) ? 6 : 12))
            }
        }
        .sheet(item: Binding(get: { selected.flatMap { id in configuration.blocks.first { $0.id == id } } }, set: { selected = $0?.id })) { block in
            HomeBlockEditor(block: block, names: catalog, values: values, preview: AnyView(render(block.kind)), apply: { updated in
                if let index = draft?.blocks.firstIndex(where: { $0.id == updated.id }) { draft?.blocks[index] = updated }
                selected = nil
            }, remove: { draft?.blocks.removeAll { $0.id == block.id }; selected = nil }, duplicate: { updated in
                guard configuration.blocks.count < 80 else { return }
                var copy = updated; copy.id = UUID(); draft?.blocks.append(copy); selected = nil
            }, move: { updated, delta in
                guard let i = draft?.blocks.firstIndex(where: { $0.id == block.id }) else { return }
                draft?.blocks[i] = updated
                let j = min(max(0, i + delta), configuration.blocks.count - 1)
                draft?.blocks.swapAt(i, j); selected = nil
            })
        }
        .sheet(isPresented: $pageEditor) {
            NavigationStack {
                Form { HomeStyleEditor(style: Binding(get: { configuration.page }, set: { draft?.page = $0 }), values: values, allowsHidden: false) }
                    .navigationTitle("主页背景与条件").toolbar { Button("完成") { pageEditor = false } }
            }
        }
        .alert("提示", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(error ?? "") }
    }
    private func card(_ block: HomeCanvasBlock, editing: Bool) -> some View {
        let paint = block.style.resolved(values)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    if !block.title.isEmpty { Text(block.title).bold() }
                    render(block.kind)
                }
                .font(.system(size: block.font))
                .foregroundStyle(canvasForeground(paint))
                .frame(maxWidth: .infinity, minHeight: max(44, block.height), alignment: .topLeading)
                .disabled(editing)
                .allowsHitTesting(!editing)
                .accessibilityHidden(editing)
                GeometryReader { proxy in
                    ForEach(block.tags) { tag in
                        let tagPaint = tag.style.resolved(values)
                        if editing || !tagPaint.hidden {
                            Text(tag.prefix + (values[tag.source] ?? "—"))
                                .font(.system(size: tag.font)).lineLimit(3)
                                .foregroundStyle(canvasColor(tagPaint.foreground, fallback: .primary))
                                .padding(4)
                                .background(canvasColor(tagPaint.background, fallback: .clear).opacity(tagPaint.opacity), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(canvasColor(tagPaint.border, fallback: .clear)))
                                .frame(width: proxy.size.width * tag.width, alignment: .leading)
                                .position(x: proxy.size.width * (tag.x * (1 - tag.width) + tag.width / 2), y: max(12, proxy.size.height * tag.y))
                        }
                    }
                }.allowsHitTesting(false)
                if editing {
                    Color.clear.contentShape(Rectangle()).onTapGesture { selected = block.id }
                        .accessibilityLabel("编辑" + (catalog[block.kind] ?? block.kind))
                        .accessibilityAddTraits(.isButton)
                }
            }
            if editing {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                    Text(catalog[block.kind] ?? block.kind).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { selected = block.id } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                        .accessibilityLabel("设置" + (catalog[block.kind] ?? block.kind))
                }.font(.caption).foregroundStyle(.secondary)
                if paint.hidden { Text("条件隐藏 · 编辑时可见").font(.caption2).foregroundStyle(.orange) }
            }
        }
        .padding(block.padding)
        .background(canvasColor(paint.background, fallback: Color.white.opacity(0.06)).opacity(paint.opacity), in: RoundedRectangle(cornerRadius: block.radius))
        .overlay(RoundedRectangle(cornerRadius: block.radius).stroke(canvasColor(paint.border, fallback: .clear)))
        .onDrag { guard editing else { return NSItemProvider() }; dragging = block.id; return NSItemProvider(object: block.id.uuidString as NSString) }
        .onDrop(of: [UTType.text], isTargeted: nil) { providers in
            guard editing, !providers.isEmpty, let source = dragging else { return false }
            draft?.blocks = HomeCanvasConfiguration.moved(configuration.blocks, source: source, target: block.id); dragging = nil; return true
        }
    }
}
private struct HomeCanvasRow: Layout {
    let spans: [Int]
    private func widths(_ width: CGFloat) -> [CGFloat] {
        let unit = max(1, (width - CGFloat(max(0, spans.count - 1)) * 10) / 12)
        return spans.map { unit * CGFloat($0) }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let sizes = widths(width)
        let height = subviews.enumerated().map { i, v in v.sizeThatFits(.init(width: sizes[i], height: nil)).height }.max() ?? 0
        return .init(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = widths(bounds.width); var x = bounds.minX
        for (i, view) in subviews.enumerated() {
            view.place(at: .init(x: x, y: bounds.minY), anchor: .topLeading, proposal: .init(width: sizes[i], height: nil))
            x += sizes[i] + 10
        }
    }
}
private func canvasForeground(_ paint: HomeCanvasPaint) -> Color {
    let fallback: Color = (paint.background.isEmpty || paint.opacity < 0.5) ? .primary : canvasColor(paint.background, fallback: .black).legibleForeground
    return canvasColor(paint.foreground, fallback: fallback)
}
private func canvasColor(_ hex: String, fallback: Color) -> Color {
    guard let rgb = ThemeRGB(hex: hex) else { return fallback }
    return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
}
private struct HomeColorField: View {
    let title: String
    @Binding var hex: String
    var body: some View {
        HStack {
            ColorPicker(title, selection: Binding(get: { canvasColor(hex, fallback: .gray) }, set: { c in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
                hex = String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
            }), supportsOpacity: false)
            Button("默认") { hex = "" }.font(.caption)
        }
    }
}
private struct HomePaintEditor: View {
    @Binding var paint: HomeCanvasPaint
    var allowsHidden = true
    var body: some View {
        HomeColorField(title: "底色", hex: $paint.background)
        HomeColorField(title: "文字与图标", hex: $paint.foreground)
        HomeColorField(title: "边框", hex: $paint.border)
        LabeledContent("底色透明度") { Slider(value: $paint.opacity, in: 0...1) }
        if allowsHidden { Toggle("隐藏", isOn: $paint.hidden) }
    }
}
private struct HomeStyleEditor: View {
    @Binding var style: HomeCanvasStyle
    let values: [String: String]
    var allowsHidden = true
    var body: some View {
        Section("默认样式") { HomePaintEditor(paint: $style.base, allowsHidden: allowsHidden) }
        Section("条件样式 · 从上到下首条匹配生效") {
            ForEach($style.rules) { $rule in
                DisclosureGroup {
                    Toggle("启用", isOn: $rule.enabled)
                    Picker("车况字段", selection: $rule.source) { ForEach(values.keys.sorted(), id: \.self) { Text(HomeCanvasFields.names[$0] ?? $0).tag($0) } }
                    Picker("比较", selection: $rule.operation) {
                        ForEach(["eq", "ne", "lt", "le", "gt", "ge", "present", "missing"], id: \.self) { Text(["eq":"等于", "ne":"不等于", "lt":"小于", "le":"小于等于", "gt":"大于", "ge":"大于等于", "present":"已上报", "missing":"未上报"][$0]!).tag($0) }
                    }
                    if !["present", "missing"].contains(rule.operation) { TextField("比较值（数值不带单位）", text: $rule.expected) }
                    HomePaintEditor(paint: $rule.paint, allowsHidden: allowsHidden)
                    Text("当前值：" + (values[rule.source] ?? "—")).font(.caption)
                } label: { Text((HomeCanvasFields.names[rule.source] ?? rule.source) + (rule.matches(values) ? " · 当前匹配" : "")) }
            }.onDelete { style.rules.remove(atOffsets: $0) }.onMove { style.rules.move(fromOffsets: $0, toOffset: $1) }
            Button("添加条件") { style.rules.append(.init()) }.disabled(style.rules.count >= 8)
        }
    }
}
private struct HomeBlockEditor: View {
    @State var block: HomeCanvasBlock
    let names: [String: String]
    let values: [String: String]
    let preview: AnyView
    let apply: (HomeCanvasBlock) -> Void
    let remove: () -> Void
    let duplicate: (HomeCanvasBlock) -> Void
    let move: (HomeCanvasBlock, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("预览 · 操作已暂停") {
                    HomeCanvasRow(spans: [["overview", "tyres", "windows", "custom"].contains(block.kind) ? 12 : block.span]) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !block.title.isEmpty { Text(block.title).bold() }
                        preview
                    }.font(.system(size: block.font))
                        .foregroundStyle(canvasForeground(block.style.resolved(values)))
                        .frame(maxWidth: .infinity, minHeight: max(44, block.height), alignment: .topLeading)
                        .padding(block.padding)
                        .background(canvasColor(block.style.resolved(values).background, fallback: Color.white.opacity(0.06)).opacity(block.style.resolved(values).opacity), in: RoundedRectangle(cornerRadius: block.radius))
                        .disabled(true).allowsHitTesting(false).accessibilityHidden(true)
                    }.frame(maxHeight: 180).clipped()
                }
                Section("基础设置") {
                    TextField("组件名称（可留空）", text: $block.title).onChange(of: block.title) { _, v in block.title = String(v.prefix(40)) }
                    if ["overview", "tyres", "windows", "custom"].contains(block.kind) {
                        LabeledContent("宽度", value: "整行")
                    } else {
                        Picker("宽度", selection: $block.span) {
                            Text("1/4").tag(3); Text("半行").tag(6); Text("3/4").tag(9); Text("整行").tag(12)
                            if ![3, 6, 9, 12].contains(block.span) { Text("自定").tag(block.span) }
                        }.pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading) {
                        Text(block.height == 0 ? "高度 · 随内容调整" : "最小高度 · \(Int(block.height)) 点")
                        Slider(value: $block.height, in: 0...600, step: 1)
                    }
                }
                Section {
                    NavigationLink {
                        Form {
                            HomeStyleEditor(style: $block.style, values: values)
                            Section("尺寸细调") {
                                if !["overview", "tyres", "windows", "custom"].contains(block.kind) { Stepper("宽度 \(block.span)/12", value: $block.span, in: 3...12) }
                                slider("圆角", value: $block.radius, range: 0...40)
                                slider("内边距", value: $block.padding, range: 0...24)
                                slider("字号", value: $block.font, range: 10...32)
                            }
                        }.navigationTitle("外观与条件").toolbar { EditButton() }
                    } label: { Label("外观与条件", systemImage: "paintpalette") }
                    NavigationLink {
                        List {
                            Section {
                                ForEach($block.tags) { $tag in
                                    NavigationLink { HomeTagEditor(tag: $tag, values: values) }
                                    label: { Text(tag.prefix + (HomeCanvasFields.names[tag.source] ?? tag.source)) }
                                    .accessibilityIdentifier("home.tag.edit")
                                    .contextMenu {
                                        Button("复制标签") {
                                            guard block.tags.count < 12 else { return }
                                            var copy = tag; copy.id = UUID(); block.tags.append(copy)
                                        }
                                    }
                                }.onDelete { block.tags.remove(atOffsets: $0) }.onMove { block.tags.move(fromOffsets: $0, toOffset: $1) }
                                Button("添加标签", systemImage: "plus") { block.tags.append(.init()) }
                                    .accessibilityIdentifier("home.tag.add").disabled(block.tags.count >= 12)
                            } footer: { Text("列表从上到下对应标签层级。点标签绑定车况并调整位置。") }
                        }.navigationTitle("车况标签").toolbar { EditButton() }
                    } label: { Label("车况标签 · \(block.tags.count)", systemImage: "tag") }
                }
                Section("顺序") {
                    HStack {
                        Button("向前移动", systemImage: "arrow.up") { move(block, -1) }
                        Spacer()
                        Button("向后移动", systemImage: "arrow.down") { move(block, 1) }
                    }.buttonStyle(.borderless)
                }
                Section {
                    Button("复制此组件") { duplicate(block) }
                    Button("删除此组件", role: .destructive) { remove() }
                }
            }
            .navigationTitle(names[block.kind] ?? "编辑组件")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { apply(block) } }
            }
        }
    }
    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) { Text("\(title) \(Int(value.wrappedValue))"); Slider(value: value, in: range, step: 1) }
    }
}
private struct HomeTagEditor: View {
    @Binding var tag: HomeCanvasTag
    let values: [String: String]
    @State private var origin: CGPoint?
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { p in
                Text(tag.prefix + (values[tag.source] ?? "—"))
                    .font(.system(size: tag.font)).padding(6)
                    .foregroundStyle(canvasColor(tag.style.resolved(values).foreground, fallback: .white))
                    .background(canvasColor(tag.style.resolved(values).background, fallback: .gray).opacity(tag.style.resolved(values).opacity))
                    .frame(width: p.size.width * tag.width)
                    .position(x: p.size.width * (tag.x * (1 - tag.width) + tag.width / 2), y: max(12, p.size.height * tag.y))
                    .gesture(DragGesture().onChanged { v in
                        guard !tag.locked else { return }
                        if origin == nil { origin = CGPoint(x: tag.x, y: tag.y) }
                        tag.x = min(1, max(0, Double(origin!.x + v.translation.width / max(1, p.size.width * (1 - tag.width)))))
                        tag.y = min(1, max(0, Double(origin!.y + v.translation.height / max(1, p.size.height))))
                    }.onEnded { _ in origin = nil })
            }.frame(height: 160).background(Color.white.opacity(0.08))
            Form {
                Section("标签内容与位置") {
                    Picker("绑定车况", selection: $tag.source) { ForEach(values.keys.sorted(), id: \.self) { Text(HomeCanvasFields.names[$0] ?? $0).tag($0) } }
                    TextField("前缀", text: $tag.prefix).onChange(of: tag.prefix) { _, v in tag.prefix = String(v.prefix(40)) }
                    Toggle("锁定拖动", isOn: $tag.locked)
                    LabeledContent("横向位置") { Slider(value: $tag.x, in: 0...1) }
                    LabeledContent("纵向位置") { Slider(value: $tag.y, in: 0...1) }
                    LabeledContent("宽度") { Slider(value: $tag.width, in: 0.1...1) }
                    LabeledContent("字号") { Slider(value: $tag.font, in: 8...48, step: 1) }
                    Button("居中对齐") { tag.x = 0.5; tag.y = 0.5 }
                }
                HomeStyleEditor(style: $tag.style, values: values)
            }
        }.navigationTitle("车况标签")
    }
}

private struct HomeComponentLibrary: View {
    let catalog: [String: String]
    let blocks: [HomeCanvasBlock]
    let add: (String) -> Void
    @Environment(\.appAccent) private var themeAccent
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss
    private let groups: [(String, [String])] = [
        ("车况与信息", ["overview", "identity", "sticker", "tyres", "range", "fuel", "battery", "electricRange", "odometer", "average", "powertrain", "time"]),
        ("车辆操作", ["lock", "air", "engine", "find", "windows", "windowClose", "windowVent", "windowOpen", "climate", "tailgate", "charge", "location", "data", "refresh", "library"]),
        ("常用入口", ["settings", "theme", "stickerSettings", "guide", "diagnostics", "updates", "shortcuts", "sponsor", "follow"]),
        ("留白与旧功能区", ["spacer", "custom"])
    ]
    private func matching(_ keys: [String]) -> [String] {
        keys.filter { catalog[$0] != nil && (search.isEmpty || (catalog[$0] ?? "").localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索组件", text: $search).focused($searchFocused)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("清空搜索") }
                    }
                } footer: { Text("点加号添加，可重复选择；完成后回到画布排序。") }
                ForEach(groups, id: \.0) { title, keys in
                    let items = matching(keys)
                    if !items.isEmpty { Section(title) { ForEach(items, id: \.self) { row($0) } } }
                }
                let custom = matching(catalog.keys.filter { $0.hasPrefix("control:") }.sorted())
                if !custom.isEmpty { Section("已配置的自定义车控") { ForEach(custom, id: \.self) { row($0) } } }
            }
            .navigationTitle("添加组件").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
    private func row(_ kind: String) -> some View {
        let count = blocks.filter { $0.kind == kind }.count
        return Button { add(kind); searchFocused = false } label: {
            HStack(spacing: 12) {
                Image(systemName: kind.hasPrefix("control:") ? "slider.horizontal.3" : icon(kind)).foregroundStyle(themeAccent).frame(width: 28)
                Text(catalog[kind] ?? kind).foregroundStyle(.primary)
                Spacer()
                if count > 0 { Text("已添加 \(count)").font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "plus.circle.fill").foregroundStyle(themeAccent)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(catalog[kind] ?? kind).accessibilityValue("已添加 \(count)").disabled(blocks.count >= 80)
    }
    private func icon(_ kind: String) -> String {
        switch kind {
        case "overview", "identity": return "car.side"
        case "sticker", "stickerSettings": return "photo"
        case "battery", "electricRange", "charge": return "bolt.fill"
        case "lock": return "lock.fill"
        case "air", "climate": return "fan.fill"
        case "engine": return "power"
        case "location", "range": return "location"
        case "fuel", "average": return "fuelpump"
        case "odometer", "tyres": return "gauge.with.dots.needle.33percent"
        case "spacer": return "rectangle.dashed"
        default: return "square.grid.2x2"
        }
    }
}
