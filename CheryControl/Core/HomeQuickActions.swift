import Foundation

public struct HomeQuickAction: Codable, Identifiable, Equatable, Sendable {
    public static let typePrefix = "cn.local.CheryControl.home-action."
    public var id: UUID
    public var title: String
    public var vehicleID: String
    public var vehicleName: String
    public var providerRaw: String
    public var actionRaw: String
    public var temperature: Int
    public var minutes: Int
    public init(id: UUID = UUID(), title: String, vehicle: Vehicle, provider: VehicleProvider, action: VehicleAction, temperature: Int = 24, minutes: Int = 10) {
        self.id = id; self.title = title; vehicleID = vehicle.controlID; vehicleName = vehicle.name
        providerRaw = provider.rawValue; actionRaw = action.rawValue; self.temperature = vehicle.isQQ ? 25 : temperature; self.minutes = vehicle.isQQ ? 5 : minutes
    }
    public var displayVehicleName: String {
        VehicleAliases().name(vin: String(vehicleID.suffix(17)), fallback: vehicleName)
    }
    public var action: VehicleAction? { VehicleAction(rawValue: actionRaw) }
    public var provider: VehicleProvider? { VehicleProvider(rawValue: providerRaw) }
    public var shortcutType: String { Self.typePrefix + id.uuidString }
    public static func identifier(from type: String) -> UUID? {
        guard type.hasPrefix(typePrefix) else { return nil }
        return UUID(uuidString: String(type.dropFirst(typePrefix.count)))
    }
    public func validate() throws {
        guard let action, let provider, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 30 else {
            throw VehicleShortcutError("桌面操作配置无效，请重新选择操作。")
        }
        let prefix = provider == .jetour ? "jetour:" : (provider == .qq ? "qq:" : "zhiyun:")
        let vin = provider != .chery && vehicleID.hasPrefix(prefix) ? String(vehicleID.dropFirst(prefix.count)) : vehicleID
        let vehicle = try Vehicle(vin: vin, name: vehicleName, platform: provider == .jetour ? "jetour" : (provider == .qq ? "qq" : (provider == .zhiyun ? "zhiyun" : "0")))
        guard vehicle.controlID == vehicleID, ControlLibrary.allows("basic:" + action.rawValue, vehicle: vehicle) else { throw VehicleShortcutError("桌面操作的车辆与服务不匹配。") }
        try VehicleShortcutPolicy.validate(temperature: temperature, minutes: minutes)
        if provider == .qq { _ = try QQControlPolicy.action(action, temperature: temperature, minutes: minutes) }
        if provider == .zhiyun && action == .airOn && ![5, 10, 15].contains(minutes) { throw VehicleShortcutError("智云空调时长仅支持 5、10、15 分钟。") }
    }
}

public struct HomeQuickActionStore {
    private let defaults: UserDefaults
    private let key = "chery.homeQuickActions.v1"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var enabled: Bool { defaults.object(forKey: key + ".enabled") as? Bool ?? true }
    public func setEnabled(_ enabled: Bool) { defaults.set(enabled, forKey: key + ".enabled") }
    public var showsVehicleName: Bool { defaults.object(forKey: key + ".showsVehicleName") as? Bool ?? true }
    public func setShowsVehicleName(_ value: Bool) { defaults.set(value, forKey: key + ".showsVehicleName") }
    public func subtitle(for entry: HomeQuickAction, currentName: String? = nil) -> String {
        var parts = [String(entry.vehicleID.suffix(4)), entry.provider?.title ?? ""]
        if showsVehicleName { parts.insert(currentName ?? entry.displayVehicleName, at: 0) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    public var hasConfiguration: Bool { defaults.data(forKey: key) != nil }
    public func load() -> [HomeQuickAction] {
        guard let data = defaults.data(forKey: key), let items = try? JSONDecoder().decode([HomeQuickAction].self, from: data), items.count <= 4,
              Set(items.map(\.id)).count == items.count else { return [] }
        return items.filter { (try? $0.validate()) != nil }
    }
    public func save(_ items: [HomeQuickAction]) throws {
        guard items.count <= 4, Set(items.map(\.id)).count == items.count else { throw VehicleShortcutError("桌面快捷操作最多保存 4 项。") }
        for item in items { try item.validate() }
        defaults.set(try JSONEncoder().encode(items), forKey: key)
    }
    public func resolve(type: String) -> HomeQuickAction? {
        guard enabled, let id = HomeQuickAction.identifier(from: type) else { return nil }
        return load().first { $0.id == id }
    }
    public static func recommended(vehicle: Vehicle, provider: VehicleProvider) -> [HomeQuickAction] {
        let actions: [VehicleAction] = [.lock, .airOn, .findCar, .windowClose]
        return actions.filter { ControlLibrary.allows("basic:" + $0.rawValue, vehicle: vehicle) }.map {
            HomeQuickAction(title: $0.title, vehicle: vehicle, provider: provider, action: $0)
        }
    }
}
