import Foundation
import CheryVehicleSDK

/// A local shortcut always binds to the current vehicle; it cannot supply VIN, seq or endpoints.
public struct ConfiguredControl: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var action: String
    public var parameters: [String: JSON]
    public var tileSize: ControlTileSize
    public var customSize: ControlTileDimensions?
    public var position: ControlTilePosition?
    public var followsVehicleState: Bool
    public init(id: UUID = UUID(), title: String, action: String, parameters: [String: JSON] = [:], tileSize: ControlTileSize = .standard, customSize: ControlTileDimensions? = nil, position: ControlTilePosition? = nil, followsVehicleState: Bool = true) {
        self.id = id; self.title = title; self.action = action; self.parameters = parameters; self.tileSize = tileSize; self.customSize = customSize; self.position = position; self.followsVehicleState = followsVehicleState
    }
    private enum CodingKeys: String, CodingKey { case id, title, action, parameters, tileSize, customSize, position, followsVehicleState }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        action = try c.decode(String.self, forKey: .action)
        parameters = try c.decode([String: JSON].self, forKey: .parameters)
        tileSize = (try? c.decode(ControlTileSize.self, forKey: .tileSize)) ?? .standard
        customSize = try c.decodeIfPresent(ControlTileDimensions.self, forKey: .customSize)
        position = try c.decodeIfPresent(ControlTilePosition.self, forKey: .position)
        followsVehicleState = try c.decodeIfPresent(Bool.self, forKey: .followsVehicleState) ?? true
    }
    public func layoutSize(columns: Int = 2) -> ControlTileDimensions {
        if let customSize { return customSize.clamped }
        let count = min(3, max(1, columns)), span = tileSize.span(columns: min(3, max(1, columns)))
        return .init(width: span.width * 12 / count, height: span.height * 2)
    }
    public var sizeLabel: String { customSize.map { "自定义 · \($0.width)/12 宽" } ?? tileSize.title }
    public static let qqChargingPageAction = "page:qq_charge_schedule"
    public var opensQQChargeSchedule: Bool { action == Self.qqChargingPageAction }
    public var basicAction: VehicleAction? { action.hasPrefix("basic:") ? VehicleAction(rawValue: String(action.dropFirst(6))) : nil }
    public var supportsStateFollowing: Bool {
        guard let basicAction else { return false }
        return [.lock, .unlock, .airOn, .airOff, .engineStart, .engineStop, .windowOpen, .windowClose].contains(basicAction)
    }
    public var icon: String { basicAction?.icon ?? ControlLibrary.icon(action) }
}

