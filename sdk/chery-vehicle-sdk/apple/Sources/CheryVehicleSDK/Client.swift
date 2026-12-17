import Foundation

public struct HTTPResponse: Sendable {
  public let status: Int, body: String
  public init(status: Int, body: String) {
    self.status = status
    self.body = body
  }
}
public protocol HTTPTransport: Sendable {
  func request(
    method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval
  ) async throws -> HTTPResponse
}
private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
  private let session: URLSession
  public init() {
    let c = URLSessionConfiguration.ephemeral
    c.urlCache = nil
    c.httpCookieStorage = nil
    session = URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
  }
  deinit { session.invalidateAndCancel() }
  public func request(
    method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval
  ) async throws -> HTTPResponse {
    var r = URLRequest(url: url)
    r.httpMethod = method
    r.allHTTPHeaderFields = headers
    r.httpBody = body.map { Data($0.utf8) }
    r.timeoutInterval = timeout
    do {
      let (d, response) = try await session.data(for: r)
      guard let h = response as? HTTPURLResponse else { throw CheryError.transport }
      return HTTPResponse(status: h.statusCode, body: String(decoding: d, as: UTF8.self))
    } catch { throw CheryError.transport }
  }
}
/// Actor-isolated session. Concurrent top-level operations fail with .busy instead of racing token/sequence mutations.
/// Sessions remain in memory until explicitly exported by the caller to secure storage.
public actor CheryClient {
  private let config: Config, transport: any HTTPTransport, timeout: TimeInterval, key: Data
  private let loginChannel: CheryLoginChannel
  private var session = Session(), active = false, lastSeq: Int64 = 0
  private var controlCredential = ""
  private var stspCache = STSP()
  private var cachedVehicles: (list: [JSON], at: Date)?
  private let beforeSubmit: @Sendable (CommandTicket) throws -> Void
  public init(
    config: Config, transport: any HTTPTransport = URLSessionTransport(), timeout: TimeInterval = 20, loginChannel: CheryLoginChannel = .app,
    beforeSubmit: @escaping @Sendable (CommandTicket) throws -> Void = { _ in }
  ) throws {
    guard timeout > 0, let k = Data(base64Encoded: config.app_body_key_base64),
      [16, 24, 32].contains(k.count),
      [config.auth_base, config.bff_base, config.ntsp_base].allSatisfy({
        URL(string: $0)?.scheme == "https" && URL(string: $0)?.host != nil
          && URL(string: $0)?.query == nil && URL(string: $0)?.fragment == nil
      })
    else { throw CheryError.invalidInput }
    self.loginChannel = loginChannel
    self.config = config
    self.transport = transport
    self.timeout = timeout
    self.beforeSubmit = beforeSubmit
    key = k
    session.auth_channel = loginChannel == .app ? nil : loginChannel.rawValue
  }
  private func begin() throws {
    guard !active else { throw CheryError.busy }
    active = true
  }
  public func importSession(_ value: Session) throws {
    try begin()
    defer { active = false }
    guard (value.auth_channel ?? "app") == loginChannel.rawValue else { throw CheryError.authentication }
    session = value.sanitized()
    stspCache = STSP()
    cachedVehicles = nil
    controlCredential = ""
  }
  public func exportSession() -> Session { session.sanitized() }
  public func seedCachedVehicles(_ list: [JSON]) {
    guard !list.isEmpty, list.allSatisfy({ $0.object != nil }) else { return }
    // Seed with distantPast so an online session refreshes once, while a 504 outage still falls back cleanly.
    cachedVehicles = (list, Date.distantPast)
  }
  public func clearSession() throws {
    try begin()
    defer { active = false }
    session = Session()
    session.auth_channel = loginChannel == .app ? nil : loginChannel.rawValue
    stspCache = STSP()
    cachedVehicles = nil
    controlCredential = ""
  }
  private func expired(_ value: JSON?) -> Bool {
    guard let value, !value.text.isEmpty else { return false }
    var t = Double(value.text)
    if t == nil { t = ISO8601DateFormatter().date(from: value.text)?.timeIntervalSince1970 }
    guard var t else { return false }
    if t > 1e12 { t /= 1000 }
    return t <= Date().timeIntervalSince1970 + 30
  }
  private func http(
    _ method: String, _ url: URL, _ headers: [String: String], _ body: String?,
    requestTimeout: TimeInterval? = nil
  ) async throws -> JSON {
    let r = try await transport.request(
      method: method, url: url, headers: headers, body: body, timeout: requestTimeout ?? timeout)
    if r.status == 401 { throw CheryError.authentication }
    // Refresh rejection is sometimes HTTP 200 / business 400. Scope this to
    // the refresh endpoint and an explicit credential failure; generic 400s,
    // malformed responses and network/server errors must not discard sessions.
    if url.path == "/api/v1/uaa/oauth/refresh-token",
       let failure = try? JSON.parse(r.body),
       r.status == 400 || ((200..<300).contains(r.status) && failure["status"].text == "400") {
      let expiredMessages: Set<String> = ["访问令牌查询失败", "刷新令牌已失效", "刷新令牌已过期", "刷新令牌不存在"]
      let expiredCodes: Set<String> = ["invalid_grant", "invalid_token", "refresh_token_expired", "refresh_token_invalid"]
      let message = failure["message"].text.trimmingCharacters(in: .whitespacesAndNewlines)
      if expiredMessages.contains(message) || expiredCodes.contains(failure["error"].text.lowercased()) {
        throw CheryError.authentication
      }
    }
    guard (200..<300).contains(r.status) else { throw CheryError.http(r.status) }
    guard let v = try? JSON.parse(r.body), v.object != nil else { throw CheryError.protocolError }
    return v
  }
  private func app(
    _ path: String, _ body: [String: JSON]? = nil, auth: Bool = true, authService: Bool = false,
    method: String = "POST", query: [(String, String)] = [], retry: Bool = false
  ) async throws -> JSON {
    if loginChannel == .miniProgram { return try await miniProgramApp(path, body, auth: auth, authService: authService, method: method, query: query) }
    if auth {
      guard !(session.app["accessToken"]?.text ?? "").isEmpty else {
        throw CheryError.authentication
      }
      if expired(session.app["expireAt"]) { try await refreshApp() }
    }
    guard !query.contains(where: { ["access_token", "terminal"].contains($0.0) }) else {
      throw CheryError.invalidInput
    }
    var q =
      auth
      ? [("access_token", session.app["accessToken"]!.text), ("terminal", "3")]
      : [("terminal", "3")]
    q += query
    let enc = try ProtocolCrypto.appEncrypt(
      q.map { $0.0 + "=" + $0.1 }.joined(separator: "&"), key: key)
    var u = URLComponents(
      string: (authService ? config.auth_base : config.bff_base).trimmingCharacters(
        in: CharacterSet(charactersIn: "/")) + "/"
        + path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))!
    u.queryItems = [URLQueryItem(name: "encryptParam", value: enc)]
    let headers = [
      "Accept": "application/json, text/plain, */*",
      "Content-Type": "application/json; charset=UTF-8", "Accept-Language": "zh-CN,zh;q=0.9",
      "agent": "android", "request-channel": "app", "appVersion": config.app_version,
      "appVersionCode": config.app_version_code, "encryptFlag": "true",
    ]
    do {
      let v = try await http(
        method, u.url!, headers,
        try body.map { try ProtocolCrypto.appEncrypt(JSON.object($0).compact(), key: key) })
      if v["status"].text == "401" { throw CheryError.authentication }
      guard v["status"].text == "200" else { throw CheryError.business(v["status"].text) }
      return v["data"]
    } catch CheryError.authentication where auth && retry {
      try await refreshApp()
      return try await app(
        path, body, auth: auth, authService: authService, method: method, query: query)
    }
  }
  // source=21 uses plain JSON/query over HTTPS, never the App AES envelope.
  private func miniProgramApp(_ path: String, _ body: [String: JSON]?, auth: Bool,
    authService: Bool, method: String, query: [(String, String)]) async throws -> JSON {
    guard !query.contains(where: { ["access_token", "terminal"].contains($0.0) }) else { throw CheryError.invalidInput }
    var items = query.map { URLQueryItem(name: $0.0, value: $0.1) }
    if auth {
      guard let token = session.app["accessToken"]?.text, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CheryError.authentication }
      items.append(URLQueryItem(name: "access_token", value: token))
    }
    var url = URLComponents(string: (authService ? config.auth_base : config.bff_base).trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))!
    if !items.isEmpty { url.queryItems = items }
    do {
      let value = try await http(method, url.url!, ["Content-Type": "application/json", "appVersionCode": "24083001", "Accept-Language": "zh-CN,zh"], try body.map { try JSON.object($0).compact() })
      if ["401", "601"].contains(value["status"].text) { throw CheryError.authentication }
      guard value["status"].text == "200" else { throw CheryError.business(value["status"].text) }
      return value["data"]
    } catch CheryError.authentication {
      if auth || path == "api/v1/uaa/oauth/refresh-token" {
        session = Session(); session.auth_channel = loginChannel.rawValue
        stspCache = STSP(); controlCredential = ""
      }
      throw CheryError.authentication
    }
  }
  public func login(phone: String, password: String) async throws {
    guard loginChannel == .app else { throw CheryError.unsupported }
    try begin()
    defer { active = false }
    guard phone.range(of: "^[0-9]{11}$", options: .regularExpression) != nil else {
      throw CheryError.invalidInput
    }
    let info = try await app(
      "api/v1/common/secret", ["algorithm": .string("aes"), "username": .string(phone)],
      auth: false, authService: true)
    guard !info["random"].text.isEmpty, !info["iv"].text.isEmpty else {
      throw CheryError.protocolError
    }
    let password = try ProtocolCrypto.password(
      password, random: info["random"].text, iv: info["iv"].text)
    let value = try await app(
      "api/v1/uaa/mobile/token/secret/app",
      [
        "username": .string(phone), "password": .string(password), "client_id": .string("bigapp"),
        "source": .number(20), "deviceCode": .string("Google"), "deviceType": .string("android"),
        "deviceId": .string(session.device_id),
      ], auth: false, authService: true)
    guard let d = value.object, !value["accessToken"].text.isEmpty else {
      throw CheryError.protocolError
    }
    session.phone = phone
    session.app = d
    session.sdk = [:]
    controlCredential = ""
  }
  /// Sends one SMS; caller supplies the legitimate slider result. No automatic retry.
  public func sendSMSCode(phone: String, slideVerifyParam: JSON = .null) async throws -> JSON {
    try begin()
    defer { active = false }
    guard phone.range(of: "^[0-9]{11}$", options: .regularExpression) != nil else {
      throw CheryError.invalidInput
    }
    guard slideVerifyParam == .null || slideVerifyParam.object != nil else {
      throw CheryError.invalidInput
    }
    if loginChannel == .miniProgram {
      var body: [String: JSON] = ["mobile": .string(phone), "template": .string("ASYNC_VERIFICATION_CODE"), "version": .string("4.0.0")]
      if slideVerifyParam != .null { body["slideVerifyParam"] = slideVerifyParam }
      return try await app("api/v1/common/mobile/sms", body, auth: false, authService: true, query: [("client_id", "bigapp")])
    }
    return try await app(
      "api/v1/common/mobile/sms",
      [
        "mobile": .string(phone), "template": .string("register_verification_code"),
        "slideVerifyParam": slideVerifyParam, "version": .string(config.app_version),
      ], auth: false, authService: true)
  }
  public func loginSMS(phone: String, code: String, deviceModel: String = "Google") async throws {
    try begin()
    defer { active = false }
    guard phone.range(of: "^[0-9]{11}$", options: .regularExpression) != nil,
      code.utf16.count >= 4, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !deviceModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw CheryError.invalidInput }
    if loginChannel == .miniProgram {
      guard code.range(of: "^[0-9]{4,8}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
      let value = try await app("api/v1/uaa/mobile/mobile-code-login", ["mobile": .string(phone), "verificationCode": .string(code), "isCreatePassword": .bool(false), "tenantId": .string("CHERY"), "source": .number(21)], auth: false, authService: true)
      guard let d = value.object, case .string(let access) = value["accessToken"], !access.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        case .string(let refresh) = value["refreshToken"], !refresh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        value["source"] == .null || value["source"].text == "21" else { throw CheryError.protocolError }
      var next = Session(); next.phone = phone; next.app = d; next.auth_channel = loginChannel.rawValue
      session = next; stspCache = STSP(); controlCredential = ""
      return
    }
    let v = try await app(
      "api/v1/uaa/mobile/mobile-code-login",
      [
        "mobile": .string(phone), "verificationCode": .string(code), "source": .number(20),
        "deviceModel": .string(deviceModel), "deviceType": .string("android"),
        "deviceId": .string(session.device_id),
      ], auth: false, authService: true)
    guard let d = v.object, !v["accessToken"].text.isEmpty else { throw CheryError.protocolError }
    session.phone = phone
    session.app = d
    session.sdk = [:]
    controlCredential = ""
  }
  private func qqRequest(_ path: String, _ body: [String: JSON], accountGet: Bool = false) async throws -> JSON {
    var headers = try QQLoginProtocol.headers(path, body, deviceID: session.device_id)
    if accountGet {
      guard case .string(let token)? = session.app["accessToken"], !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !token.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw CheryError.authentication }
      headers["Authorization2"] = token
    }
    let value = try await http(accountGet ? "GET" : "POST", URL(string: QQLoginProtocol.base + path)!, headers, accountGet ? nil : JSON.object(body).compact())
    guard value["code"].text == "0" else {
      throw QQLoginError(code: value["code"].text, message: value["msg"].text)
    }
    return value["data"]
  }
  /// QQ account vehicle records with vinCode. Shared accounts can return an empty list.
  public func qqVehicles() async throws -> [JSON] {
    try begin(); defer { active = false }
    let value = try await qqRequest("/iapp/appUserCar/v2/myCarList", [:], accountGet: true)
    guard let rows = value.array else { throw CheryError.protocolError }
    for row in rows {
      guard row.object != nil, case .string(let vin) = row["vinCode"], vin.utf8.count == 17, vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else { throw CheryError.protocolError }
    }
    return rows
  }
  /// Returns Base64 image data for the user to solve; sends no SMS.
  public func qqImageChallenge(phone: String) async throws -> String {
    try begin(); defer { active = false }
    let value = try await qqRequest(QQLoginProtocol.imagePath, QQLoginProtocol.imageBody(phone))
    guard case .string(let image) = value["imageBase64"], !image.isEmpty else { throw CheryError.protocolError }
    return image
  }
  public func sendQQSMS(phone: String, imageCode: String) async throws {
    try begin(); defer { active = false }
    _ = try await qqRequest(QQLoginProtocol.smsPath, QQLoginProtocol.smsBody(phone, imageCode))
  }
  /// Clears old SDK context on success. QQ refresh tokens are deliberately not cached.
  public func loginQQSMS(phone: String, code: String) async throws {
    try begin(); defer { active = false }
    let value = try await qqRequest(QQLoginProtocol.loginPath, QQLoginProtocol.loginBody(phone, code))
    guard case .string(let token) = value["token"], QQLoginProtocol.clean(token) else { throw CheryError.protocolError }
    var app: [String: JSON] = ["accessToken": .string(token)]
    if value["tokenExpireTime"] != .null { app["expireAt"] = value["tokenExpireTime"] }
    session.phone = phone; session.app = app; session.sdk = [:]; controlCredential = ""
  }
  private func refreshApp() async throws {
    guard let refresh = session.app["refreshToken"], !refresh.text.isEmpty else {
      throw CheryError.authentication
    }
    let v = try await app(
      "api/v1/uaa/oauth/refresh-token",
      [
        "client_id": .string("bigapp"), "grant_type": .string("refresh_token"),
        "refresh_token": refresh,
      ], auth: false, authService: true)
    guard let d = v.object, !v["accessToken"].text.isEmpty else { throw CheryError.protocolError }
    session.app.removeValue(forKey: "expireAt")
    session.app.merge(d.filter { $0.value != .null }) { _, n in n }
  }
  public func refreshAppToken() async throws {
    try begin()
    defer { active = false }
    try await refreshApp()
  }
  public func refreshSDKToken() async throws {
    try begin()
    defer { active = false }
    try await exchangeSDK()
  }
  private func exchangeSDK() async throws {
    guard !session.phone.isEmpty else { throw CheryError.authentication }
    let v = try await app(
      "web/chery/car-service/v2/car-appsdk/getTspSdkToken", ["phone": .string(session.phone)],
      retry: true)
    guard let d = v.object, !v["sdk_token"].text.isEmpty, !v["userId"].text.isEmpty else {
      throw CheryError.protocolError
    }
    session.sdk = d
  }
  private func ensureSDK() async throws {
    if (session.sdk["sdk_token"]?.text ?? "").isEmpty || expired(session.sdk["sdk_token_expire"]) {
      try await exchangeSDK()
    }
    guard !(session.sdk["userId"]?.text ?? "").isEmpty else { throw CheryError.authentication }
  }
  private func native(
    _ path: String, _ body: [String: JSON], accepted: String = "000000",
    requestTimeout: TimeInterval? = nil
  ) async throws -> JSON {
    try await ensureSDK()
    let stamp = String(Int64(Date().timeIntervalSince1970 * 1000))
    let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var headers = [
      "Content-Type": "application/json", "userId": session.sdk["userId"]!.text,
      "Authorization": session.sdk["sdk_token"]!.text, "x-App-Id": config.brand,
      "x-App-Sys": "Android", "x-App-Sys-Version": "33", "x-Mobile-Model": "Pixel 5",
      "timestamp": stamp, "nonce": nonce,
      "sign": try ProtocolCrypto.sign(
        body, secret: config.ntsp_app_secret, nonce: nonce, timestamp: stamp, brand: config.brand),
    ]
    if !controlCredential.isEmpty { headers["x-Rc-Pwd"] = controlCredential }
    let v = try await http(
      "POST",
      URL(string: config.ntsp_base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)!,
      headers, JSON.object(body).compact(), requestTimeout: requestTimeout)
    guard v["code"].text == accepted else { throw CheryError.business(v["code"].text) }
    if case .string(let text) = v["body"] {
      if text.isEmpty { return .null }
      guard let decoded = try? JSON.parse(text) else { throw CheryError.protocolError }
      return decoded
    }
    return v["body"]
  }
  private func dtsp(
    _ path: String, _ body: [String: JSON], requestTimeout: TimeInterval? = nil, pendingReceipt: Bool = false
  ) async throws -> JSON {
    try await ensureSDK()
    guard let userID = session.sdk["dtspUserId"]?.text, !userID.isEmpty else { throw CheryError.authentication }
    let headers = ["Content-Type": "application/json", "userId": userID,
      "access_token": session.sdk["sdk_token"]!.text,
      "timestamp": String(Int64(Date().timeIntervalSince1970 * 1000)),
      "nonce": UUID().uuidString.replacingOccurrences(of: "-", with: "")]
    let envelope = try DTSP.envelope(body, requestID: UUID().uuidString.replacingOccurrences(of: "-", with: ""))
    let v = try await http("POST", URL(string: DTSP.base + path)!, headers,
      JSON.object(envelope).compact(), requestTimeout: requestTimeout)
    // Interpret 1008 only after receiving the actual receipt endpoint response;
    // a failed token exchange or another DTSP operation must still throw.
    if pendingReceipt && v["resultCode"].text == "1008" { return .null }
    if v["resultCode"].text == "616" { throw DTSPWakeupError() }
    if v["resultCode"].text == "401" {
      throw DTSPParameterError(message: v["resultMessage"].text)
    }
    guard v["resultCode"].text == "200" else { throw CheryError.business(v["resultCode"].text) }
    if case .string(let text) = v["data"] {
      guard !text.isEmpty, let decoded = try? JSON.parse(text) else { throw CheryError.protocolError }
      return decoded
    }
    return v["data"]
  }
  private func submitDTSP(_ car: JSON, action: String, params: [String: JSON]) async throws -> CommandTicket {
    var commandParams = params
    // Use this vehicle's advertised climate type; never guess a type for another platform.
    if action == "air", commandParams["airType"] == nil,
       let type = Int(car["airType"].text) {
      commandParams["airType"] = .string(String(type))
    }
    let (path, fields) = try DTSP.command(action, commandParams)
    try await ensureSDK()
    guard let userID = session.sdk["dtspUserId"]?.text, !userID.isEmpty else { throw CheryError.authentication }
    var body = fields
    body["userId"] = .string(userID)
    body["vin"] = car["vin"]
    try beforeSubmit(CommandTicket(vin: car["vin"].text, seq: "", action: action, accepted: false, platform: 1))
    do {
      let result = try await dtsp(path, body, requestTimeout: max(timeout, 60))
      guard case .string(let seq) = result["seq"], !seq.isEmpty else { throw CheryError.protocolError }
      return CommandTicket(vin: car["vin"].text, seq: seq, action: action, platform: 1)
    } catch let error as DTSPWakeupError { throw error
    } catch let error as DTSPParameterError { throw error
    } catch CheryError.business(let code) { throw CheryError.business(code)
    } catch CheryError.authentication { throw CheryError.authentication
    } catch CheryError.http(let code) where code < 500 { throw CheryError.http(code)
    } catch {
      throw CheryError.uncertain(CommandTicket(vin: car["vin"].text, seq: "", action: action, accepted: false, platform: 1))
    }
  }
  private func listVehicles(allowStaleFallback: Bool = true) async throws -> [JSON] {
    do {
      let v = try await app(
        "web/chery/car-service/v2/car-manage/list", method: "GET", query: [("mergeAuthFlag", "1")],
        retry: true)
      guard let a = v.array, a.allSatisfy({ $0.object != nil }) else {
        throw CheryError.protocolError
      }
      cachedVehicles = (a, Date())
      return a
    } catch {
      if allowStaleFallback, let cached = cachedVehicles, !cached.list.isEmpty {
        // Never mask authentication failures with stale cache.
        if case CheryError.authentication = error { throw error }
        if case CheryError.http(let code) = error, code == 401 || code == 403 { throw error }
        return cached.list
      }
      throw error
    }
  }
  public func vehicles(preferCache: Bool = false) async throws -> [JSON] {
    try begin()
    defer { active = false }
    if preferCache, let cached = cachedVehicles, !cached.list.isEmpty,
       Date().timeIntervalSince(cached.at) < 300 {
      return cached.list
    }
    return try await listVehicles()
  }
  private func stspRequest(_ path: String, body: JSON, key: Data?, settings: JSON) async throws -> JSON {
    let token = session.sdk["sdk_token"]?.text ?? "", brand = settings["brand"].text
    guard let url = URL(string: settings["base_url"].text.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path), url.scheme == "https" else { throw CheryError.invalidInput }
    let wire = try STSP.wire(path: path, body: body, config: settings, key: key)
    let response = try await http("POST", url, ["Content-Type": "application/json", "Access_token": token, "channelCode": brand, "channel_code": brand, "X-BIZ-BRAND": brand], wire.compact())
    return try STSP.decode(response, config: settings, key: key)
  }
  private func stsp(_ path: String, vin: String, extra: [String:JSON] = [:], ticket: CommandTicket? = nil) async throws -> JSON {
    try await ensureSDK()
    let token = session.sdk["sdk_token"]?.text ?? "", user = session.sdk["stspUserId"]?.text ?? "", device = session.device_id
    guard [token, user, device].allSatisfy({ !$0.isEmpty && !$0.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) }) else { throw CheryError.authentication }
    let settings = try STSP.settings(), binding = [token, user, device]
    if stspCache.binding != binding || stspCache.auth == .null {
      stspCache = STSP()
      let auth = try await stspRequest("/app-vehicle/v1/appKey/sdkAuth", body: .object(["userId": .string(user), "phoneSn": .string(device), "osType": .string("ANDROID"), "osVersion": .string("33"), "deviceToken": .string("")]), key: nil, settings: settings)
      guard ["userId", "aesKey", "rsaPubKey"].allSatisfy({ !auth[$0].text.isEmpty }) else { throw CheryError.protocolError }
      stspCache.auth = auth; stspCache.binding = binding
    }
    var body = extra;body["userId"] = stspCache.auth["userId"];body["vin"] = .string(vin)
    if let ticket {
      return try await STSP.controlRequest(ticket: ticket, beforeSubmit: beforeSubmit) {
        try await self.stspRequest(path, body: .object(body), key: STSP.aesKey(self.stspCache.auth["aesKey"].text), settings: settings)
      }
    }
    return try await stspRequest(path, body: .object(body), key: STSP.aesKey(stspCache.auth["aesKey"].text), settings: settings)
  }

  private func vehicle(_ vin: String?) async throws -> JSON {
    let source: [JSON]
    if let cached = cachedVehicles, !cached.list.isEmpty,
       Date().timeIntervalSince(cached.at) < 300 {
      source = cached.list
    } else {
      source = try await listVehicles()
    }
    let matches = source.filter { vin == nil || $0["vin"].text == vin }
    guard matches.count == 1 else { throw CheryError.invalidInput }
    let car = matches[0]
    guard car["vin"].text.utf8.count == 17, car["vin"].text.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil
    else { throw CheryError.protocolError }
    guard ["0", "1", "2"].contains(car["platform"].text) else { throw CheryError.unsupported }
    return car
  }
  private func tripRecord(_ kind: String, vin: String?, day: String? = nil) async throws -> JSON {
    try begin()
    defer { active = false }
    let car = try await vehicle(vin)
    var body: [String: JSON] = ["vin": car["vin"]]
    switch car["platform"] {
    case .string("0"), .number(0):
      let paths = ["switchData": "/asd/v1/vehicle/drive/record/state",
        "lastTime": "/asd/v1/vehicle/drive/record/last", "lastTimeDetailed": "/asd/v1/vehicle/drive/record/last/detail",
        "record": "/asd/v1/vehicle/drive/record", "oneDay": "/asd/v1/vehicle/drive/record/day"]
      guard let path = paths[kind] else { throw CheryError.unsupported }
      if kind == "oneDay", let day { body["day"] = .string(day) }
      return try await native(path, body)
    case .string("1"), .number(1):
      guard kind != "record" else { throw CheryError.unsupported }
    default: throw CheryError.unsupported
    }
    if kind == "oneDay", let day { body["searchDate"] = .string(day) }
    if kind == "switchData" {
      try await ensureSDK()
      guard let user = session.sdk["dtspUserId"], !user.text.isEmpty else { throw CheryError.authentication }
      body["userId"] = .string(user.text)
    }
    return try await dtsp("/cheryAppData/vehicleTripRecord/" + kind, body)
  }
  public func tripRecordState(vin: String? = nil) async throws -> JSON { try await tripRecord("switchData", vin: vin) }
  public func lastTrip(vin: String? = nil) async throws -> JSON { try await tripRecord("lastTime", vin: vin) }
  public func lastTripDetail(vin: String? = nil) async throws -> JSON { try await tripRecord("lastTimeDetailed", vin: vin) }
  /// NTSP date index. Read individual trips using oneDayTrips(day:vin:).
  public func tripRecords(vin: String? = nil) async throws -> JSON { try await tripRecord("record", vin: vin) }
  public func oneDayTrips(day: String, vin: String? = nil) async throws -> JSON {
    guard day.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil,
          !day.hasPrefix("0000") else { throw CheryError.invalidInput }
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { throw CheryError.invalidInput }
    let year = parts[0], month = parts[1], date = parts[2]
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
    let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    guard day.utf8.count == 10, month >= 1, month <= 12, date >= 1, date <= days[month - 1] else { throw CheryError.invalidInput }
    return try await tripRecord("oneDay", vin: vin, day: day)
  }
  public func state(vin: String? = nil) async throws -> JSON {
    try begin()
    defer { active = false }
    let car = try await vehicle(vin)
    if car["platform"].text == "2" { return try STSP.state(await stsp("/app-vehicle/v2/appVehicle/queryVehStatusEV", vin: car["vin"].text), vin: car["vin"].text) }
    let v = try await car["platform"].text == "1"
      ? dtsp("/cheryAppData/vehicleRealtimeData/getVehicleConditionData", ["vin": car["vin"]])
      : native("/asd/v1/rt/data", ["vin": car["vin"]])
    guard v.object != nil, v["vin"] == car["vin"] else { throw CheryError.protocolError }
    return v
  }
  public func permissions(vin: String? = nil) async throws -> JSON {
    try begin()
    defer { active = false }
    let car = try await vehicle(vin)
    if car["platform"].text == "2" { return try await stsp("/app-vehicle/v1/appVehicle/getVehFuns", vin: car["vin"].text) }
    let parts = car["autMethod"].text.split(separator: ",")
    let ints = parts.compactMap { Int($0) }
    guard ints.count == parts.count, car["vehicleTypeId"] != .null else {
      throw CheryError.protocolError
    }
    if car["platform"].text == "1" {
      return try await dtsp("/cheryAppData/baseData/vehicle/permissionList", [
        "vin": car["vin"], "vehicleTypeId": car["vehicleTypeId"],
        "appRoleTypeList": .array(ints.map { .number(Double($0)) })])
    }
    return try await native(
      "/asd/v1/baseData/vehicle/permissions",
      [
        "vin": car["vin"], "vehicleTypeId": car["vehicleTypeId"],
        "authType": .array(ints.map { .number(Double($0)) }),
      ])
  }
  /// Read an explicit authorized NTSP VIN without app vehicle discovery.
  /// Requires an NTSP session; does not register a vehicle or enable commands.
  public func queryNtspVehicle(vin: String, path: String, params: [String: JSON] = [:]) async throws -> JSON {
    try begin()
    defer { active = false }
    guard vin.utf8.count == 17,
      vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else {
      throw CheryError.invalidInput
    }
    guard Routes.read.contains(path) else { throw CheryError.unsupported }
    guard params["vin"] == nil || params["vin"] == .string(vin) else { throw CheryError.invalidInput }
    var body = params
    body["vin"] = .string(vin)
    return try await native(path, body)
  }
  public func readNtspState(vin: String) async throws -> JSON {
    let value = try await queryNtspVehicle(vin: vin, path: "/asd/v1/rt/data")
    guard value.object != nil, value["vin"] == .string(vin) else { throw CheryError.protocolError }
    return value
  }
  public func query(path: String, params: [String: JSON] = [:], vin: String? = nil) async throws
    -> JSON
  {
    try begin()
    defer { active = false }
    guard Routes.read.contains(path) else { throw CheryError.unsupported }
    let car = try await vehicle(vin)
    guard car["platform"].text == "0" else { throw CheryError.unsupported }
    guard params["vin"] == nil || params["vin"] == car["vin"] else { throw CheryError.invalidInput }
    var body = params
    body["vin"] = car["vin"]
    return try await native(path, body)
  }
  private func submit(_ action: String, path: String, params: [String: JSON], vin: String?, selectedCar: JSON? = nil)
    async throws -> CommandTicket
  {
    let car: JSON
    if let selectedCar { car = selectedCar } else { car = try await vehicle(vin) }
    if car["platform"].text == "2" {
      let body = try STSP.control(action, params: params)
      return try await submitSTSP(car["vin"].text, action: action, body: body)
    }
    if car["platform"].text == "1" { return try await submitDTSP(car, action: action, params: params) }
    return try await submitNtsp(action, path: path, params: params, vin: car["vin"].text)
  }
  private func submitSTSP(_ vin: String, action: String, body: [String:JSON]) async throws -> CommandTicket {
    let unknown = CommandTicket(vin:vin,seq:"",action:action,accepted:false,platform:2)
    let ack = try await stsp("/app-vehicle/v1/appVehicle/remoteControl",vin:vin,extra:body,ticket:unknown)
    return CommandTicket(vin:vin,seq:try STSP.sendId(ack,ticket:unknown),action:action,platform:2)
  }
  /// Experimental STSP command. Mappings and hardware support require real-vehicle verification.
  public func submitSTSPCommand(vin: String, command: JSON, modelCode: String = "KX65EV", pcode: String = "") async throws -> CommandTicket {
    try begin();defer {active=false}
    guard vin.utf8.count == 17, vin.range(of:"^[A-HJ-NPR-Z0-9]{17}$",options:.regularExpression) != nil else {throw CheryError.invalidInput}
    let body = try STSP.rawBody(command,modelCode:modelCode,pcode:pcode)
    let car = try await vehicle(vin)
    guard car["platform"].text == "2" else {throw CheryError.unsupported}
    return try await submitSTSP(car["vin"].text,action:"stsp_raw",body:body)
  }
  /// Explicit authorized QQ3 NTSP VIN; air_on uses 25 C for 5 minutes.
  public func qqControl(vin: String, action: String) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    guard vin.utf8.count == 17,
      vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
    let path: String
    let params: [String: JSON]
    switch action {
    case "lock": path = "lockControl"; params = ["lockType": .string("0")]
    case "unlock": path = "lockControl"; params = ["lockType": .string("1")]
    case "window_open": path = "windowControl"; params = ["controlType": .string("1")]
    case "window_close": path = "windowControl"; params = ["controlType": .string("0")]
    case "window_vent": path = "windowControl"; params = ["controlType": .string("2")]
    case "air_on": path = "airControl"; params = ["airType": .string("0"), "airControlType": .string("1"), "temperature": .string("25"), "times": .string("5")]
    case "air_off": path = "airControl"; params = ["airType": .string("0"), "airControlType": .string("0")]
    default: throw CheryError.unsupported
    }
    return try await submitNtsp(action, path: "/asc/v1/vc/" + path, params: params, vin: vin)
  }
  public func qqChargeSchedule(vin: String) async throws -> JSON {
    return try await queryNtspVehicle(vin: vin, path: "/asd/v1/vehicle/charge")
  }
  /// Replace with one recurring HH:mm plan; weekday protocol values 1...7.
  public func setQQChargeSchedule(vin: String, start: String, end: String, weekdays: [Int], enabled: Bool = true, planEnabled: Bool = true) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    guard vin.utf8.count == 17, vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
    func minute(_ value: String) throws -> Int {
      guard value.utf8.count == 5, value.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
      return Int(value.prefix(2))! * 60 + Int(value.suffix(2))!
    }
    let a = try minute(start), b = try minute(end), duration = (b - a + 1440) % 1440
    guard duration > 0, !weekdays.isEmpty, Set(weekdays).count == weekdays.count, weekdays.allSatisfy({ (1...7).contains($0) }) else { throw CheryError.invalidInput }
    let plan: JSON = .object(["switchStatus": .number(planEnabled ? 1 : 0), "startTime": .number(Double(a)), "timeConsuming": .number(Double(duration)), "cycleData": .array(weekdays.map { .number(Double($0)) })])
    return try await submitNtsp("charge_appoint_control", path: "/asc/v1/vc/chargeAppointControl", params: ["mainSwitch": .number(enabled ? 1 : 0), "chargeAppointPlans": .array([plan])], vin: vin)
  }
  /// Immediate charging start/stop; QQ3 live verification is pending.
  public func controlQQCharging(vin: String, enabled: Bool, allowUnverified: Bool = false) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    guard vin.utf8.count == 17, vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
    guard allowUnverified else { throw CheryError.unsupported }
    return try await submitNtsp("charge_start_stop_control", path: "/asc/v1/vc/chargeStartStopControl", params: ["controlType": .string(enabled ? "1" : "0")], vin: vin)
  }
  private func submitNtsp(_ action: String, path: String, params: [String: JSON], vin: String)
    async throws -> CommandTicket
  {
    try await ensureSDK()
    lastSeq = max(Int64(Date().timeIntervalSince1970 * 1000), lastSeq + 1)
    let ticket = CommandTicket(
      vin: vin, seq: vin + "-" + String(lastSeq), action: action)
    var body = params
    body["vin"] = .string(vin)
    body["seq"] = .string(ticket.seq)
    body["clientType"] = .number(1)
    // The host can durably journal this exact sequence before any control request leaves the process.
    // A failed journal write aborts submission and must not become an uncertain network outcome.
    try beforeSubmit(CommandTicket(vin: ticket.vin, seq: ticket.seq, action: action, accepted: false))
    do { _ = try await native(path, body, accepted: "A00079") } catch CheryError.business(let code)
    { throw CheryError.business(code) } catch CheryError.authentication {
      throw CheryError.authentication
    } catch CheryError.http(let code) where code < 500 { throw CheryError.http(code) } catch {
      throw CheryError.uncertain(
        CommandTicket(vin: ticket.vin, seq: ticket.seq, action: action, accepted: false))
    }
    return ticket
  }
  public func lock(vin: String? = nil) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    return try await submit(
      "lock", path: "/asc/v1/vc/lockControl", params: ["lockType": .string("0")], vin: vin)
  }
  public func unlock(vin: String? = nil, allowUnverified: Bool = false) async throws
    -> CommandTicket
  {
    try begin()
    defer { active = false }
    guard allowUnverified else { throw CheryError.unsupported }
    return try await submit(
      "unlock", path: "/asc/v1/vc/lockControl", params: ["lockType": .string("1")], vin: vin)
  }
  public func startEngine(minutes: Int = 15, vin: String? = nil) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    guard minutes > 0 else { throw CheryError.invalidInput }
    return try await submit(
      "engine_start", path: Routes.controls["engine"]!,
      params: ["controlType": .string("1"), "times": .number(Double(minutes))], vin: vin)
  }
  public func controlWindows(mode: String, vin: String? = nil) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    guard let value = ["close": "0", "open": "1", "vent": "2"][mode] else {
      throw CheryError.invalidInput
    }
    return try await submit(
      "window_" + mode, path: Routes.controls["window"]!, params: ["controlType": .string(value)],
      vin: vin)
  }
  public func stopEngine(vin: String? = nil, allowUnverified: Bool = false) async throws
    -> CommandTicket
  {
    try await submitUnverified(
      action: "engine", params: ["controlType": .string("0"), "times": .number(15)], vin: vin,
      allowUnverified: allowUnverified)
  }
  public func controlTailgate(mode: String, vin: String? = nil, allowUnverified: Bool = false)
    async throws -> CommandTicket
  {
    guard ["open", "close"].contains(mode) else { throw CheryError.invalidInput }
    return try await submitUnverified(
      action: "tailgate", params: ["controlType": .string(mode == "open" ? "1" : "0")], vin: vin,
      allowUnverified: allowUnverified)
  }
  public func setControlCredential(_ value: String) throws {
    try begin(); defer { active = false }
    guard !value.utf8.contains(13), !value.utf8.contains(10) else { throw CheryError.invalidInput }
    controlCredential = value
  }
  public nonisolated var controls: ControlAPI { ControlAPI(client:self) }
  public func submitUnverified(
    action: String, params: [String: JSON], vin: String? = nil, allowUnverified: Bool = false
  ) async throws -> CommandTicket {
    try begin()
    defer { active = false }
    guard allowUnverified, let path = Routes.controls[action] else { throw CheryError.unsupported }
    let prepared = try ControlCatalog.prepare(action, params)
    let car = try await vehicle(vin)
    if car["platform"].text != "2" { try Routes.validate(action, prepared) }
    return try await submit(action, path: path, params: prepared, vin: car["vin"].text, selectedCar: car)
  }
  private func receipt(_ ticket: CommandTicket, timeout: TimeInterval? = nil) async throws
    -> CommandResult
  {
    guard !ticket.seq.isEmpty else { throw CheryError.invalidInput }
    if ticket.platform == 2 {
      return try STSP.result(await stsp("/app-vehicle/v1/appVehicle/remote/result", vin: ticket.vin, extra: ["sendId": .string(ticket.seq)]), ticket: ticket)
    }
    if ticket.platform == 1 {
      return DTSP.result(try await dtsp("/cheryAppControl/remoteResult/find",
        ["vin": .string(ticket.vin), "seq": .string(ticket.seq)], requestTimeout: timeout, pendingReceipt: true), ticket: ticket)
    }
    guard ticket.platform == 0 else { throw CheryError.unsupported }
    return CommandResult.parse(
      try await native(
        "/asd/v1/vehicle/control/result", ["vin": .string(ticket.vin), "seq": .string(ticket.seq)],
        requestTimeout: timeout), ticket: ticket)
  }
  public func commandResult(_ ticket: CommandTicket) async throws -> CommandResult {
    try begin()
    defer { active = false }
    return try await receipt(ticket)
  }
  public func waitForCommand(
    _ ticket: CommandTicket, timeout: TimeInterval = 50, interval: TimeInterval = 3
  ) async throws -> CommandResult {
    try begin()
    defer { active = false }
    guard timeout > 0, interval > 0 else { throw CheryError.invalidInput }
    let start = ProcessInfo.processInfo.systemUptime
    while true {
      let remaining = timeout - (ProcessInfo.processInfo.systemUptime - start)
      guard remaining > 0 else { throw CheryError.timeout(ticket) }
      let r = try await receipt(ticket, timeout: min(self.timeout, remaining))
      if ["success", "failed"].contains(r.status) { return r }
      let rest = timeout - (ProcessInfo.processInfo.systemUptime - start)
      guard rest > 0 else { throw CheryError.timeout(ticket) }
      try await Task.sleep(nanoseconds: UInt64(min(interval, rest) * 1e9))
    }
  }
}
