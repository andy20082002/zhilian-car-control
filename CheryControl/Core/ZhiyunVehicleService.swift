import CheryVehicleSDK
import Foundation

public protocol ZhiyunCredentialStore: Sendable {
    func loadSession() throws -> ZhiyunSession?
    func saveSession(_ value: ZhiyunSession) throws
    func loadTicket() throws -> CommandTicket?
    func saveTicket(_ value: CommandTicket) throws
    func clearTicket() throws
}
public struct SecureZhiyunStore: ZhiyunCredentialStore {
    public init() {}
    public func loadSession() throws -> ZhiyunSession? { try KeychainStore.loadZhiyunSession() }
    public func saveSession(_ value: ZhiyunSession) throws { try KeychainStore.saveZhiyunSession(value) }
    public func loadTicket() throws -> CommandTicket? { try KeychainStore.loadZhiyunTicket() }
    public func saveTicket(_ value: CommandTicket) throws { try KeychainStore.saveZhiyunTicket(value) }
    public func clearTicket() throws { try KeychainStore.clearZhiyunTicket() }
}

/// Separate session, persistent device identity, journal, and no control retry.
public actor ZhiyunVehicleService: VehicleServing {
    private let store: any ZhiyunCredentialStore
    private var client: ZhiyunClient
    private let transport: any HTTPTransport
    private var pending: CommandTicket?
    private var active = false
    private var cars: [String: JSON] = [:]
    public init(store: any ZhiyunCredentialStore = SecureZhiyunStore(), transport: any HTTPTransport = URLSessionTransport()) throws {
        self.store = store; self.transport = DiagnosticTransport(base: transport)
        let session = try store.loadSession() ?? ZhiyunSession()
        // Save device identity before ANY login request; never regenerate on logout.
        try store.saveSession(session)
        pending = try store.loadTicket()
        client = ZhiyunClient(session: session, transport: self.transport)
    }
    public func pendingCommand() -> CommandTicket? { pending }
    public func restore() async throws -> Bool {
        try await operation {
            if let pending, !pending.seq.isEmpty { try await client.restoreTicket(Self.sdkTicket(pending)) }
            return !(await client.exportSession()).globalID.isEmpty
        }
    }
    private func operation<T>(_ work: () async throws -> T) async throws -> T {
        guard !active else { throw CheryError.busy }
        active = true; defer { active = false }
        do {
            let result = try await work()
            try store.saveSession(await client.exportSession())
            return result
        } catch {
            let expired: Bool
            if case ZhiyunError.service(let code, _) = error { expired = code == "0406" }
            else { expired = error is SessionExpiredError || SessionExpiredError.matches(error) }
            if expired {
                let old = await client.exportSession()
                let cleared = ZhiyunSession(deviceID: old.deviceID)
                var saved = true
                do { try store.saveSession(cleared) } catch { saved = false }
                client = ZhiyunClient(session: cleared, transport: transport)
                if let pending, !pending.seq.isEmpty { try? await client.restoreTicket(Self.sdkTicket(pending)) }
                throw SessionExpiredError(credentialsCleared: saved)
            }
            try? store.saveSession(await client.exportSession())
            throw error
        }
    }
    public func login(phone: String, password: String) async throws { throw VehicleShortcutError("智云互联请使用短信验证码登录。") }
    public func sendSMSCode(phone: String, slideVerifyParam: JSON = .null) async throws -> JSON {
        try await operation { try await client.sendLoginCode(phone: phone); return .null }
    }
    public func sendDeviceCode(phone: String) async throws {
        try await operation { try await client.sendDeviceCode(phone: phone) }
    }
    public func verifyDevice(phone: String, code: String) async throws {
        try await operation { try await client.verifyDevice(phone: phone, code: code) }
    }
    public func loginSMS(phone: String, code: String) async throws {
        try await operation { try await client.login(phone: phone, code: code) }
    }
    private func fetchVehicles() async throws -> [Vehicle] {
        let list = try await client.vehicles()
        cars = Dictionary(list.map { ($0["vin"].text, $0) }, uniquingKeysWith: { _, newest in newest })
        return try list.map {
            let name = [$0["vehicleName"].text, $0["carName"].text, $0["modelName"].text, $0["typeDesc"].text].first { !$0.isEmpty } ?? "我的智云车辆"
            var vehicle = try Vehicle(vin: $0["vin"].text, name: name, platform: "zhiyun")
            vehicle.powertrain = try VehicleCapabilities.profile($0, protocolName: "zhiyun0300")["powertrain"].text
            return vehicle
        }
    }
    public func vehicles() async throws -> [Vehicle] { try await operation { try await fetchVehicles() } }
    public func state(vin: String) async throws -> VehicleSnapshot {
        try await operation {
            guard try await fetchVehicles().contains(where: { $0.vin == vin }) else { throw CheryError.invalidInput }
            let state = try await client.vehicleState(vin: vin)
            guard state["vin"].text == vin else { throw CheryError.protocolError }
            return VehicleSnapshot(zhiyun: state)
        }
    }
    public func location(vin: String) async throws -> VehicleCoordinate {
        try await operation {
            guard try await fetchVehicles().contains(where: { $0.vin == vin }) else { throw CheryError.invalidInput }
            let value = try await client.vehicleState(vin: vin)
            guard value["vin"].text == vin else { throw CheryError.protocolError }
            return try VehicleCoordinate(json: value, expectedVIN: vin)
        }
    }
    public func readData(_ key: String, parameters: [String: JSON], vin: String) async throws -> JSON {
        try await operation {
            guard parameters.isEmpty, try await fetchVehicles().contains(where: { $0.vin == vin }) else { throw CheryError.invalidInput }
            if key == "state" {
                let value = try await client.vehicleState(vin: vin)
                guard value["vin"].text == vin else { throw CheryError.protocolError }
                return value
            }
            if key == "permissions" { return try await client.permissions(vin: vin) }
            throw CheryError.unsupported
        }
    }
    public func submit(_ action: VehicleAction, vin: String, airTemp: Int = 24, airMinutes: Int = 10) async throws -> CommandTicket {
        if action == .tailgateOpen || action == .tailgateClose {
            let permissions = try? await client.permissions(vin: vin)
            let hasElectric = (try? permissions.flatMap { try VehicleCapabilities.zhiyunPermission($0, path: ["2", "207", action == .tailgateOpen ? "20701" : "20702"]) }) == true
            if hasElectric {
                let ctrlAction = action == .tailgateOpen ? "zhiyun:electricTailgateOpen" : "zhiyun:electricTailgateClose"
                let title = action == .tailgateOpen ? "打开电动尾门" : "关闭电动尾门"
                return try await submitConfigured(ConfiguredControl(title: title, action: ctrlAction, parameters: [:]), vin: vin)
            }
            if action == .tailgateOpen {
                return try await submitConfigured(
                    ConfiguredControl(title: "后备箱解锁", action: "zhiyun:trunkUnlock", parameters: [:]),
                    vin: vin
                )
            }
            throw VehicleShortcutError("当前车辆权限列表未开通电动尾门，仅支持后备箱解锁。")
        }
        return try await submitProtected(action: action.rawValue, vin: vin) { car in
            try Self.command(action, car: car, temperature: airTemp, minutes: airMinutes)
        }
    }
    public func submitConfigured(_ control: ConfiguredControl, vin: String) async throws -> CommandTicket {
        try await submitProtected(action: control.action, vin: vin) { car in
            let vehicle = try Vehicle(vin: vin, name: "", platform: "zhiyun")
            try ControlLibrary.validate(control, vehicle: vehicle)
            let path: [String]?
            let command: ZhiyunCommand
            let denyMessage: String
            switch control.action {
            case "zhiyun:trunkUnlock":
                path = ["2", "205", "20502"]; command = .trunkUnlock
                denyMessage = "服务端未确认后备箱解锁权限，未发送控制。"
            case "zhiyun:electricTailgateOpen":
                path = ["2", "207", "20701"]; command = .electricTailgateOpen
                denyMessage = "服务端未确认电动尾门权限，未发送控制。"
            case "zhiyun:electricTailgateClose":
                path = ["2", "207", "20702"]; command = .electricTailgateClose
                denyMessage = "服务端未确认电动尾门权限，未发送控制。"
            case "zhiyun:sunroofOpen":
                path = ["2", "209"]; command = .sunroofOpen
                denyMessage = "服务端未确认天窗控制权限，未发送控制。"
            case "zhiyun:sunroofVent":
                path = ["2", "209"]; command = .sunroofVent
                denyMessage = "服务端未确认天窗控制权限，未发送控制。"
            case "zhiyun:sunroofClose":
                path = ["2", "209"]; command = .sunroofClose
                denyMessage = "服务端未确认天窗控制权限，未发送控制。"
            default: throw CheryError.unsupported
            }
            if let path {
                let permissions = try await client.permissions(vin: vin)
                guard try VehicleCapabilities.zhiyunPermission(permissions, path: path) == true else {
                    throw VehicleShortcutError(denyMessage)
                }
            }
            if control.action.hasPrefix("zhiyun:sunroof"), !["0", "1"].contains(car["sunroofType"].text) {
                throw VehicleShortcutError("该车缺少有效天窗类型，未发送控制。")
            }
            return command
        }
    }
    private func submitProtected(action: String, vin: String, command: (JSON) async throws -> ZhiyunCommand) async throws -> CommandTicket {
        try await operation {
            guard pending == nil else { throw CheryError.busy }
            guard try await fetchVehicles().contains(where: { $0.vin == vin }), let car = cars[vin] else { throw CheryError.invalidInput }
            let command = try await command(car)
            let marker = CommandTicket(vin: vin, seq: "", action: action, accepted: false, platform: 2)
            try store.saveTicket(marker); pending = marker
            do {
                let accepted = try await client.submit(command, vin: vin, credential: .nativePasswordless, sunroofType: action.hasPrefix("zhiyun:sunroof") ? Int(car["sunroofType"].text) : nil)
                let ticket = CommandTicket(vin: vin, seq: accepted.sequence, action: action, platform: 2)
                pending = ticket
                try store.saveTicket(ticket)
                return ticket
            } catch {
                if case ZhiyunError.service = error { try store.clearTicket(); pending = nil }
                throw error
            }
        }
    }
    static func command(_ action: VehicleAction, car: JSON, temperature: Int, minutes: Int) throws -> ZhiyunCommand {
        if car["engineType"].text == "1" && [.engineStart, .engineStop].contains(action) {
            throw VehicleShortcutError("纯电车型不支持燃油发动机启停。")
        }
        switch action {
        case .lock: return .lock
        case .unlock: return .unlock
        case .findCar: return .findCar
        case .engineStart: return .engineStart(minutes: 15)
        case .engineStop: return .engineStop
        case .windowClose: return .windowClose
        case .windowOpen: return .windowOpen
        case .windowVent: return .windowVent
        case .tailgateOpen, .tailgateClose:
            throw VehicleShortcutError("智云电动尾门尚需核实车辆配置，当前入口暂不开放。")
        case .airOn, .airOff:
            guard car["airType"].text == "1" else { throw VehicleShortcutError("该车未返回已验证的空调类型，暂不能发送空调控制。") }
            if action == .airOff { return .airOff(airType: 1) }
            guard (16...30).contains(temperature), [5, 10, 15].contains(minutes) else {
                throw VehicleShortcutError("智云空调时长仅支持 5、10、15 分钟，温度支持 16～30℃。")
            }
            return .airOn(temperature: temperature, minutes: minutes, airType: 1)
        }
    }
    private static func sdkTicket(_ ticket: CommandTicket) -> ZhiyunTicket {
        let instruction: String
        if ticket.action == "zhiyun:trunkUnlock" { return ZhiyunTicket(vin: ticket.vin, sequence: ticket.seq, instruction: "1106") }
        if ticket.action.hasPrefix("zhiyun:electricTailgate") { return ZhiyunTicket(vin: ticket.vin, sequence: ticket.seq, instruction: "1108") }
        if ticket.action.hasPrefix("zhiyun:sunroof") { return ZhiyunTicket(vin: ticket.vin, sequence: ticket.seq, instruction: "1109") }
        switch VehicleAction(rawValue: ticket.action) {
        case .lock, .unlock: instruction = "1104"
        case .findCar: instruction = "1101"
        case .engineStart, .engineStop: instruction = "1103"
        case .airOn, .airOff: instruction = "1105"
        case .windowOpen, .windowClose, .windowVent: instruction = "1107"
        default: instruction = ""
        }
        return ZhiyunTicket(vin: ticket.vin, sequence: ticket.seq, instruction: instruction)
    }
    public func result(wait: Bool, timeout: TimeInterval = 50, interval: TimeInterval = 3) async throws -> CommandResult {
        try await operation {
            guard let ticket = pending else { throw CheryError.invalidInput }
            guard !ticket.seq.isEmpty else { throw PendingReceiptUnavailable() }
            let value = try await (wait ? client.waitForReceipt(Self.sdkTicket(ticket), deadline: timeout, interval: interval) : client.receipt(Self.sdkTicket(ticket)))
            switch value.status {
            case .succeeded, .failed:
                try store.clearTicket(); pending = nil
                return CommandResult(value.status == .succeeded ? "success" : "failed", value.result, message: value.message)
            case .requiresVehicleConfirmation:
                return CommandResult("pending", value.result, message: "需核实车辆实际状态，不能判定成功。" + value.message)
            case .pending: return CommandResult("pending", value.result, message: value.message)
            }
        }
    }
    public func dismissPendingCommand(expectedSequence: String) async throws {
        guard !active else { throw CheryError.busy }
        guard pending?.seq == expectedSequence else { throw CheryError.invalidInput }
        active = true; defer { active = false }
        try store.clearTicket(); pending = nil
        try await client.acknowledgeVehicleChecked()
    }
    public func logout() async throws {
        guard !active else { throw CheryError.busy }
        active = true; defer { active = false }
        let old = await client.exportSession()
        let cleared = ZhiyunSession(deviceID: old.deviceID)
        try store.saveSession(cleared)
        client = ZhiyunClient(session: cleared, transport: transport)
        if let pending, !pending.seq.isEmpty { try await client.restoreTicket(Self.sdkTicket(pending)) }
        cars = [:]
    }
    #if DEBUG
    public func inspectPlatformCredentials() async throws -> [String: Bool] {
        ["zhiyun_session_present": !(await client.exportSession()).globalID.isEmpty]
    }
    #endif
}
