import CheryVehicleSDK
import Foundation

public struct Vehicle: Identifiable, Hashable, Sendable {
    public let vin: String
    public let cloudName: String
    public var name: String { VehicleAliases().name(vin: vin, fallback: cloudName) }
    public let platform: String
    public var sunroofType: String? = nil
    public var powertrain: String = "unknown"
    public var bleMetadata: VehicleBLEMetadata? = nil
    public var powertrainLabel: String? {
        ["fuel": "燃油", "hybrid": "混动", "electric": "纯电"][powertrain]
    }

    public var prefersClimateHomeControl: Bool { isPureElectric || powertrain == "hybrid" }

    public var isPureElectric: Bool { powertrain == "electric" || isQQ }

    public var controlID: String { if isJetour { return "jetour:" + vin }; return isQQ ? "qq:" + vin : (isZhiyun ? "zhiyun:" + vin : vin) }
    public var id: String { controlID }
    public var isNTSP: Bool { platform == "0" }
    public var isDTSP: Bool { platform == "1" }
    public var isJetour: Bool { platform == "jetour" || platform == "jetour_ntsp" }
    public var protocolPlatform: String { isJetour ? "2" : platform }
    public var isSTSP: Bool { platform == "2" || platform == "jetour" }
    public var isQQ: Bool { platform == "qq" }
    public var isZhiyun: Bool { platform == "zhiyun" }
    public var supportsRemoteControl: Bool { isNTSP || isDTSP || isSTSP || isZhiyun || isQQ }
    public var platformLabel: String {
        if isJetour { return platform == "jetour_ntsp" ? "捷途 NTSP · 只读" : "捷途 STSP" }
        if isQQ { return "奇瑞 QQ" }
        if isZhiyun { return "智云互联" }
        if isNTSP { return "NTSP 云端" }
        if isDTSP { return "DTSP 云端" }
        if isSTSP { return "STSP 云端" }
        return platform.isEmpty ? "平台未知" : "暂不支持的平台"
    }
    public var platformDiagnostic: String {
        platform.isEmpty ? "platform：未返回有效平台值" : "platform：" + String(platform.prefix(40))
    }
    public var shortVIN: String { String(vin.suffix(4)) }

    public init(vin: String, name: String, platform: String) throws {
        guard vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else {
            throw CheryError.invalidInput
        }
        self.vin = vin
        self.cloudName = name.isEmpty ? "我的奇瑞" : name
        self.platform = platform
    }

    public init(_ json: JSON) throws {
        let vin = json["vin"].text
        let name = ["vehicleName", "carName", "seriesName", "modelName"]
            .map { json[$0].text }
            .first(where: { !$0.isEmpty }) ?? "我的奇瑞"
        let platform = json["platform"].text
        try self.init(vin: vin, name: name, platform: platform)
        sunroofType = ["0", "1"].contains(json["sunroofType"].text) ? json["sunroofType"].text : nil
        bleMetadata = VehicleBLEMetadata(json, expectedVIN: vin)
        powertrain = try VehicleCapabilities.profile(json, protocolName: "chery")["powertrain"].text
        // Local Chery mapping confirmed by the 2026-11-30 pure-EV diagnostic sample.
        // Do not read engineType using another provider's enum.
        if json["powerType"].text == "1" { powertrain = "electric" }
    }
}

