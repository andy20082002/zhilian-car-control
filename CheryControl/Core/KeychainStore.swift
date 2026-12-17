import CheryVehicleSDK
import Foundation
import Security

public enum CredentialStoreError: LocalizedError {
    case unavailable
    public var errorDescription: String? { "无法访问本机钥匙串，请解锁设备后重试。未确认指令会继续保留。" }
}

public enum KeychainStore {
    private static let service = "cn.local.CheryControl.v2"

    public static func loadMiniProgramSession() throws -> Session? { try load(account: "mini_program_session", as: Session.self) }
    public static func saveMiniProgramSession(_ value: Session) throws { try save(value.sanitized(), account: "mini_program_session") }
    public static func clearMiniProgramSession() throws { try clear(account: "mini_program_session") }
    public static func loadActiveCherySession() throws -> Session? {
        try UserDefaults.standard.bool(forKey: "chery.miniProgramLogin") ? loadMiniProgramSession() : loadSession()
    }
    public static func loadSession() throws -> Session? {
        try load(account: "session", as: Session.self)
    }

    public static func saveSession(_ session: Session) throws {
        try save(session.sanitized(), account: "session")
    }

    public static func clearSession() throws {
        try clear(account: "session")
    }

    public static func loadTicket() throws -> CommandTicket? {
        try load(account: "pending_ticket", as: CommandTicket.self)
    }

    public static func saveTicket(_ ticket: CommandTicket) throws {
        try save(ticket, account: "pending_ticket")
    }

    public static func clearTicket() throws {
        try clear(account: "pending_ticket")
    }

    public static func loadZhiyunSession() throws -> ZhiyunSession? { try load(account: "zhiyun_session", as: ZhiyunSession.self) }
    public static func saveZhiyunSession(_ session: ZhiyunSession) throws { try save(session, account: "zhiyun_session") }
    public static func loadZhiyunTicket() throws -> CommandTicket? { try load(account: "zhiyun_pending_ticket", as: CommandTicket.self) }
    public static func saveZhiyunTicket(_ ticket: CommandTicket) throws { try save(ticket, account: "zhiyun_pending_ticket") }
    public static func clearZhiyunTicket() throws { try clear(account: "zhiyun_pending_ticket") }

    public static func loadQQSession() throws -> Session? { try load(account: "qq_session", as: Session.self) }
    public static func saveQQSession(_ session: Session) throws { try save(session.sanitized(), account: "qq_session") }
    public static func clearQQSession() throws { try clear(account: "qq_session") }
    public static func loadQQTicket() throws -> CommandTicket? { try load(account: "qq_pending_ticket", as: CommandTicket.self) }
    public static func saveQQTicket(_ ticket: CommandTicket) throws { try save(ticket, account: "qq_pending_ticket") }
    public static func clearQQTicket() throws { try clear(account: "qq_pending_ticket") }
    public static func loadQQBinding() throws -> QQManualBinding? { try load(account: "qq_manual_binding", as: QQManualBinding.self) }
    public static func saveQQBinding(_ value: QQManualBinding?) throws {
        if let value { try save(value, account: "qq_manual_binding") } else { try clear(account: "qq_manual_binding") }
    }
    public static func loadJetourSession() throws -> JSON? { try load(account: "jetour_session", as: JSON.self) }
    public static func saveJetourSession(_ value: JSON) throws { try save(value, account: "jetour_session") }
    public static func loadJetourTicket() throws -> CommandTicket? { try load(account: "jetour_pending_ticket", as: CommandTicket.self) }
    public static func saveJetourTicket(_ value: CommandTicket) throws { try save(value, account: "jetour_pending_ticket") }
    public static func clearJetourTicket() throws { try clear(account: "jetour_pending_ticket") }

    public static func loadJetourControlCode(vin: String) throws -> String? {
        _ = try Vehicle(vin: vin, name: "", platform: "jetour")
        return try load(account: "jetour_control_code." + vin, as: String.self)
    }
    public static func saveJetourControlCode(_ code: String?, vin: String) throws {
        _ = try Vehicle(vin: vin, name: "", platform: "jetour")
        let account = "jetour_control_code." + vin
        guard let code, !code.isEmpty else { try clear(account: account); return }
        guard code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
        try save(code, account: account)
    }

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func load<T: Decodable>(account: String, as type: T.Type) throws -> T? {
        var q = query(account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CredentialStoreError.unavailable
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, account: String) throws {
        let data = try JSONEncoder().encode(value)
        let q = query(account: account)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            let addStatus = SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw CredentialStoreError.unavailable }
        } else if status != errSecSuccess {
            throw CredentialStoreError.unavailable
        }
    }

    private static func clear(account: String) throws {
        let status = SecItemDelete(query(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.unavailable
        }
    }
}
