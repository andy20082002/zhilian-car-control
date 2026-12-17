import CheryVehicleSDK
import CommonCrypto
import Foundation

/// Serializes bounded local JSONL logs. No automatic upload; exports are snapshots.
public final class DiagnosticLog: @unchecked Sendable {
    public static let shared = DiagnosticLog()
    private let lock = NSLock()
    private let directory: URL
    private let defaults: UserDefaults
    private let limit: Int
    private var failure: String?
    public init(directory: URL? = nil, defaults: UserDefaults = .standard, limit: Int = 2_000_000) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Diagnostics", isDirectory: true)
        self.defaults = defaults; self.limit = limit
    }
    public var isEnabled: Bool { defaults.bool(forKey: "diagnostics.enabled") }
    public var redacts: Bool { defaults.object(forKey: "diagnostics.redacts") as? Bool ?? true }
    public func configure(enabled: Bool, redacts: Bool) {
        lock.withLock {
            defaults.set(enabled, forKey: "diagnostics.enabled")
            defaults.set(redacts, forKey: "diagnostics.redacts")
        }
        record("diagnostics.configuration", ["enabled": enabled, "redacted": redacts,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"])
    }
    public func record(_ event: String, _ fields: [String: Any] = [:]) {
        #if DIST_BUILD
        // 发行版没有「先开诊断、再复现、再导出」这一步：出问题时用户根本不会为了
        // 复现去开开关。所以默认就记，但只留用户能感知到的问题相关的事件与字段。
        // 协议报文、请求参数、位置、账号凭据一律不进日志。
        guard let safe = DistDiagnostics.sanitize(event: event, fields: fields) else { return }
        write(event: event, fields: safe, redacted: true)
        #else
        guard isEnabled else { return }
        let safe = redacts ? (DiagnosticRedactor.clean(fields) as? [String: Any] ?? fields) : fields
        write(event: event, fields: safe, redacted: redacts)
        #endif
    }

    /// 真正落盘。加锁、轮转、单条上限都在这里，两个编译分支共用。
    private func write(event: String, fields: [String: Any], redacted: Bool) {
        lock.withLock {
            var entry: [String: Any] = ["time": ISO8601DateFormatter().string(from: Date()), "event": event, "redacted_at_capture": redacted, "data": fields]
            do {
                var data = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .fragmentsAllowed])
                if data.count > 128_000 {
                    entry["data"] = ["omitted": "record exceeds 128 KB", "original_bytes": data.count]
                    data = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])
                }
                data.append(10)
                try prepareDirectory()
                let current = file(0)
                let size = (try? FileManager.default.attributesOfItem(atPath: current.path)[.size] as? NSNumber)?.intValue ?? 0
                if size + data.count > limit {
                    if FileManager.default.fileExists(atPath: file(2).path) { try FileManager.default.removeItem(at: file(2)) }
                    for index in [1, 0] where FileManager.default.fileExists(atPath: file(index).path) {
                        try FileManager.default.moveItem(at: file(index), to: file(index + 1))
                    }
                }
                if !FileManager.default.fileExists(atPath: current.path) {
                    try data.write(to: current, options: .atomic)
                    try protect(current)
                } else {
                    let handle = try FileHandle(forWritingTo: current)
                    defer { try? handle.close() }
                    try handle.seekToEnd(); try handle.write(contentsOf: data)
                }
                failure = nil
            } catch { failure = "日志写入失败，请检查设备存储空间或解锁设备后重试。" }
        }
    }
    private func file(_ index: Int) -> URL { directory.appendingPathComponent("events-\(index).jsonl") }
    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
    private func protect(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }
    public var status: String {
        lock.withLock {
            if let failure { return failure }
            let bytes = (0...2).reduce(0) { total, i in total + ((try? FileManager.default.attributesOfItem(atPath: file(i).path)[.size] as? NSNumber)?.intValue ?? 0) }
            return "本机日志 \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) · 最多保留约 6 MB"
        }
    }
    public func clear() throws {
        try lock.withLock {
            for i in 0...2 where FileManager.default.fileExists(atPath: file(i).path) { try FileManager.default.removeItem(at: file(i)) }
            failure = nil
        }
    }
    public func export(redacted: Bool) throws -> URL {
        try lock.withLock {
            var result = Data()
            let metadata: [String: Any] = ["format": 1, "export_redacted": redacted, "note": "Encrypted/unknown bodies and binary downloads may be represented by summaries; records over 128 KB are omitted. Earlier redacted values cannot be recovered."]
            result.append(try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])); result.append(10)
            for i in [2, 1, 0] {
                guard let data = try? Data(contentsOf: file(i)) else { continue }
                for line in data.split(separator: 10) {
                    guard let object = try? JSONSerialization.jsonObject(with: Data(line)) else { continue }
                    result.append(try JSONSerialization.data(withJSONObject: redacted ? DiagnosticRedactor.clean(object) : object, options: [.sortedKeys])); result.append(10)
                }
            }
            let exports = FileManager.default.temporaryDirectory.appendingPathComponent("CheryDiagnosticExports", isDirectory: true)
            try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
            // Avoid retaining an unbounded set of sensitive snapshots.
            for old in (try? FileManager.default.contentsOfDirectory(at: exports, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                let date = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if (date ?? .distantPast) < Date().addingTimeInterval(-86400) { try? FileManager.default.removeItem(at: old) }
            }
            #if DIST_BUILD
            let url = exports.appendingPathComponent("CheryControl-诊断记录-\(Int(Date().timeIntervalSince1970)).txt")
            #else
            let url = exports.appendingPathComponent("Chery-\(redacted ? "redacted" : "RAW")-\(UUID().uuidString).jsonl")
            #endif
            try result.write(to: url, options: .atomic); try protect(url)
            return url
        }
    }
}