public struct VehicleSnapshot: Equatable, Sendable {
    public var isLocked: Bool?
    public var isEngineRunning: Bool?
    public var isAirOn: Bool?
    public var tyres: [TyreReading] = []
    public var closureReadings: [VehicleClosureReading] = []
    public var windowReadings: [VehicleWindowReading] = []
    public var windowState: String?
    public var fuelPercent: String
    public var rangeKm: String
    public var odometerKm: String
    public var averageFuelConsumption: String = "—"
    public var batteryPercent: String = "—"
    public var electricRangeKm: String = "—"
    public var electricRangeCltcKm = "—"
    public var electricRangeWltcKm = "—"
    public var hasElectricEnergy: Bool { batteryPercent != "—" || electricRangeKm != "—" }
    /// Preferred range for pure-EV / QQ vehicles, falling back across CLTC/WLTC/mileageSurplus when primary electric range is absent.
    public var effectiveElectricRangeKm: String {
        for candidate in [electricRangeKm, electricRangeCltcKm, electricRangeWltcKm] where candidate != "—" {
            return candidate
        }
        if rangeKm != "—" { return rangeKm }
        return "—"
    }
    public var freshnessNotice: String?
    public var updatedAt: String
    public var rawFields: [String: String] = [:]

    public static let empty = VehicleSnapshot(
        isLocked: nil,
        isEngineRunning: nil,
        isAirOn: nil,
        windowState: nil,
        fuelPercent: "—",
        rangeKm: "—",
        odometerKm: "—",
        updatedAt: "等待刷新"
    )

    public init(
        isLocked: Bool?,
        isEngineRunning: Bool?,
        isAirOn: Bool? = nil,
        windowState: String? = nil,
        fuelPercent: String,
        rangeKm: String,
        odometerKm: String,
        updatedAt: String
    ) {
        self.isLocked = isLocked
        self.isEngineRunning = isEngineRunning
        self.isAirOn = isAirOn
        self.windowState = windowState
        self.fuelPercent = fuelPercent
        self.rangeKm = rangeKm
        self.odometerKm = odometerKm
        self.updatedAt = updatedAt
    }

    public init(from json: JSON, protocolName: String = "ntsp") {
        let lockVal = json["doorLock"].text
        self.isLocked = lockVal == "0" ? true : lockVal == "1" ? false : nil

        let engineVal = json["engineState"].text
        self.isEngineRunning = engineVal == "1" ? true : engineVal == "0" ? false : nil

        let airVal = json["airState"].text
        self.isAirOn = airVal == "0" ? true : airVal == "1" ? false : nil

        tyres = TyreReading.from(json, protocolName: protocolName)
        closureReadings = VehicleClosureReading.from(json)
        windowReadings = VehicleWindowReading.readings(json)
        let winVal = json["windowStatus"].text
        let aggregate = winVal == "0" ? "已关闭" : winVal == "1" ? "已打开" : winVal == "2" ? "通风中" : nil
        self.windowState = windowReadings.isEmpty ? aggregate : VehicleWindowReading.summary(windowReadings)

        // averageFuel is the reported average consumption in L/100 km.
        // Do not substitute post-refuelling energy or short-trip averages.
        let averageFuel = Double(json["averageFuel"].text)
        if let averageFuel, averageFuel.isFinite, (0..<65535).contains(averageFuel) {
            averageFuelConsumption = Self.cleanNumber(json["averageFuel"])
        }
        let fallbackBattery = ["soc", "batterySoc", "powerSurplus", "surplusPower", "batteryLevel"]
            .compactMap { key -> Double? in
                guard let n = Double(json[key].text), n.isFinite, (0...100).contains(n) else { return nil }
                return n
            }
            .first
        batteryPercent = Self.energyNumber(json.energy.batteryPercent ?? fallbackBattery)
        let primaryEvRange = Self.energyNumber(json.energy.electricRange)
        electricRangeKm = primaryEvRange != "—" ? primaryEvRange : Self.rangeNumber(json["comprehensiveMileage"])
        let fuel = Double(json["oilSurplus"].text)
        self.fuelPercent = fuel.map { $0.isFinite && (0...100).contains($0) } == true ? Self.cleanNumber(json["oilSurplus"]) : "—"
        let cltc = Self.rangeNumber(json["electricitymileageCltc"])
        electricRangeCltcKm = cltc != "—" ? cltc : Self.rangeNumber(json["comprehensiveMileageCltc"])
        electricRangeWltcKm = Self.rangeNumber(json["electricitymileageWltc"])
        self.rangeKm = Self.rangeNumber(json["mileageSurplus"])
        self.odometerKm = Self.rangeNumber(json["odometer"])
        let timeText = json["time"].text
        self.updatedAt = timeText.isEmpty ? "未知" : timeText
        freshnessNotice = VehicleDataAge.notice(collected: timeText, server: json["systemDatetime"].text)
        rawFields = Self.extractRawFields(json)
    }