public enum ControlLibrary {
    public static let stspActions: Set<String> = ["lock", "engine", "window", "tailgate", "air", "find_car", "sunroof", "charge_start_stop_control", "steering_wheel_control", "seat"]
    public static let dtspActions: Set<String> = ["lock", "engine", "window", "tailgate", "find_car", "air", "seat"]
    public static func stspFields(for action: String) -> Set<String> {
        if action == "seat" { return ControlParameterOptions.seatKeys(platform: "2") }
        return ["lock": ["lockType"], "engine": ["controlType"], "window": ["controlType"],
         "tailgate": ["controlType"], "air": ["airType", "airControlType", "temperature", "frontDefrosting"], "find_car": ["controlType"], "sunroof": ["controlType", "skylightType"], "charge_start_stop_control": ["controlType"], "steering_wheel_control": ["controlType", "level"]][action] ?? []
    }
    public static func definitions(for vehicle: Vehicle) -> [(String, ControlDefinition)] {
        guard !vehicle.isZhiyun && !vehicle.isQQ else { return [] }
        return ControlCatalog.definitions.merging(vehicle.isSTSP ? STSPFeatureOptions.definitions : [:]) { first, _ in first }.filter { (vehicle.isNTSP || (vehicle.isDTSP && dtspActions.contains($0.key)) || (vehicle.isSTSP && (stspActions.contains($0.key) || STSPFeatureOptions.feature($0.key) != nil))) && !(vehicle.isPureElectric && $0.key == "engine") }
            .sorted { $0.value.label.localizedStandardCompare($1.value.label) == .orderedAscending }
    }
    public static func definition(_ action: String) -> ControlDefinition? {
        STSPFeatureOptions.definitions[action] ?? ControlCatalog.definitions[action]
    }
    public static func allows(_ action: String, vehicle: Vehicle) -> Bool {
        if STSPFeatureOptions.feature(action) != nil { return vehicle.isSTSP }
        if vehicle.isQQ {
            if action == "qq:chargeSchedule" || action == ConfiguredControl.qqChargingPageAction { return true }
            guard action.hasPrefix("basic:"), let basic = VehicleAction(rawValue: String(action.dropFirst(6))) else { return false }
            return QQControlPolicy.actions.contains(basic)
        }
        if action.hasPrefix("basic:"), let basic = VehicleAction(rawValue: String(action.dropFirst(6))) {
            return vehicle.supportsRemoteControl && !(vehicle.isPureElectric && [.engineStart, .engineStop].contains(basic)) && !(vehicle.isZhiyun && [.tailgateOpen, .tailgateClose].contains(basic))
        }
        if vehicle.isZhiyun { return ["zhiyun:sunroofOpen", "zhiyun:sunroofVent", "zhiyun:sunroofClose", "zhiyun:trunkUnlock", "zhiyun:electricTailgateOpen", "zhiyun:electricTailgateClose"].contains(action) }
        return !(vehicle.isPureElectric && action == "engine") && ControlCatalog.definitions[action] != nil && (vehicle.isNTSP || (vehicle.isDTSP && dtspActions.contains(action)) || (vehicle.isSTSP && stspActions.contains(action)))
    }
    public static func title(_ action: String) -> String {
        let extras = [ConfiguredControl.qqChargingPageAction:"预约充电", "zhiyun:sunroofOpen":"打开天窗", "zhiyun:sunroofVent":"天窗通风", "zhiyun:sunroofClose":"关闭天窗", "zhiyun:trunkUnlock":"后备箱解锁", "zhiyun:electricTailgateOpen":"打开电动尾门", "zhiyun:electricTailgateClose":"关闭电动尾门"]
        return extras[action] ?? definition(action)?.label ?? action
    }
    public static func icon(_ action: String) -> String {
        if action.contains("charge") || action.contains("battery") || action == "voltage" { return "bolt.car" }
        if action.contains("seat") { return "chair.lounge.fill" }
        if action.contains("air") || action.contains("heat") || action.contains("cool") { return "fan.fill" }
        if action.contains("roof") || action.contains("window") { return "window.horizontal" }
        if action.contains("ota") { return "arrow.down.circle" }
        return "car.side"
    }
    public static func validate(_ control: ConfiguredControl, vehicle: Vehicle) throws {
        guard allows(control.action, vehicle: vehicle) else { throw CheryError.unsupported }
        guard !control.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, control.title.count <= 30,
              control.parameters.count <= 50,
              (try JSON.object(control.parameters).compact()).utf8.count <= 65536,
              Set(control.parameters.keys).isDisjoint(with: ["vin", "seq", "clientType", "userId", "path"]) else { throw CheryError.invalidInput }
        if control.opensQQChargeSchedule {
            guard control.parameters.isEmpty else { throw CheryError.invalidInput }
            return
        }
        if vehicle.isQQ && control.action == "qq:chargeSchedule" {
            _ = try QQChargePlan(parameters: control.parameters); return
        }
        if control.basicAction != nil || vehicle.isZhiyun {
            guard control.parameters.isEmpty else { throw CheryError.invalidInput }; return
        }
        if let feature = STSPFeatureOptions.feature(control.action) {
            _ = try STSPFeatures.command(feature, parameters: STSPFeatureOptions.normalized(control.parameters, action: control.action))
            return
        }
        if vehicle.isSTSP {
            guard Set(control.parameters.keys).isSubset(of: stspFields(for: control.action)) else { throw CheryError.invalidInput }
        }
        guard let spec = ControlCatalog.definitions[control.action] else { throw CheryError.unsupported }
        guard Set(control.parameters.keys).isSubset(of: Set(spec.fields.keys)) else { throw CheryError.invalidInput }
        for (key, field) in spec.fields where field.required && spec.constants[key] == nil {
            guard control.parameters[key] != nil else { throw VehicleShortcutError("请填写「\(key)」") }
        }
        _ = try ControlCatalog.validatedParameters(action: control.action, parameters: control.parameters, platform: vehicle.protocolPlatform)
        if !spec.fields.isEmpty && spec.constants.isEmpty && control.parameters.isEmpty {
            throw VehicleShortcutError("请先配置操作参数。")
        }
    }
}