/// 发行版的诊断裁剪。
///
/// 目的不是「不记录」，而是「记用户会遇到的、不记实现怎么做的」。
/// 出问题时用户能导出的是：哪一步失败、失败几次、什么时候、哪台车（尾号），
/// 而拿不到任何能复现钥匙协议的字节、字段布局或指令码。
enum DistDiagnostics {
    /// 全名命中。都是用户能直接感知的事件：登录不上、车辆列表空、控车没反应、更新失败。
    private static let exactEvents: Set<String> = [
        "app.launch",
        "user.login", "user.refresh", "user.sms_request", "session.expired",
        "user.vehicle_data", "user.command", "user.configured_command", "user.query_receipt",
        "command.pre_submit", "command.receipt", "command.dismiss_local",
    ]
    /// 前缀命中（整族都要）。
    private static let eventPrefixes: [String] = [
        "shortcut.", "home_quick_action.", "widget.feedback.", "update.", "key.",
    ]
    /// 字段白名单：全是用户在界面上看得到或在对话里会说出来的东西。
    private static let allowedKeys: Set<String> = [
        "action", "vin", "demo", "busy", "pending", "air_temperature", "air_minutes",
        "kind", "seq", "status", "result", "reasons", "message", "method", "logged_in",
        "temperature", "minutes", "enabled", "redacted", "version", "build", "reason",
        "stage", "attempts", "connected", "rssi",
    ]
    private static let valueLimit = 300

    static func sanitize(event: String, fields: [String: Any]) -> [String: Any]? {
        guard exactEvents.contains(event) || eventPrefixes.contains(where: { event.hasPrefix($0) }) else {
            return nil
        }
        var out: [String: Any] = [:]
        for (key, value) in fields {
            let name = key.lowercased()
            guard allowedKeys.contains(name) else { continue }
            switch value {
            case let flag as Bool:
                out[key] = flag
            case let text as String:
                if name == "vin" {
                    // 完整 VIN 是车辆唯一标识，留尾号足够定位，不落全串。
                    out[key] = text.count >= 6 ? "尾号 " + text.suffix(6) : "—"
                } else {
                    out[key] = text.count > valueLimit ? String(text.prefix(valueLimit)) + "…" : text
                }
            case let number as NSNumber:
                out[key] = number
            default:
                continue   // 字典 / 数组 / Data 一律丢弃：请求参数、报文都在这一类里
            }
        }
        return out
    }
}

