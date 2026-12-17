import CheryVehicleSDK
import SwiftUI

enum MacroStepKind: String, CaseIterable, Codable, Identifiable {
    case engineStart
    case engineStop
    case airOn
    case airOff
    case seatHeat
    case seatVent
    case defrost
    case lock
    case unlock
    case windowClose
    case windowVent
    case windowOpen
    case findCar
    case tailgateOpen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .engineStart: return "启动发动机"
        case .engineStop: return "熄火"
        case .airOn: return "开启空调"
        case .airOff: return "关闭空调"
        case .seatHeat: return "座椅加热"
        case .seatVent: return "座椅通风"
        case .defrost: return "前挡除霜"
        case .lock: return "锁车"
        case .unlock: return "解锁"
        case .windowClose: return "关车窗"
        case .windowVent: return "车窗通风"
        case .windowOpen: return "开车窗"
        case .findCar: return "闪灯鸣笛"
        case .tailgateOpen: return "开后备箱"
        }
    }

    var icon: String {
        switch self {
        case .engineStart, .engineStop: return "power"
        case .airOn, .airOff: return "fan.fill"
        case .seatHeat: return "flame.fill"
        case .seatVent: return "snowflake"
        case .defrost: return "windshield.front.and.heat.waves"
        case .lock: return "lock.fill"
        case .unlock: return "lock.open.fill"
        case .windowClose: return "arrow.up.to.line"
        case .windowVent: return "wind"
        case .windowOpen: return "arrow.down.to.line"
        case .findCar: return "speaker.wave.3.fill"
        case .tailgateOpen: return "car.rear"
        }
    }
}

struct VehicleMacroStep: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: MacroStepKind
    var temperature: Int = 24
}

struct VehicleMacro: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var icon: String
    var steps: [VehicleMacroStep]

    var summary: String {
        steps.map { step in
            step.kind == .airOn ? "空调\(step.temperature)°" : step.kind.title
        }.joined(separator: " → ")
    }

    static let defaults: [VehicleMacro] = [
        VehicleMacro(
            name: "冬季暖车",
            icon: "flame.fill",
            steps: [
                VehicleMacroStep(kind: .engineStart),
                VehicleMacroStep(kind: .airOn, temperature: 26),
                VehicleMacroStep(kind: .seatHeat),
                VehicleMacroStep(kind: .defrost),
            ]
        ),
        VehicleMacro(
            name: "夏季降温",
            icon: "snowflake",
            steps: [
                VehicleMacroStep(kind: .windowVent),
                VehicleMacroStep(kind: .airOn, temperature: 18),
                VehicleMacroStep(kind: .seatVent),
            ]
        ),
        VehicleMacro(
            name: "离车上锁",
            icon: "lock.shield.fill",
            steps: [
                VehicleMacroStep(kind: .windowClose),
                VehicleMacroStep(kind: .lock),
            ]
        ),
    ]
}

@MainActor
final class VehicleMacroStore: ObservableObject {
    static let shared = VehicleMacroStore()

    @Published var macros: [VehicleMacro] = []
    @Published private(set) var runningMacroID: UUID?
    @Published private(set) var runningProgressText: String?

    private let key = "chery.vehicleMacros.v1"
    private var runningTask: Task<Void, Never>?

    private init() {
        load()
    }

