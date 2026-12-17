import CommonCrypto
import Foundation

/// Audited DTSP (platform=1) adapter. No NTSP request is forwarded to this host.
enum DTSP {
  static let base = "https://cloudrivechery.mychery.com:443"
  static let appID = "356309228802482809"
  // Application-level constant shipped in the original Android client, not a user credential.
  static let secret = "Zm4LAgCQ1ArUG0lJD1RGxDSj1Q4x3ZiRYUaxgCypOCtt4dV48ruIgXJfZQSi3AKk"
  static func envelope(_ body: [String: JSON], requestID: String) throws -> [String: JSON] {
    var envelope: [String: JSON] = ["appId": .string(appID), "data": .string(try JSON.object(body).compact()),
      "requestId": .string(requestID), "version": .string("0100")]
    let canonical = envelope.keys.sorted().map { $0 + "=" + envelope[$0]!.text + "&" }.joined()
      + "secretKey=" + secret
    let input = Data(canonical.utf8)
    var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
    _ = digest.withUnsafeMutableBytes { out in
      input.withUnsafeBytes { data in CC_SHA256(data.baseAddress, CC_LONG(input.count), out.bindMemory(to: UInt8.self).baseAddress) }
    }
    envelope["sign"] = .string(digest.base64EncodedString().uppercased())
    return envelope
  }
  static func command(_ action: String, _ params: [String: JSON]) throws -> (String, [String: JSON]) {
    if action == "seat" { return try SeatControl.dtsp(params) }
    let family: String
    switch action {
    case "lock", "unlock": family = "lock"
    case "engine", "engine_start", "engine_stop": family = "engine"
    case "window", "window_open", "window_close", "window_vent": family = "window"
    case "tailgate", "tailgate_open", "tailgate_close": family = "tailgate"
    case "find_car", "air": family = action
    default: throw CheryError.unsupported
    }
    var out: [String: JSON] = [:]
    let endpoint: String
    let names: [String: String]
    switch family {
    case "lock": endpoint = "doorState"; names = ["lockType": "doorState"]
    case "engine": endpoint = "engineState"; names = ["controlType": "engineState", "times": "engineTime"]
    case "tailgate": endpoint = "liftgateOperateState"; names = ["controlType": "liftgateOperateState"]
    case "window":
      guard Set(params.keys) == ["controlType"], let mode = ["0":"0", "1":"3", "2":"1", "3":"2"][params["controlType"]?.text ?? ""] else { throw CheryError.unsupported }
      return ("/cheryAppControl/vehicleRemoteControl/vehicleCommand/windowState", ["windowState": .string(mode)])
    case "find_car":
      guard Set(params.keys) == ["controlType"], params["controlType"] == .number(3) else { throw CheryError.unsupported }
      return ("/cheryAppControl/vehicleRemoteControl/vehicleCommand/findCar", [:])
    default:
      endpoint = "airState"
      names = ["airType":"airType", "airControlType":"airState", "temperature":"airTemperature", "times":"airTime",
        "airPurControlType":"airPurification", "frontDefrosting":"fWinHeatingState", "backDefrosting":"rWinHeatingState",
        "mSeatHeating":"dSeatHeatingState", "pSeatHeating":"pSeatHeatingState", "mSeatAiry":"dSeatVentilateState", "pSeatAiry":"pSeatVentilateState",
        "blSeatHeating":"lSeatHeatingState2", "brSeatHeating":"rSeatHeatingState2", "bmSeatHeating":"mSeatHeatingState2",
        "blSeatAiry":"lSeatVentilateState2", "brSeatAiry":"rSeatVentilateState2", "bmSeatAiry":"mSeatVentilateState2"]
    }
    for (key, value) in params {
      guard let name = names[key] else { throw CheryError.unsupported }
      if family == "air", key != "temperature" {
        guard case .string(let text) = value,
          text.range(of: "^-?[0-9]+$", options: .regularExpression) != nil, let int = Int(text)
        else { throw CheryError.invalidInput }
        out[name] = ["airType", "airControlType"].contains(key) ? .number(Double(int)) : .string(String(int))
      } else { out[name] = value }
    }
    // Some DTSP vehicles reject a switch-only shutdown with business code 401.
    if family == "air", out["airState"] == .number(0) {
      if out["airTemperature"] == nil { out["airTemperature"] = .string("24") }
      if out["airTime"] == nil { out["airTime"] = .string("10") }
    }
    return ("/cheryAppControl/vehicleRemoteControl/vehicleCommand/" + endpoint, out)
  }
  static func result(_ data: JSON, ticket: CommandTicket) -> CommandResult {
    guard !ticket.seq.isEmpty, data.object != nil, data["seq"].text == ticket.seq,
      data["vin"].text == ticket.vin, let code = Int(data["result"].text)
    else { return CommandResult("pending") }
    let message: String
    if case .string(let value) = data["codeMsg"] { message = value } else { message = "" }
    if code != 0 {
      return CommandResult("failed", data["result"].text, reasons: data["codeList"].array ?? [], message: message)
    }
    if data["asyncLater"].text == "1" || data["num"].text == "0" { return CommandResult("intermediate", "0", message: message) }
    return CommandResult("success", "0", message: message)
  }
}

/// DTSP resultCode 401 is a business parameter error, not HTTP authentication.
public struct DTSPParameterError: LocalizedError, Sendable {
  public let message: String
  public init(message: String) { self.message = message }
  public var errorDescription: String? {
    "DTSP 参数被拒绝（401）：" + (message.isEmpty ? "请求参数格式不正确" : message)
  }
}

/// Explicit DTSP cloud rejection observed in a vehicle-control response.
/// This is not an expired session or a receipt timeout; never retry a control automatically.
public struct DTSPWakeupError: LocalizedError, Sendable {
  public init() {}
  public var errorDescription: String? {
    "DTSP（616）：车辆唤醒失败，请稍后重试。可先用官方 App 检查车辆连接；本次未取得控制回执。"
  }
}