    /// STSP's SDK normalizes lock/trunk and energy only. Other numeric status
    /// enums must not inherit NTSP meanings merely because their field names match.
    public init(stsp json: JSON) {
        self.init(from: json, protocolName: "stsp")
        isEngineRunning = nil
        isAirOn = nil
        windowState = nil
        windowReadings = []
        let trunkOnly: JSON = .object(["trunkDoor": json["trunkDoor"]])
        closureReadings = VehicleClosureReading.from(trunkOnly)
        if json["time"].text.isEmpty {
            updatedAt = Self.stspTime(json["acquisitionTime"]) ?? Self.stspTime(json["uploadTime"]) ?? "未知"
        }
    }
    /// Jetour telemetry uses distinct names for fuel, range, odometer and consumption.
    /// Keep aliases scoped here; zero is a real reading, not a missing value.
    public init(jetour json: JSON) {
        var fields = json.object ?? [:]
        for (source, target) in [("fuelLevel", "oilSurplus"), ("drivMileage", "mileageSurplus"),
                                 ("mileage", "odometer"), ("avgFuelConsumption", "averageFuel")] {
            let existing = fields[target] ?? .null
            if existing == .null || existing.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields[target] = json[source]
            }
        }
        self.init(stsp: .object(fields))
        // Jetour's reported engine RPM is independent of vehicle power/gear enums.
        // Positive valid RPM means running; explicit zero means stopped. Invalid/missing stays unknown.
        if let rpm = Double(json["engineSpeedNow"].text), rpm.isFinite, (0...10000).contains(rpm) {
            isEngineRunning = rpm > 0
        }
        let contacts = ["frontLeftDoor", "frontRightDoor", "backLeftDoor", "backRightDoor", "trunkDoor"]
        closureReadings = VehicleClosureReading.from(.object(Dictionary(uniqueKeysWithValues: contacts.map { ($0, json[$0]) })))
    }

    private static func stspTime(_ value: JSON) -> String? {
        let raw = value.text
        guard raw.utf8.allSatisfy({ (48...57).contains($0) }),
              [10, 13].contains(raw.count), let timestamp = Double(raw), timestamp > 0 else { return nil }
        let seconds = raw.count == 13 ? timestamp / 1000 : timestamp
        guard seconds >= 946684800, seconds <= 4102444800 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    /// Zhiyun 911 telemetry is independent of its result/seq command receipt metadata.
    public init(zhiyun json: JSON) {
        let normalized = ZhiyunResponses.state(json)
        tyres = TyreReading.from(json, protocolName: "zhiyun0300")
        let closures = VehicleClosureReading.from(json, chery: false)
        closureReadings = closures
        isLocked = normalized["door_lock"].text == "locked" ? true : normalized["door_lock"].text == "unlocked" ? false : nil
        isEngineRunning = normalized["engine"].text == "on" ? true : normalized["engine"].text == "off" ? false : nil
        isAirOn = normalized["air"].text == "on" ? true : normalized["air"].text == "off" ? false : nil
        windowReadings = VehicleWindowReading.Position.allCases.map { position in
            let reading = closures.first { $0.id == position.rawValue + "Window" }
            let state: VehicleWindowReading.State = reading?.state == .closed ? .closed : reading?.state == .notClosed ? .notClosed : .unknown
            return VehicleWindowReading(position: position, state: state, rawValue: json[position.rawValue + "WindowState"].text)
        }
        if windowReadings.allSatisfy({ $0.rawValue.isEmpty }) { windowReadings = [] }
        windowState = VehicleWindowReading.summary(windowReadings)
        fuelPercent = Self.cleanNumber(normalized["fuel_percent"])
        rangeKm = Self.cleanNumber(normalized["remaining_range"])
        odometerKm = Self.cleanNumber(normalized["odometer"])
        batteryPercent = Self.cleanNumber(normalized["battery_percent"])
        electricRangeKm = Self.cleanNumber(normalized["electric_range"])
        updatedAt = normalized["data_time"].text.isEmpty ? "未知" : normalized["data_time"].text
        freshnessNotice = VehicleDataAge.notice(collected: normalized["data_time"].text, server: json["systemDatetime"].text)
        rawFields = Self.extractRawFields(json)
    }

    private static func extractRawFields(_ json: JSON) -> [String: String] {
        guard case .object(let dict) = json else { return [:] }
        var out: [String: String] = [:]
        for (key, value) in dict {
            switch value {
            case .string(let s):
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed.count <= 80 { out[key] = trimmed }
            case .number(let n) where n.isFinite && n > -9e15 && n < 9e15:
                out[key] = n.rounded() == n ? String(Int(n)) : String(format: "%.1f", n)
            case .bool(let b):
                out[key] = b ? "是" : "否"
            default:
                break
            }
        }
        return out
    }

    private static func rangeNumber(_ value: JSON) -> String {
        guard let number = Double(value.text), number.isFinite, number >= 0,
              ![65535.0, 4294967295.0, 281474976710655.0].contains(number) else { return "—" }
        return cleanNumber(value)
    }
    private static func energyNumber(_ value: Double?) -> String {
        value.map { cleanNumber(.number($0)) } ?? "—"
    }

    private static func cleanNumber(_ json: JSON) -> String {
        switch json {
        case .number(let n) where n.isFinite && n >= 0 && n < 9e15:
            return n.rounded() == n ? String(Int(n)) : String(format: "%.1f", n)
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let n = Double(trimmed), n.isFinite, n >= 0, n < 9e15 else { return "—" }
            return n.rounded() == n ? String(Int(n)) : String(format: "%.1f", n)
        default:
            return "—"
        }
    }
}