    func load() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([VehicleMacro].self, from: data) {
            macros = decoded
        } else {
            macros = VehicleMacro.defaults
        }
    }

    func save(_ updated: VehicleMacro) {
        if let idx = macros.firstIndex(where: { $0.id == updated.id }) {
            macros[idx] = updated
        } else {
            macros.append(updated)
        }
        persist()
    }

    func delete(_ id: UUID) {
        macros.removeAll { $0.id == id }
        persist()
    }

    func resetDefaults() {
        macros = VehicleMacro.defaults
        persist()
    }

    func cancelRunning() {
        runningTask?.cancel()
        runningTask = nil
        runningMacroID = nil
        runningProgressText = nil
    }

    /// Executes steps strictly sequentially. Stops immediately if any step fails or leaves a pending ticket.
    func run(_ macro: VehicleMacro, model: AppModel) {
        guard runningMacroID == nil, !model.isBusy, model.pendingTicket == nil, let car = model.selected else { return }
        let steps = macro.steps.filter { step in
            // Skip engine steps automatically on pure-EV cars
            !(car.isPureElectric && (step.kind == .engineStart || step.kind == .engineStop))
        }
        guard !steps.isEmpty else { return }

        runningMacroID = macro.id
        runningTask = Task {
            defer {
                self.runningMacroID = nil
                self.runningProgressText = nil
                self.runningTask = nil
            }

            for (index, step) in steps.enumerated() {
                if Task.isCancelled { break }
                self.runningProgressText = "\(macro.name) (\(index + 1)/\(steps.count))：\(step.kind.title)"
                model.banner = .working(self.runningProgressText ?? "")

                await executeStep(step, car: car, model: model)

                // Check outcome: stop chain if failed, uncertain, or pending ticket remains
                if model.pendingTicket != nil {
                    return
                }
                if case .failure = model.banner {
                    return
                }
                if index < steps.count - 1 {
                    try? await Task.sleep(for: .milliseconds(450))
                }
            }

            if !Task.isCancelled {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                model.banner = .success("\(macro.name) · 全部完成")
            }
        }
    }

    private func executeStep(_ step: VehicleMacroStep, car: Vehicle, model: AppModel) async {
        switch step.kind {
        case .engineStart: await model.perform(.engineStart)
        case .engineStop: await model.perform(.engineStop)
        case .airOn: await model.perform(.airOn, airTemp: step.temperature)
        case .airOff: await model.perform(.airOff)
        case .lock: await model.perform(.lock)
        case .unlock: await model.perform(.unlock)
        case .windowClose: await model.perform(.windowClose)
        case .windowVent: await model.perform(.windowVent)
        case .windowOpen: await model.perform(.windowOpen)
        case .findCar: await model.perform(.findCar)
        case .tailgateOpen: await model.perform(.tailgateOpen)
        case .seatHeat:
            let ctrl = ConfiguredControl(title: "座椅加热", action: "seat", parameters: ["seatHeatType": .string("1"), "times": .number(10)])
            await model.performConfigured(ctrl, expectedVehicleID: car.controlID)
        case .seatVent:
            let ctrl = ConfiguredControl(title: "座椅通风", action: "seat", parameters: ["seatVentilationType": .string("1"), "times": .number(10)])
            await model.performConfigured(ctrl, expectedVehicleID: car.controlID)
        case .defrost:
            let ctrl = ConfiguredControl(title: "前挡除霜", action: "front_windshield", parameters: ["frontWindshieldHeat": .string("1"), "times": .number(10)])
            await model.performConfigured(ctrl, expectedVehicleID: car.controlID)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(macros) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - Macro Editor Sheet

struct MacroEditorSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = VehicleMacroStore.shared

    let existing: VehicleMacro?

    @State private var name: String = ""
    @State private var icon: String = "flame.fill"
    @State private var steps: [VehicleMacroStep] = []
    @State private var confirmingDelete = false

    private let icons = ["flame.fill", "snowflake", "lock.shield.fill", "sun.max.fill", "car.fill", "bolt.fill", "sparkles"]

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            Form {
                Section("组合名称与图标") {
                    TextField("例如：冬季暖车 / 上班备车", text: $name)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(icons, id: \.self) { symbol in
                                Button {
                                    icon = symbol
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.body)
                                        .frame(width: 36, height: 36)
                                        .background(icon == symbol ? theme.accent.opacity(0.2) : theme.tileSurface, in: Circle())
                                        .overlay(Circle().stroke(icon == symbol ? theme.accent : Color.clear, lineWidth: 1.5))
                                        .foregroundStyle(icon == symbol ? theme.accent : theme.primaryText)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("执行步骤（按顺序依次执行，最多 5 步）") {
                    if steps.isEmpty {
                        Text("从下方添加需要连锁执行的功能")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                        HStack(spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(theme.accent)
                                .frame(width: 20, height: 20)
                                .background(theme.accent.opacity(0.14), in: Circle())
                            Image(systemName: step.kind.icon)
                                .foregroundStyle(theme.accent)
                                .frame(width: 18)
                            Text(step.kind.title)
                                .font(.subheadline)
                            Spacer()
                            if step.kind == .airOn {
                                Stepper("\(step.temperature)°", value: Binding(
                                    get: { steps[idx].temperature },
                                    set: { steps[idx].temperature = $0 }
                                ), in: 16...30)
                                .labelsHidden()
                                Text("\(step.temperature)°C")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.accent)
                            }
                            if idx > 0 {
                                Button {
                                    withAnimation { steps.swapAt(idx, idx - 1) }
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(theme.secondaryText)
                                        .frame(width: 24, height: 24)
                                        .background(theme.tileSurface, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            Button {
                                withAnimation { _ = steps.remove(at: idx) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.red.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onDelete { steps.remove(atOffsets: $0) }
                    .onMove { steps.move(fromOffsets: $0, toOffset: $1) }
                }

                if steps.count < 5 {
                    Section("添加步骤") {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(MacroStepKind.allCases) { kind in
                                Button {
                                    steps.append(VehicleMacroStep(kind: kind, temperature: kind == .airOn ? 26 : 24))
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: kind.icon).font(.caption)
                                        Text(kind.title).font(.caption.weight(.medium))
                                        Spacer()
                                        Image(systemName: "plus").font(.caption2)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if existing != nil {
                    Section {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            HStack {
                                Spacer()
                                Label("删除此组合", systemImage: "trash.fill")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                            }
                        }
                    }
                }
            }
            .confirmationDialog("删除此组合？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                if let existing {
                    Button("确认删除「\(existing.name)」", role: .destructive) {
                        store.delete(existing.id)
                        dismiss()
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(existing == nil ? "新建一键组合" : "编辑一键组合")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanName.isEmpty, !steps.isEmpty else { return }
                        let item = VehicleMacro(id: existing?.id ?? UUID(), name: cleanName, icon: icon, steps: steps)
                        store.save(item)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || steps.isEmpty)
                }
            }
            .onAppear {
                if let existing {
                    name = existing.name
                    icon = existing.icon
                    steps = existing.steps
                }
            }
        }
    }
}
