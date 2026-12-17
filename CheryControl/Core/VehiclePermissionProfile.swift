import CheryVehicleSDK

/// A missing or failed permissions response never grants a restricted control.
public struct VehiclePermissionProfile: Equatable, Sendable {
    public var trunkUnlock: Bool?
    public var tailgateOpen: Bool?
    public var tailgateClose: Bool?
    public var sunroof: Bool?
    public init() {}
    public init(body: JSON, vehicle: Vehicle) {
        if vehicle.isZhiyun {
            trunkUnlock = try? VehicleCapabilities.zhiyunPermission(body, path: ["2", "205", "20502"])
            tailgateOpen = try? VehicleCapabilities.zhiyunPermission(body, path: ["2", "207", "20701"])
            tailgateClose = try? VehicleCapabilities.zhiyunPermission(body, path: ["2", "207", "20702"])
            sunroof = try? VehicleCapabilities.zhiyunPermission(body, path: ["2", "209"])
        } else if vehicle.isSTSP {
            if let funs = body["funs"].array, !funs.isEmpty {
                let codes = Set(funs.map { $0["cmdCode"].text }.filter { !$0.isEmpty })
                if !codes.isEmpty {
                    tailgateOpen = codes.contains("00717"); tailgateClose = tailgateOpen
                    sunroof = codes.contains("00714")
                }
            }
        } else {
            trunkUnlock = try? VehicleCapabilities.cheryPermissionListed(body, id: "20502")
            tailgateOpen = try? VehicleCapabilities.cheryPermissionListed(body, id: "20701")
            tailgateClose = try? VehicleCapabilities.cheryPermissionListed(body, id: "20702")
            sunroof = try? VehicleCapabilities.cheryPermissionListed(body, id: "209")
        }
    }
    public func allows(_ action: String, vehicle: Vehicle) -> Bool {
        switch action {
        case "zhiyun:trunkUnlock": return trunkUnlock == true
        case "zhiyun:electricTailgateOpen": return tailgateOpen == true
        case "zhiyun:electricTailgateClose": return tailgateClose == true
        case "zhiyun:sunroofOpen", "zhiyun:sunroofVent", "zhiyun:sunroofClose": return sunroof == true
        case "basic:tailgateOpen": return vehicle.isZhiyun ? tailgateOpen == true || trunkUnlock == true : tailgateOpen != false
        case "basic:tailgateClose": return vehicle.isZhiyun ? tailgateClose == true : tailgateClose != false
        case "tailgate": return tailgateOpen != false || tailgateClose != false
        case "sunroof": return sunroof != false
        default: return true
        }
    }
}