public enum VehicleAction: String, CaseIterable, Identifiable, Sendable {
    case lock
    case unlock
    case findCar
    case engineStart
    case engineStop
    case windowClose
    case windowVent
    case windowOpen
    case tailgateOpen
    case tailgateClose
    case airOn
    case airOff

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lock: return "锁车"
        case .unlock: return "解锁"
        case .findCar: return "鸣笛闪灯"
        case .engineStart: return "启动发动机"
        case .engineStop: return "熄火"
        case .windowClose: return "关窗"
        case .windowVent: return "通风"
        case .windowOpen: return "开窗"
        case .tailgateOpen: return "打开尾门"
        case .tailgateClose: return "关闭尾门"
        case .airOn: return "开启空调"
        case .airOff: return "关闭空调"
        }
    }

    public var icon: String {
        switch self {
        case .lock: return "lock.fill"
        case .unlock: return "lock.open.fill"
        case .findCar: return "light.beacon.max.fill"
        case .engineStart, .engineStop: return "power"
        case .windowClose: return "arrow.up.to.line"
        case .windowVent: return "wind"
        case .windowOpen: return "arrow.down.to.line"
        case .tailgateOpen, .tailgateClose: return "car.side"
        case .airOn, .airOff: return "fan.fill"
        }
    }

    /// High-risk or unverified physical actions always prompt before sending.
    public var isHighRisk: Bool {
        switch self {
        case .unlock, .engineStart, .engineStop, .tailgateOpen, .windowOpen:
            return true
        default:
            return false
        }
    }

    public func confirmHint(for car: Vehicle?) -> String {
        guard car?.isSTSP == true else { return confirmHint }
        let detail = self == .engineStart
            ? "将远程启动发动机，请确认车辆停放在室外通风且安全的位置。STSP 不支持设定运行时长。"
            : ([Self.airOn, .airOff].contains(self) ? "将发送空调开关指令，STSP 不支持设定运行时长，请自行确认关闭。" : confirmHint)
        return detail + " STSP 控制为实验适配，以本车最终回执及实际状态为准。"
    }

    public var confirmHint: String {
        switch self {
        case .engineStart:
            return "将远程启动发动机 15 分钟，请确认车辆停放在室外通风且安全的位置。"
        case .engineStop:
            return "将远程关闭发动机。"
        case .unlock:
            return "将远程解锁车门，请确认车辆周围安全。"
        case .tailgateOpen:
            return "将远程打开尾门，请确认车后方有足够空间。"
        case .windowOpen:
            return "将远程降下车窗，请确认天气与停车环境安全。"
        default:
            return "将向车辆发送「\(title)」指令。"
        }
    }
}

