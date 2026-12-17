import CheryVehicleSDK
import Foundation

public enum VehicleProvider: String, CaseIterable, Sendable {
    case chery, zhiyun, qq, jetour
    public var title: String {
        switch self { case .chery: return "奇瑞汽车"; case .zhiyun: return "智云互联"; case .qq: return "奇瑞 QQ"; case .jetour: return "捷途汽车" }
    }
}

public protocol VehicleServing: Actor {
    func restore() async throws -> Bool
    func pendingCommand() async -> CommandTicket?
    func imageChallenge(phone: String) async throws -> String
    func addManualVehicle(vin: String) async throws
    func login(phone: String, password: String) async throws
    func sendSMSCode(phone: String, slideVerifyParam: JSON) async throws -> JSON
    func sendSMSCode(phone: String, slider: SliderSession) async throws -> JSON
    func loginSMS(phone: String, code: String) async throws
    func sendDeviceCode(phone: String) async throws
    func verifyDevice(phone: String, code: String) async throws
    func vehicles() async throws -> [Vehicle]
    func state(vin: String) async throws -> VehicleSnapshot
    func location(vin: String) async throws -> VehicleCoordinate
    func submit(_ action: VehicleAction, vin: String, airTemp: Int, airMinutes: Int) async throws -> CommandTicket
    func readData(_ key: String, parameters: [String: JSON], vin: String) async throws -> JSON
    func submitConfigured(_ control: ConfiguredControl, vin: String) async throws -> CommandTicket
    func result(wait: Bool, timeout: TimeInterval, interval: TimeInterval) async throws -> CommandResult
    func dismissPendingCommand(expectedSequence: String) async throws
    func logout() async throws
    #if DEBUG
    func inspectPlatformCredentials() async throws -> [String: Bool]
    #endif
}
public extension VehicleServing {
    func imageChallenge(phone: String) async throws -> String { throw CheryError.unsupported }
    func addManualVehicle(vin: String) async throws { throw CheryError.unsupported }
    func readData(_ key: String, parameters: [String: JSON], vin: String) async throws -> JSON { throw CheryError.unsupported }
    func submitConfigured(_ control: ConfiguredControl, vin: String) async throws -> CommandTicket { throw CheryError.unsupported }
    func sendSMSCode(phone: String, slider: SliderSession) async throws -> JSON { throw CheryError.unsupported }
    func sendSMSCode(phone: String) async throws -> JSON { try await sendSMSCode(phone: phone, slideVerifyParam: .null) }
    func result(wait: Bool) async throws -> CommandResult { try await result(wait: wait, timeout: 50, interval: 3) }
    func sendDeviceCode(phone: String) async throws { throw CheryError.unsupported }
    func verifyDevice(phone: String, code: String) async throws { throw CheryError.unsupported }
}
extension VehicleService: VehicleServing {}