public struct ControlAreaStore {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(_ car: Vehicle) -> String { "chery.controlArea.v1." + car.platform + "." + car.controlID }
    public func load(for car: Vehicle) -> [ConfiguredControl] {
        if let data = defaults.data(forKey: key(car)), let decoded = try? JSONDecoder().decode([ConfiguredControl].self, from: data), decoded.count <= 60 {
            let permitted = decoded.filter { ControlLibrary.allows($0.action, vehicle: car) }
            guard !defaults.bool(forKey: key(car) + ".independentSizes") else { return permitted }
            let migrated = preserveLegacySizes(permitted, car: car)
            if let bytes = try? JSONEncoder().encode(migrated) {
                defaults.set(bytes, forKey: key(car))
                defaults.set(true, forKey: key(car) + ".independentSizes")
            }
            return migrated
        }
        let initial = VehicleAction.allCases.filter { ControlLibrary.allows("basic:" + $0.rawValue, vehicle: car) }.map {
            ConfiguredControl(title: $0.title, action: "basic:" + $0.rawValue)
        }
        return preserveLegacySizes(initial, car: car)
    }
    public func save(_ controls: [ConfiguredControl], for car: Vehicle) throws {
        guard controls.count <= 60, Set(controls.map(\.id)).count == controls.count else { throw CheryError.invalidInput }
        let automatic = defaults.object(forKey: "chery.controlArea.autoFill." + car.platform + "." + car.controlID) as? Bool ?? true
        if !automatic && !ControlFreeLayout.valid(controls) { throw VehicleShortcutError("卡片位置重叠，请先移动或缩小卡片。") }
        for item in controls {
            try ControlLibrary.validate(item, vehicle: car)
            // Never persist control credentials or a glovebox password in UserDefaults.
            guard !item.parameters.keys.contains(where: { $0.lowercased().contains("password") || $0.lowercased().contains("token") }) else {
                throw VehicleShortcutError("含密码的操作只能临时执行，不能保存到功能区。")
            }
        }
        defaults.set(try JSONEncoder().encode(controls), forKey: key(car))
        defaults.set(true, forKey: key(car) + ".independentSizes")
    }
    private func preserveLegacySizes(_ controls: [ConfiguredControl], car: Vehicle) -> [ConfiguredControl] {
        let legacy = defaults.integer(forKey: "chery.controlArea.columns." + car.platform + "." + car.controlID)
        guard (1...3).contains(legacy) else { return controls }
        return controls.map { item in
            var item = item
            if item.customSize == nil { item.customSize = item.layoutSize(columns: legacy) }
            return item
        }
    }
    public func reset(for car: Vehicle) {
        defaults.removeObject(forKey: key(car))
        defaults.removeObject(forKey: key(car) + ".independentSizes")
        defaults.removeObject(forKey: "chery.controlArea.columns." + car.platform + "." + car.controlID)
    }
}

public enum VehicleDataLibrary {
    public static let paths: [String: String] = [
        "charge": "/asd/v1/vehicle/charge", "driveRecords": "/asd/v1/vehicle/drive/record",
        "driveDay": "/asd/v1/vehicle/drive/record/day", "driveLast": "/asd/v1/vehicle/drive/record/last",
        "driveDetail": "/asd/v1/vehicle/drive/record/last/detail", "driveState": "/asd/v1/vehicle/drive/record/state",
        "inspection": "/asd/v1/vehicle/inspection", "location": "/asd/v1/vehicle/location",
        "theft": "/asd/v1/vehicle/theft", "travel": "/asd/v1/vehicle/travel"
    ]
    public static let titles = ["scenes":"车辆场景", "state":"完整车况", "permissions":"车辆权限", "charge":"充电信息", "driveRecords":"行程记录", "driveDay":"每日行程", "driveLast":"最近行程", "driveDetail":"最近行程详情", "driveState":"行程状态", "inspection":"车辆检测报告", "location":"最近车辆位置", "theft":"防盗信息", "travel":"出行信息"]
    public static func keys(for car: Vehicle) -> [String] {
        if car.isJetour { return car.isSTSP ? ["state", "permissions", "scenes", "location"] : ["state", "location"] }
        if car.isQQ { return ["state", "charge"] }
        if car.isNTSP { return titles.keys.sorted() }
        if car.platform == "1" { return ["state", "permissions", "driveState", "driveLast", "driveDetail"] }
        return car.supportsRemoteControl ? ["state", "permissions"] : []
    }
}