public enum ErrorFormatter {
    public static func message(for error: Error) -> String {
        if let stsp = error as? STSPError {
            let detail = [stsp.serverMessage, stsp.extMessage].filter { !$0.isEmpty }.joined(separator: "；")
            let clean = DiagnosticRedactor.clean(detail) as? String ?? "请求被拒绝"
            return "STSP（\(String(stsp.code.prefix(40)))）：" + (clean.isEmpty ? "请求被拒绝" : String(clean.prefix(280)))
        }
        if let qq = error as? QQLoginError {
            let clean = DiagnosticRedactor.clean(qq.message) as? String ?? "请求被拒绝"
            return "奇瑞 QQ（\(qq.code)）：" + String(clean.prefix(280))
        }
        if let zhiyun = error as? ZhiyunError {
            switch zhiyun {
            case .service(let code, let message):
                let clean = DiagnosticRedactor.clean(message) as? String ?? "请求被拒绝"
                return "智云互联（\(code)）：" + String(clean.prefix(280))
            case .uncertain: return "智云指令提交结果未确认，勿重复发送；请核实车辆实际状态。"
            case .unresolved: return "存在未确认的智云指令，请先查询回执或核实车辆状态。"
            case .deadline: return "智云回执仍未确认，请稍后查询原回执，勿重复发送。"
            }
        }
        if let chery = error as? CheryError {
            switch chery {
            case .invalidInput: return "输入参数或车辆信息格式有误"
            case .authentication: return "登录状态已失效，请重新登录"
            case .protocolError: return "服务端返回格式异常，请稍后重试"
            case .transport: return "网络连接失败，请检查网络"
            case .http(let code): return "服务器返回 HTTP \(code)，请稍后重试"
            case .business(let code): return "车控服务返回状态码 \(code)"
            case .unsupported: return "当前车辆或平台暂不支持该操作"
            case .busy: return "上一项操作正在进行中，请稍候"
            case .uncertain: return "指令发送结果未确认，请查询原回执，切勿重复发送"
            case .timeout: return "等待车辆回执超时，可点击「查询回执」继续确认"
            }
        }
        return error.localizedDescription
    }
}

/// Display the server explanation and literal codes; never invent meanings for unknown codes.
public enum CommandFailureDescription {
    public static func message(for result: CommandResult) -> String {
        let message = (DiagnosticRedactor.clean(result.message) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let codes = result.reasons.compactMap { reason -> String? in
            let value = reason.object == nil ? reason.text : reason["code"].text
            return value.isEmpty ? nil : String(value.prefix(32))
        }
        let detail = message.isEmpty ? "车辆执行失败，请核实车辆状态" : String(message.prefix(280))
        return detail + (codes.isEmpty ? "" : "（原因码：" + codes.joined(separator: "、") + "）")
    }
}