public enum DiagnosticRedactor {
    private static func normalized(_ key: String) -> String {
        key.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    private static func sensitive(_ key: String) -> Bool {
        let key = normalized(key)
        let exact: Set<String> = ["pcode", "imagecode", "imagebase64", "iv", "sign", "key", "codeverifier", "lat", "lon", "lng", "hostName".lowercased(),
            "iccid", "imei", "imsi", "blemac", "mac", "macaddress", "sn", "serialnumber", "licensenum", "licenseplate", "platenumber", "owner"]
        return exact.contains(key) || ["globalid", "validatecode", "token", "password", "passwd", "secret", "authorization", "cookie", "signature", "deviceid", "devicecode", "userid", "username", "mobile", "phone", "latitude", "longitude", "location", "coordinate", "address", "email", "verification", "verifycode", "slideverify", "captcha", "smscode", "passcode", "otp", "idcard", "certno", "realname", "ownername", "nickname", "random", "encryptparam", "ciphertext"].contains { key.contains($0) }
    }
    private static func hidePII(_ text: String) -> String {
        var text = text
        // Whole VIN only: do not match substrings of UUIDs, app IDs or ICCIDs.
        for (pattern, replacement) in [
            ("(?<![A-Za-z0-9])[A-HJ-NPR-Z0-9]{13}([A-HJ-NPR-Z0-9]{4})(?![A-Za-z0-9])", "[VIN…$1]"),
            ("(?<![0-9])1[0-9]{10}(?![0-9])", "[PHONE]")
        ] { text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
        return text
    }
    public static func clean(_ value: Any, key: String = "") -> Any {
        if sensitive(key) { return "[REDACTED]" }
        if let dict = value as? [String: Any] { return dict.mapValuesWithKeys { clean($0.value, key: $0.key) } }
        if let array = value as? [Any] { return array.map { clean($0, key: key) } }
        guard var text = value as? String else { return value }
        if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data), json is [String: Any] || json is [Any] { return clean(json) }
        if ["vin", "framevin", "vehiclevin"].contains(normalized(key)) {
            // 已脱敏过的值原样保留：发行版记录时就写成「尾号 XXXX」，
            // 导出再脱敏一次不该把它抹成 [REDACTED]——那样用户报问题时说不清是哪台车。
            if text.contains("[VIN…") || text.hasPrefix("尾号 ") { return text }
            return text.count == 17 ? "[VIN…" + text.suffix(4) + "]" : "[REDACTED]"
        }
        if var url = URLComponents(string: text), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
            url.user = nil; url.password = nil
            url.path = hidePII(url.path)
            url.fragment = nil
            if let items = url.queryItems {
                url.queryItems = items.map { item in
                    let value = clean(item.value ?? "", key: item.name)
                    return URLQueryItem(name: item.name, value: value as? String ?? "[REDACTED]")
                }
            }
            // Endpoint paths are not opaque credentials. Preserve them for diagnosis.
            return url.string ?? "[URL]"
        }
        text = hidePII(text)
        // Local correlation IDs, server sequence and public app ID must survive both
        // capture and a second export-redaction pass. Never exempt arbitrary fields.
        let field = normalized(key)
        if ["id", "requestid", "nonce"].contains(field),
           text.range(of: "^(?:[A-Fa-f0-9]{32}|[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12})$", options: .regularExpression) != nil { return text }
        if field == "appid", text.range(of: "^[0-9]{12,24}$", options: .regularExpression) != nil { return text }
        if field == "seq" {
            // seq is a receipt association key, not an authentication credential.
            return text
        }
        for (pattern, replacement) in [
            ("(?i)(Bearer\\s+)[^\\s,;]+", "$1[REDACTED]"),
            ("(?i)(token|password|secret|验证码|verificationCode)\\s*[:=：]?\\s*[^\\s,;，。]+", "$1=[REDACTED]"),
            ("[A-Za-z0-9_+/=-]{24,}", "[REDACTED]")
        ] { text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
        return text
    }
}
private extension Dictionary where Key == String, Value == Any {
    func mapValuesWithKeys(_ transform: ((key: String, value: Any)) -> Any) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: map { ($0.key, transform($0)) })
    }
}

