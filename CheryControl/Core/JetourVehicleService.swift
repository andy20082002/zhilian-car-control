import Foundation
import CheryVehicleSDK

public protocol JetourCredentialStore: Sendable {
    func loadSession() throws -> JSON?
    func saveSession(_ session: JSON) throws
    func loadTicket() throws -> CommandTicket?
    func saveTicket(_ ticket: CommandTicket) throws
    func clearTicket() throws
    func loadControlCode(vin: String) throws -> String?
}
public extension JetourCredentialStore {
    func loadControlCode(vin: String) throws -> String? { nil }
}
public struct SecureJetourStore: JetourCredentialStore {
    public init() {}
    public func loadSession() throws -> JSON? { try KeychainStore.loadJetourSession() }
    public func saveSession(_ value: JSON) throws { try KeychainStore.saveJetourSession(value) }
    public func loadTicket() throws -> CommandTicket? { try KeychainStore.loadJetourTicket() }
    public func saveTicket(_ value: CommandTicket) throws { try KeychainStore.saveJetourTicket(value) }
    public func clearTicket() throws { try KeychainStore.clearJetourTicket() }
    public func loadControlCode(vin: String) throws -> String? { try KeychainStore.loadJetourControlCode(vin: vin) }
}

/// Durable before-POST journal; a failed write prevents sending, a failed receipt leaves it intact.
private final class JetourCommandJournal: @unchecked Sendable {
    private let lock = NSLock()
    private let store: any JetourCredentialStore
    private var value: CommandTicket?
    init(store: any JetourCredentialStore) throws { self.store = store; value = try store.loadTicket() }
    var current: CommandTicket? { lock.withLock { value } }
    func save(_ ticket: CommandTicket) throws {
        try lock.withLock {
            if !ticket.seq.isEmpty { value = ticket } // Retain a known receipt even if durable storage fails.
            try store.saveTicket(ticket); value = ticket
        }
    }
    func clear() throws { try lock.withLock { try store.clearTicket(); value = nil } }
}

public struct JetourEmptyStateResponse: LocalizedError, Sendable {
    public let httpStatus: Int
    public init(httpStatus: Int) { self.httpStatus = httpStatus }
    public var errorDescription: String? {
        "捷途服务器未返回车况数据，请稍后刷新。若持续出现，可导出诊断日志反馈。"
    }
}

public struct JetourVehicleNotRegistered: LocalizedError, Sendable {
    public init() {}
    public var errorDescription: String? {
        "这辆车已在账号中绑定，但当前捷途车况服务返回“车辆不存在”，暂时无法读取车况。需进一步核对该车型的查询服务适配。"
    }
}

/// The SDK uses the same authentication error for HTTP 401 and a revoked VIN.
/// Observe HTTP status so a single removed vehicle cannot log out the whole account.
private final class JetourAuthTransport: HTTPTransport, @unchecked Sendable {
    private let base: any HTTPTransport
    private let lock = NSLock()
    private var rejected: UInt64 = 0
    init(_ base: any HTTPTransport) { self.base = base }
    var rejectionCount: UInt64 { lock.withLock { rejected } }
    func request(method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval) async throws -> HTTPResponse {
        let response = try await base.request(method: method, url: url, headers: headers, body: body, timeout: timeout)
        if response.status == 401 { lock.withLock { rejected &+= 1 } }
        if (200..<300).contains(response.status), url.path == "/app-vehicle/v2/appVehicle/queryVehStatusEV",
           response.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw JetourEmptyStateResponse(httpStatus: response.status)
        }
        return response
    }
}