public struct DiagnosticTransport: HTTPTransport {
    private let base: any HTTPTransport
    private let log: DiagnosticLog
    private let envelopeKey: Data?
    public init(base: any HTTPTransport, log: DiagnosticLog = .shared, envelopeKey: Data? = nil) { self.base = base; self.log = log; self.envelopeKey = envelopeKey }
    private func decoded(_ text: String?) -> Any {
        guard let text else { return NSNull() }
        if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) { return json }
        if let key = envelopeKey, let bytes = Data(base64Encoded: text.replacingOccurrences(of: "-", with: "+")), bytes.count > 16 {
            let iv = Data(bytes.prefix(16)), input = Data(bytes.dropFirst(16))
            var out = Data(count: input.count + 16); var length = 0; let capacity = out.count
            let status = out.withUnsafeMutableBytes { o in input.withUnsafeBytes { i in key.withUnsafeBytes { k in iv.withUnsafeBytes { v in
                CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), k.baseAddress, key.count, v.baseAddress, i.baseAddress, input.count, o.baseAddress, capacity, &length)
            } } } }
            if status == kCCSuccess { out.count = length; if let plain = String(data: out, encoding: .utf8) { return decodedPlain(plain) } }
        }
        return log.redacts ? ["opaque_body_bytes": text.utf8.count] : text
    }
    private func decodedPlain(_ text: String) -> Any {
        if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) { return json }
        return Dictionary(text.split(separator: "&").map { part -> (String, String) in
            let pair = part.split(separator: "=", maxSplits: 1); return (String(pair[0]), pair.count > 1 ? String(pair[1]) : "")
        }, uniquingKeysWith: { _, new in new })
    }
    public func request(method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval) async throws -> HTTPResponse {
        guard log.isEnabled else { return try await base.request(method: method, url: url, headers: headers, body: body, timeout: timeout) }
        let id = UUID().uuidString, start = Date()
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var query: [String: Any] = [:]
        for item in parts?.queryItems ?? [] { query[item.name == "encryptParam" ? "decoded_query" : item.name] = item.name == "encryptParam" ? decoded(item.value) : (item.value ?? "") }
        log.record("http.request", ["id": id, "method": method, "url": (url.scheme ?? "https") + "://" + (url.host ?? "") + url.path, "query": query, "headers": headers, "body": decoded(body), "wire_body": body ?? "", "wire_url": url.absoluteString, "timeout_seconds": timeout])
        do {
            let response: HTTPResponse
            if let network = base as? DiagnosticNetworkTransport {
                response = try await network.request(method: method, url: url, headers: headers, body: body, timeout: timeout, responseHeaders: { fields in
                    log.record("http.response_headers", ["id": id, "headers": fields])
                })
            } else {
                response = try await base.request(method: method, url: url, headers: headers, body: body, timeout: timeout)
            }
            log.record("http.response", ["id": id, "status": response.status, "duration_ms": Int(Date().timeIntervalSince(start) * 1000), "body": decoded(response.body)])
            return response
        } catch {
            let e = error as NSError
            log.record("http.error", ["id": id, "domain": e.domain, "code": e.code, "duration_ms": Int(Date().timeIntervalSince(start) * 1000)])
            throw error
        }
    }
}

/// Native transport keeps SDK wire semantics and makes response headers available to diagnostics.
public final class DiagnosticNetworkTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession
    public init() {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.httpCookieStorage = nil; c.urlCredentialStorage = nil
        session = URLSession(configuration: c, delegate: DiagnosticNoRedirect(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    public func request(method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval) async throws -> HTTPResponse {
        try await request(method: method, url: url, headers: headers, body: body, timeout: timeout, responseHeaders: { _ in })
    }
    public func request(method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval, responseHeaders: @Sendable ([String: String]) -> Void) async throws -> HTTPResponse {
        var request = URLRequest(url: url); request.httpMethod = method
        request.allHTTPHeaderFields = headers; request.httpBody = body.map { Data($0.utf8) }; request.timeoutInterval = timeout
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw CheryError.transport }
            responseHeaders(Dictionary(uniqueKeysWithValues: http.allHeaderFields.map { (String(describing: $0.key), String(describing: $0.value)) }))
            return HTTPResponse(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        } catch { throw CheryError.transport }
    }
}
private final class DiagnosticNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