public actor JetourVehicleService: VehicleServing {
    private let store: any JetourCredentialStore
    private let transport: JetourAuthTransport
    private let configuration: JSON?
    private let account: JetourAccountClient
    private let journal: JetourCommandJournal
    private var session: JSON
    private var client: JetourSTSPClient?
    private var active = false
    #if DEBUG
    private var inspectedQueryVINs: Set<String> = []
    #endif

    public init(store: any JetourCredentialStore = SecureJetourStore(), transport: any HTTPTransport = URLSessionTransport(), configuration: JSON? = nil) throws {
        self.configuration = configuration
        self.store = store
        // Reuse the existing user-controlled diagnostic/redaction policy.
        let observed = JetourAuthTransport(DiagnosticTransport(base: transport))
        self.transport = observed
        let saved = try store.loadSession() ?? .object(["device_id": .string(UUID().uuidString)])
        let device = saved["device_id"].text
        account = try JetourAccountClient(deviceId: device, transport: observed, profile: "app")
        try store.saveSession(saved) // Persist identity before the first network request.
        session = saved
        journal = try JetourCommandJournal(store: store)
        if !saved["sdk_token"].text.isEmpty { client = try JetourSTSPClient.fromSession(saved, transport: observed, configuration: configuration) }
    }
    public func restore() -> Bool { client != nil }
    public func pendingCommand() -> CommandTicket? { journal.current }
    private func operation<T>(requiresSession: Bool = true, _ work: () async throws -> T) async throws -> T {
        guard !active else { throw CheryError.busy }
        if requiresSession, client == nil { throw SessionExpiredError() }
        active = true; defer { active = false }
        let beforeAuthFailures = transport.rejectionCount
        do { return try await work() }
        catch {
            // Only an explicit authentication failure expires credentials, never an arbitrary 400.
            let http401: Bool
            if case CheryError.http(401) = error { http401 = true } else { http401 = false }
            let auth = http401 || transport.rejectionCount != beforeAuthFailures || (error as? STSPError)?.code == "401"
            if requiresSession && auth {
                let empty = JSON.object(["device_id": session["device_id"]])
                var cleared = true
                do { try store.saveSession(empty) } catch { cleared = false }
                session = empty; client = nil
                throw SessionExpiredError(credentialsCleared: cleared)
            }
            if case CheryError.authentication = error {
                throw VehicleShortcutError("该车辆不在当前捷途账号授权列表中，请刷新车辆列表。")
            }
            throw error
        }
    }
    private func establish(_ value: JSON) throws {
        let next = try JetourSTSPClient.fromSession(value, transport: transport, configuration: configuration)
        try store.saveSession(value)
        session = value; client = next
    }
    public func login(phone: String, password: String) async throws {
        try await operation(requiresSession: false) { try establish(await account.login(phone: phone, password: password)) }
    }
    public func loginSMS(phone: String, code: String) async throws {
        try await operation(requiresSession: false) { try establish(await account.loginSMS(phone: phone, code: code)) }
    }
    public func sendSMSCode(phone: String, slideVerifyParam: JSON) async throws -> JSON {
        try await operation(requiresSession: false) { try await account.sendSMS(phone: phone, slideVerifyParam: slideVerifyParam); return .null }
    }
    private func requireClient() throws -> JetourSTSPClient {
        guard let client else { throw SessionExpiredError() }; return client
    }
    static func vehicle(_ row: JSON) throws -> Vehicle {
        let name = ["vehicleName", "carName", "modelName", "seriesName"].map { row[$0].text }.first { !$0.isEmpty } ?? "我的捷途"
        var car = try Vehicle(vin: row["vin"].text, name: name, platform: row["platform"].text == "0" ? "jetour_ntsp" : "jetour")
        car.sunroofType = ["0", "1"].contains(row["sunroofType"].text) ? row["sunroofType"].text : nil
        // No unverified Chery powerType/engineType enumeration is applied to Jetour.
        if ["fuel", "hybrid", "electric"].contains(row["powertrain"].text) { car.powertrain = row["powertrain"].text }
        return car
    }
    public func vehicles() async throws -> [Vehicle] {
        try await operation {
            let rows = try await requireClient().vehicles()
            #if DEBUG
            for row in rows {
                let inspectedVIN = row["vin"].text
                if ProcessInfo.processInfo.arguments.contains("--inspect-jetour-query"), !inspectedQueryVINs.contains(inspectedVIN) {
                    inspectedQueryVINs.insert(inspectedVIN)
                    do {
                        let permissions = try await requireClient().permissions(vin: inspectedVIN)
                        DiagnosticLog.shared.record("jetour.query_capabilities", ["keys": (permissions.object ?? [:]).keys.sorted(), "model_code": Self.modelCode(in: permissions) ?? "missing", "functions_count": permissions["funs"].array?.count ?? -1])
                    } catch {
                        var details: [String: Any] = ["error_type": String(describing: type(of: error))]
                        if let service = error as? STSPError { details["business_code"] = service.code }
                        if case CheryError.http(let status) = error { details["http_status"] = status }
                        DiagnosticLog.shared.record("jetour.query_capabilities_failed", details)
                    }
                }
                let modelFields = (row.object ?? [:]).filter {
                    $0.key.range(of: "model|type", options: [.regularExpression, .caseInsensitive]) != nil &&
                    $0.value.text.range(of: "^[A-Za-z0-9._-]{1,40}$", options: .regularExpression) != nil
                }.mapValues(\.text)
                DiagnosticLog.shared.record("jetour.vehicle_metadata", ["keys": (row.object ?? [:]).keys.sorted(), "models": modelFields, "binding_platform": row["platform"].text.range(of: "^(?:[0-9]{1,2}|NTSP|DTSP|STSP)$", options: .regularExpression) != nil ? row["platform"].text : "unknown", "control_code_configured": !(try store.loadControlCode(vin: row["vin"].text) ?? "").isEmpty, "device_auth_enabled": VehicleControlAuthentication.enabled])
            }
            #endif
            return try rows.map(Self.vehicle)
        }
    }
    /// An empty response is not proof of unsupported hardware or an expired login.
    /// Use only the documented, read-only permissions API to distinguish a missing backend record.
    private func readState(vin: String) async throws -> JSON {
        let client = try requireClient()
        do { return try await client.state(vin: vin) }
        catch let empty as JetourEmptyStateResponse {
            do { _ = try await client.permissions(vin: vin) }
            catch let rejection as STSPError where rejection.code == "502" &&
                (rejection.serverMessage + rejection.extMessage).contains("车辆不存在") {
                DiagnosticLog.shared.record("jetour.query.route_unavailable", ["business_code": "502", "reason": "vehicle_not_registered_in_current_service"])
                throw JetourVehicleNotRegistered()
            }
            // A successful capability lookup does not make missing telemetry valid.
            throw empty
        }
    }

    public func state(vin: String) async throws -> VehicleSnapshot {
        try await operation {
            let value = try await readState(vin: vin)
            DiagnosticLog.shared.record("jetour.state", ["vin": vin, "doorLock": value["doorLock"].text, "electricitySurplus": value["electricitySurplus"].text])
            #if DEBUG
            let keys = (value.object ?? [:]).keys.sorted()
            var metrics: [String: Any] = [:]
            for key in keys where key.range(of: "fuel|oil|mile|range|odom|soc|electric|consump|endurance|battery", options: [.regularExpression, .caseInsensitive]) != nil {
                guard key.range(of: "token|password|pcode|id$|serial|longitude|latitude", options: [.regularExpression, .caseInsensitive]) == nil else { continue }
                let raw = value[key]
                if let n = Double(raw.text), n.isFinite, abs(n) < 1e9 { metrics[key] = n }
                else { metrics[key] = raw == .null ? "missing" : "non-numeric" }
            }
            let runFields = ["vehRunningStatus", "vehStatus", "stateMode", "engineSpeedNow", "airCondSwitch", "acquisitionTime", "uploadTime"]
            var running: [String: Any] = [:]
            for key in runFields {
                let item = value[key]
                if case .bool(let flag) = item { running[key] = flag }
                else if let n = Double(item.text), n.isFinite { running[key] = n }
                else { running[key] = item == .null ? "missing" : "unknown" }
            }
            DiagnosticLog.shared.record("jetour.running_state", running)
            DiagnosticLog.shared.record("jetour.telemetry_schema", ["keys": keys, "metrics": metrics])
            #endif
            let vehicle = try await requireClient().vehicles().first { $0["vin"].text == vin }
            let snapshot = vehicle?["platform"].text == "0" ? VehicleSnapshot(from: value) : VehicleSnapshot(jetour: value)
            #if DEBUG
            DiagnosticLog.shared.record("jetour.snapshot", ["fuel_percent": snapshot.fuelPercent, "range_km": snapshot.rangeKm, "odometer_km": snapshot.odometerKm, "average_fuel": snapshot.averageFuelConsumption, "engine_running": snapshot.isEngineRunning.map { $0 ? "running" : "stopped" } ?? "unknown"])
            #endif
            return snapshot
        }
    }
    public func location(vin: String) async throws -> VehicleCoordinate {
        try await operation { try VehicleCoordinate(json: await readState(vin: vin), expectedVIN: vin) }
    }
    public func readData(_ key: String, parameters: [String: JSON], vin: String) async throws -> JSON {
        try await operation {
            guard parameters.isEmpty else { throw CheryError.invalidInput }
            let client = try requireClient()
            switch key {
            case "state", "location": return try await readState(vin: vin)
            case "permissions": return try await client.permissions(vin: vin)
            case "scenes": return try await client.scenes(vin: vin)
            default: throw CheryError.unsupported
            }
        }
    }
    static func basic(_ action: VehicleAction, temperature: Int) throws -> (String, [String: JSON]) {
        switch action {
        case .lock: return ("lock", ["lockType": .string("0")])
        case .unlock: return ("lock", ["lockType": .string("1")])
        case .engineStart: return ("engine_start", [:])
        case .engineStop: return ("engine_stop", [:])
        case .windowClose: return ("window_close", [:])
        case .windowOpen: return ("window_open", [:])
        case .windowVent: return ("window_vent", [:])
        case .tailgateOpen: return ("tailgate", ["controlType": .string("1")])
        case .tailgateClose: return ("tailgate", ["controlType": .string("0")])
        case .findCar: return ("find_car", ["controlType": .number(3)])
        case .airOn:
            guard (16...30).contains(temperature) else { throw CheryError.invalidInput }
            return ("air", ["airControlType": .string("1"), "temperature": .string(String(temperature))])
        case .airOff: return ("air", ["airControlType": .string("0")])
        }
    }
    static func modelCode(in value: JSON) -> String? {
        guard case .string(let raw) = value["modelCode"] else { return nil }
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !["0", "65535", "0xffff", "unknown", "null"].contains(code.lowercased()),
              code.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$", options: .regularExpression) != nil else { return nil }
        return code
    }

    public func submit(_ action: VehicleAction, vin: String, airTemp: Int, airMinutes: Int) async throws -> CommandTicket {
        let (name, parameters) = try Self.basic(action, temperature: airTemp)
        return try await send(ConfiguredControl(title: action.title, action: name, parameters: parameters), vin: vin, basicAction: action)
    }
    public func submitConfigured(_ control: ConfiguredControl, vin: String) async throws -> CommandTicket {
        if let action = control.basicAction {
            guard control.parameters.isEmpty else { throw CheryError.invalidInput }
            return try await submit(action, vin: vin, airTemp: 24, airMinutes: 10)
        }
        return try await send(control, vin: vin)
    }
    private func send(_ control: ConfiguredControl, vin: String, basicAction: VehicleAction? = nil) async throws -> CommandTicket {
        try await operation {
            guard journal.current == nil else { throw CheryError.busy }
            let client = try requireClient()
            guard let row = try await client.vehicles().first(where: { $0["vin"].text == vin }) else { throw CheryError.invalidInput }
            let car = try Self.vehicle(row)
            guard car.supportsRemoteControl else { throw CheryError.unsupported }
            if let basicAction {
                guard ControlLibrary.allows("basic:" + basicAction.rawValue, vehicle: car) else { throw CheryError.unsupported }
            } else { try ControlLibrary.validate(control, vehicle: car) }
            if car.isPureElectric && ["engine", "engine_start", "engine_stop"].contains(control.action) { throw CheryError.unsupported }
            let permissions: JSON
            if Self.modelCode(in: row) == nil { permissions = try await client.permissions(vin: vin) }
            else { permissions = .null }
            guard let model = Self.modelCode(in: row) ?? Self.modelCode(in: permissions) else {
                throw VehicleShortcutError("车辆列表和权限接口均未返回有效车型代码，无法确认控制参数，未发送指令。")
            }
            let controlCode = try store.loadControlCode(vin: vin) ?? ""
            guard controlCode.isEmpty || controlCode.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
            if VehicleControlAuthentication.enabled { try await VehicleControlAuthentication.verify() }
            let journal = self.journal
            let before: @Sendable (CommandTicket) async throws -> Void = {
                try journal.save($0)
                DiagnosticLog.shared.record("jetour.command.prepared", ["vin": $0.vin, "action": $0.action])
            }
            do {
                let ticket: CommandTicket
                if let feature = STSPFeatureOptions.feature(control.action) {
                    ticket = try await client.submitFeature(vin: vin, feature: feature, parameters: STSPFeatureOptions.normalized(control.parameters, action: control.action), modelCode: model, pcode: controlCode, beforeSubmit: before)
                } else {
                    ticket = try await client.submitControl(vin: vin, action: control.action, parameters: control.parameters, modelCode: model, pcode: controlCode, beforeSubmit: before)
                }
                try journal.save(ticket)
                DiagnosticLog.shared.record("jetour.command.accepted", ["vin": ticket.vin, "action": ticket.action, "seq": ticket.seq])
                return ticket
            } catch {
                // A clear rejection retires the marker; transport/timeout/storage uncertainty retains it.
                if let rejection = error as? STSPError {
                    try journal.clear()
                    if rejection.code == "508" {
                        throw VehicleShortcutError("捷途返回车控密码错误（508），请到「车辆 → 捷途车控密码」设置或更新六位车控密码。")
                    }
                }
                throw error
            }
        }
    }
    public func result(wait: Bool, timeout: TimeInterval, interval: TimeInterval) async throws -> CommandResult {
        try await operation {
            guard let ticket = journal.current else { throw CheryError.invalidInput }
            guard !ticket.seq.isEmpty else { throw PendingReceiptUnavailable() }
            let client = try requireClient()
            let result = try await (wait ? client.waitForCommand(ticket, timeout: timeout, interval: interval) : client.commandResult(ticket))
            DiagnosticLog.shared.record("jetour.command.receipt", ["seq": ticket.seq, "status": result.status, "result": result.result])
            if result.status == "success" || result.status == "failed" { try journal.clear() }
            return result
        }
    }
    public func dismissPendingCommand(expectedSequence: String) throws {
        guard !active else { throw CheryError.busy }
        guard journal.current?.seq == expectedSequence else { throw CheryError.invalidInput }
        try journal.clear()
    }
    public func logout() throws {
        guard !active else { throw CheryError.busy }
        let empty = JSON.object(["device_id": session["device_id"]])
        try store.saveSession(empty); session = empty; client = nil
    }
    #if DEBUG
    public func inspectPlatformCredentials() -> [String: Bool] { ["jetour_session_present": client != nil] }
    #endif
}
