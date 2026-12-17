#if BLUETOOTH_KEYS_ENABLED
import CheryBLEKeySDK
import CheryVehicleSDK
import Combine
import Foundation
import Security

/// 领料（00 初始化 / 35 查询 / 31 领取）要用的互操作参数。
///
/// 服务地址、AppId、应用指纹、请求体 AES 密钥这四项是**应用级**常量，
/// 与原客户端一致，不含任何账号令牌或设备私钥 —— 它们只说明「请求该怎么拼」，
/// 拿到它们也换不到别人的钥匙（真正的门是账号登录态与车端归属）。
///
/// 12-05 曾把它们挪到服务端加密下发，代价是没换到过配置的设备连请求都拼不出来；
/// 12-07 取消授权码之后，这条下发链路上游没了，于是回归常量，
/// 由 `DKProfileStore` 派生的配置只覆盖车型相关内容。
enum DigitalKeyConstants {
    /// 本机身份私钥、授权材料、开通会话三者分开存放，互不覆盖。
    static let identityNamespace = "cn.local.CheryControl.digitalkey.identity.v1"
    static let authorizedNamespace = "cn.local.CheryControl.digitalkey.authorized.v1"
    static let provisioningService = "cn.local.CheryControl.digitalkey.provisioning.v1"

    /// 与原客户端一致的固定互操作参数。不是账号令牌，也不是设备私钥。
    static let endpoint = URL(string: "https://cloudrivechery.mychery.com/cheryAppData/DKtrans/business")!
    static let appID = "9b1668a095ad05c7"
    static let applicationFingerprint = "C029D143F038AFACE6085CAAAF9AA0C6FE25E2AC"
    /// "1234567887654321" 的 16 字节
    static let parameterKey = Data("1234567887654321".utf8)

    /// 解出来的一组互操作参数。
    struct ProvisioningEndpoint: Sendable {
        let url: URL
        let appID: String
        let fingerprint: String
        let transportKey: Data
    }

    enum ConfigError: LocalizedError, Sendable {
        case incomplete(String)

        var errorDescription: String? {
            switch self {
            case .incomplete(let what):
                return "钥匙服务参数里缺少\(what)。这是应用级常量，说明当前安装包不完整，请换一份安装包重试。"
            }
        }
    }

    /// 从当前配置里取四个参数。
    ///
    /// 优先用本车连接资料派生的那份；资料还没齐时退回内置互操作常量。
    /// 这四项都是应用级参数，与账号、车辆无关，不构成「谁的钥匙」。
    static func resolve(vin: String) async throws -> ProvisioningEndpoint {
        if let profile = DKProfileStore.profile(vin: vin) {
            return try make(from: profile)
        }
        return ProvisioningEndpoint(
            url: endpoint,
            appID: appID,
            fingerprint: applicationFingerprint,
            transportKey: parameterKey)
    }

    private static func make(from p: DKProfile) throws -> ProvisioningEndpoint {
        guard let url = URL(string: p.apiBase + p.apiPath), url.host != nil else {
            throw ConfigError.incomplete("服务地址")
        }
        let appID = p.appId.isEmpty ? Self.appID : p.appId
        let fingerprint = (p.dkFingerprint?.isEmpty == false ? p.dkFingerprint! : applicationFingerprint)
        let key = p.dkParamKey.flatMap { Data(base64Encoded: $0) }.flatMap { $0.count == 16 ? $0 : nil }
            ?? parameterKey
        return ProvisioningEndpoint(
            url: url,
            appID: appID,
            fingerprint: fingerprint,
            transportKey: key)
    }

}

/// 蓝牙钥匙开通流程：00 初始化 → 35 查询 → 31 领取。
/// 刻意不包含任何车辆控制指令；领取成功也不等于实车认证通过。
@MainActor
public final class DigitalKeyService: ObservableObject {
    public enum Step: String {
        case idle, initializing, ready, statusRead, downloading, saved, uncertain, rejected
        public var title: String {
            switch self {
            case .idle: return "未初始化"
            case .initializing: return "初始化中"
            case .ready: return "本机已注册"
            case .statusRead: return "已查询车辆"
            case .downloading: return "领取中"
            case .saved: return "本机已有钥匙材料"
            case .uncertain: return "上次结果不确定"
            case .rejected: return "服务端拒绝"
            }
        }
    }

    @Published public private(set) var step: Step = .idle
    @Published public private(set) var keyStatus: Int?
    @Published public private(set) var allowsDownload = false
    @Published public private(set) var message = "尚未开始。"
    @Published public private(set) var busy = false
    @Published public private(set) var fingerprint = ""
    @Published public private(set) var hasMaterial = false
    @Published public private(set) var accountTail = ""

    private var client: IngeekProvisioningClient?
    private var clientPhone = ""
    private var clientVIN = ""

    /// 只校验「本车连接资料齐不齐」和「当前选的车有没有变」。
    /// 授权码已取消，这里不再有任何凭证判断。
    private func requireAuthorization(vin: String, boundClient: Bool = false) -> Bool {
        guard KeyAccessGate.unlocked(vin: vin) else {
            message = "本车连接资料还不完整，请先在数字钥匙页补全本车标识。"
            return false
        }
        guard !boundClient || clientVIN == vin else {
            message = "车辆已切换，请重新检查当前车辆的领取状态。"
            return false
        }
        return true
    }

    public nonisolated init() {}

    // MARK: - 本机身份

    private func identity() throws -> IngeekTargetDeviceIdentity {
        let storage = try IngeekTargetIdentityKeychain(namespace: DigitalKeyConstants.identityNamespace)
        do {
            return try IngeekTargetDeviceIdentity.loadOrCreate(
                backend: .recoveredAndroidSoftwareClassic, storage: storage)
        } catch IngeekTargetDeviceIdentity.Failure.inconsistentStorage {
            // 记录被清掉、RSA 私钥还留着。那把私钥已经关联不到任何绑定（deviceID 在记录里），
            // 留着只会让每次初始化都卡在"私钥与记录不一致"，所以清掉重建。
            KeyMaterialReset.deleteIdentityPrivateKey()
            return try IngeekTargetDeviceIdentity.loadOrCreate(
                backend: .recoveredAndroidSoftwareClassic, storage: storage)
        }
    }

    /// 只读：展示本机身份指纹与是否已有钥匙材料，不创建、不联网。
    public func loadLocalState() {
        do {
            let storage = try IngeekTargetIdentityKeychain(namespace: DigitalKeyConstants.identityNamespace)
            if let existing = try IngeekTargetDeviceIdentity.loadExisting(
                backend: .recoveredAndroidSoftwareClassic, storage: storage) {
                fingerprint = try existing.publicKeyFingerprint()
            } else {
                fingerprint = ""
            }
        } catch {
            fingerprint = ""
        }
        if let store = try? IngeekAuthorizedKeyStore(namespace: DigitalKeyConstants.authorizedNamespace) {
            hasMaterial = (try? store.load()) != nil
        } else {
            hasMaterial = false
        }
    }

    // MARK: - 账号绑定

    /// 用 App 现有登录态重建开通客户端。换账号后旧会话的绑定校验会失败，需要显式清理。
    public func syncAccount(vin: String) async {
        guard !busy else { return }
        client = nil; clientPhone = ""; clientVIN = ""; allowsDownload = false
        guard requireAuthorization(vin: vin) else { return }
        busy = true
        defer { busy = false }
        do {
            let session = try KeychainStore.loadActiveCherySession()
            guard let session else { message = "本机没有登录态，先回主界面登录。"; return }
            let token = session.sdk["sdk_token"]?.text ?? ""
            let dtsp = session.sdk["dtspUserId"]?.text ?? ""
            accountTail = String(session.phone.suffix(4))
            guard token.count > 20, !dtsp.isEmpty else {
                message = "登录态缺少 sdk_token 或 dtspUserId，请回主界面刷新一次车辆列表后再来。"
                return
            }
            let credentials = try IngeekProvisioningCredentials(
                phone: session.phone, dtspUserID: dtsp, sdkToken: token)
            // 四个互操作参数来自加密下发，源码里不再有明文；拿不到就到这里为止，
            // 下面「② 初始化本机身份」会因为没有 client 而不可点。
            let endpoint = try await DigitalKeyConstants.resolve(vin: vin)
            let configuration = try IngeekProvisioningConfiguration(
                endpoint: endpoint.url,
                appID: endpoint.appID,
                transportKey: endpoint.transportKey,
                applicationFingerprint: endpoint.fingerprint)
            let cached = try DigitalKeySessionStore.load()
            let client = try IngeekProvisioningClient(
                configuration: configuration,
                session: cached,
                credentials: cached == nil ? nil : credentials,
                persistSession: { value in try DigitalKeySessionStore.save(value) })
            self.client = client
            clientPhone = session.phone
            clientVIN = vin
            let status = await client.status()
            apply(status)
            loadLocalState()
            if cached == nil {
                // 本地没有开通会话时，status() 只能吐出 SDK 的初始态文案
                // （"尚未初始化蓝牙钥匙 SDK"），读起来像报错，其实是"还没注册过"。
                #if DIST_BUILD
                message = "这台手机还没登记过钥匙。点上面的「领取钥匙」就行，不用管细节。"
                #else
                message = "本机还没有注册蓝牙钥匙身份（本地无开通会话）。下一步：点 ② 初始化本机身份。"
                #endif
            } else if step != .uncertain {
                message = status.message
            }
        } catch IngeekProvisioningError.bindingMismatch {
            message = "本机保存的开通会话属于另一个账号或另一台设备身份，已阻止继续。需要先在下方清理开通会话。"
        } catch {
            message = Self.explain(error)
        }
    }

    // MARK: - 37 车辆蓝牙标识（只读）

    /// 37 只取「本车原始蓝牙 ID」，不下发钥匙、不改动发放状态。
    /// 它解决的是「车辆列表没带 bleMac」这一类卡点，替代让用户手工抄 MAC。
    enum VehicleLookupError: LocalizedError {
        case notSignedIn
        case notRegistered
        case sessionMismatch
        case noIdentifierReturned

        var errorDescription: String? {
            switch self {
            case .notSignedIn:
                return "本机没有可用的登录态，先回主界面刷新一次车辆列表。"
            case .notRegistered:
                return "这台手机还没登记过钥匙（缺 00 会话）。先在「检查与领取钥匙」完成一次，再来补全资料。"
            case .sessionMismatch:
                return "本机保存的开通会话属于另一个账号或设备，先清理开通会话再试。"
            case .noIdentifierReturned:
                return "奇瑞返回了车辆信息，但没有可用的原始蓝牙 ID（bleMac 为空或格式不符）。"
            }
        }
    }

    /// 按 VIN 向奇瑞领料服务查本车原始蓝牙 ID（operation 37）。
    ///
    /// 与领料共用同一套登录态和加密下发参数；只做一次查询并返回归一化的
    /// 十二位十六进制，不写任何缓存——写不写由调用方决定。
    public func fetchVehicleBLEIdentifier(vin: String) async throws -> String {
        guard let session = try KeychainStore.loadActiveCherySession() else {
            throw VehicleLookupError.notSignedIn
        }
        let token = session.sdk["sdk_token"]?.text ?? ""
        let dtsp = session.sdk["dtspUserId"]?.text ?? ""
        guard token.count > 20, !dtsp.isEmpty else { throw VehicleLookupError.notSignedIn }
        let credentials = try IngeekProvisioningCredentials(
            phone: session.phone, dtspUserID: dtsp, sdkToken: token)
        let endpoint = try await DigitalKeyConstants.resolve(vin: vin)
        let configuration = try IngeekProvisioningConfiguration(
            endpoint: endpoint.url, appID: endpoint.appID,
            transportKey: endpoint.transportKey, applicationFingerprint: endpoint.fingerprint)
        let cached = try DigitalKeySessionStore.load()
        let client: IngeekProvisioningClient
        do {
            client = try IngeekProvisioningClient(
                configuration: configuration,
                session: cached,
                credentials: cached == nil ? nil : credentials,
                persistSession: { value in try DigitalKeySessionStore.save(value) })
        } catch let error as IngeekProvisioningError {
            if case .bindingMismatch = error { throw VehicleLookupError.sessionMismatch }
            throw error
        }
        let record: IngeekVehicleInfoRecord
        do {
            record = try await client.vehicleInfo(vin: vin)
        } catch let error as IngeekProvisioningError {
            if case .notInitialized = error { throw VehicleLookupError.notRegistered }
            throw error
        }
        guard let raw = record.bleMAC ?? record.bleIdentifier else {
            throw VehicleLookupError.noIdentifierReturned
        }
        return raw
    }

    private func apply(_ status: IngeekProvisioningStatus) {
        step = Step(rawValue: status.stage) ?? .idle
        keyStatus = status.keyStatus
        allowsDownload = status.allowsDownload
    }

    // MARK: - 00 初始化（一次性）

    public func initializeIdentity(vin: String) async {
        guard !busy else { return }
        guard requireAuthorization(vin: vin, boundClient: true) else { return }
        guard let client else { message = "先读取账号。"; return }
        busy = true
        defer { busy = false }
        do {
            let identity = try identity()
            fingerprint = try identity.publicKeyFingerprint()
            let session = try KeychainStore.loadActiveCherySession()
            guard let session else { message = "本机没有登录态。"; return }
            let credentials = try IngeekProvisioningCredentials(
                phone: session.phone,
                dtspUserID: session.sdk["dtspUserId"]?.text ?? "",
                sdkToken: session.sdk["sdk_token"]?.text ?? "")
            let status = try await client.initialize(for: identity, credentials: credentials)
            apply(status)
            message = "✅ " + status.message + "\n本机身份已注册到钥匙服务，接下来查询车辆授权。"
        } catch {
            let current = await client.status()
            apply(current)
            message = Self.explain(error)
        }
    }

    // MARK: - 35 查询（只读）

    public func queryKeyStatus(vin: String) async {
        guard !busy else { return }
        guard requireAuthorization(vin: vin, boundClient: true) else { return }
        guard let client else { message = "先读取账号。"; return }
        busy = true
        defer { busy = false }
        do {
            let status = try await client.keyStatus(vin: vin)
            apply(status)
            message = status.message
        } catch {
            message = Self.explain(error)
        }
    }

    // MARK: - 31 领取（一次性写操作）

    public func claimKey(vin: String) async {
        guard !busy else { return }
        guard requireAuthorization(vin: vin, boundClient: true) else { return }
        guard let client else { message = "先读取账号。"; return }
        guard allowsDownload else { message = "当前状态不允许领取，请先查询车辆钥匙状态。"; return }
        busy = true
        defer { busy = false }
        do {
            let identity = try identity()
            let store = try IngeekAuthorizedKeyStore(namespace: DigitalKeyConstants.authorizedNamespace)
            let receipt = try await client.downloadAndSave(vin: vin, identity: identity, store: store)
            hasMaterial = true
            let status = await client.status()
            apply(status)
            step = .saved
            message = "✅ 钥匙材料已下载并通过本机校验（\(receipt.keyBits) 位，VIN 尾号 \(receipt.vinSuffix)）。\n还没有和车做过蓝牙握手，也不代表能解锁。"
        } catch {
            message = Self.explain(error)
        }
    }

    // MARK: - 清理

    /// 只清开通会话（Authorization 与阶段记录），不动本机私钥、不动已领取的钥匙材料。
    public func resetProvisioningSession() {
        DigitalKeySessionStore.clear()
        client = nil
        clientVIN = ""
        step = .idle
        keyStatus = nil
        allowsDownload = false
        message = "已清理开通会话。本机私钥与已领取材料保留。"
    }

    static func explain(_ error: Error) -> String {
        if let value = error as? DigitalKeyConstants.ConfigError {
            return value.errorDescription ?? "钥匙配置不可用。"
        }
        if let value = error as? IngeekProvisioningError {
            switch value {
            case .http(let code): return "钥匙服务 HTTP \(code)。"
            case .business(let code): return "钥匙服务业务码 \(code)（可能是登录态失效，回主界面刷新车辆列表后再试）。"
            case .transport: return "网络请求失败，检查网络后重试。"
            case .invalidVIN: return "VIN 不合法。"
            case .alreadyAttempted: return "这台车在本机已有领取记录，不会重复领取。"
            case .existingMaterial: return "本机已有钥匙材料，不会覆盖。"
            case .staleStatus: return "钥匙状态已过期，请重新查询。"
            case .downloadNotAllowed: return "当前状态不允许领取。"
            case .notInitialized: return "尚未完成本机初始化。"
            case .bindingMismatch: return "账号或本机身份与已保存会话不匹配。"
            case .busy: return "已有操作在进行。"
            case .storage: return "写入本机安全存储失败，请确认设备已解锁。"
            case .uncertain: return "上次结果不确定，请勿重复操作，先核实车辆钥匙状态。"
            default: return value.description
            }
        }
        if let value = error as? IngeekTargetDeviceIdentity.Failure {
            switch value {
            case .storageUnavailable: return "钥匙串不可用，请确认设备已解锁。"
            case .inconsistentStorage: return "本机身份数据不完整（私钥与记录不一致），已停止以免覆盖。"
            case .profileMismatch: return "本机身份与所需类型不匹配。"
            default: return "本机身份处理失败。"
            }
        }
        if let value = error as? IngeekAuthorizedKeyImport.Failure {
            switch value {
            case .wrongTarget: return "下载材料不是发给本机身份的，已丢弃。"
            case .accountMismatch: return "下载材料与当前账号不一致，已丢弃。"
            case .keyWidthMismatch: return "钥匙长度不符，已丢弃。"
            case .replacementNotAllowed: return "本机已有另一把钥匙材料，不允许替换。"
            case .storageUnavailable: return "钥匙串写入失败，请确认设备已解锁。"
            default: return "钥匙材料校验失败，已丢弃。"
            }
        }
        return String(describing: error)
    }
}

/// 开通会话（Authorization 轮换结果、阶段、领取记录）单独存一条钥匙串记录。
enum DigitalKeySessionStore {
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: DigitalKeyConstants.provisioningService,
         kSecAttrAccount as String: "session-v1"]
    }

    static func load() throws -> IngeekProvisioningSession? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(IngeekProvisioningSession.self, from: data)
    }

    static func save(_ session: IngeekProvisioningSession) throws {
        let data = try JSONEncoder().encode(session)
        let query = base
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add.merge(attributes) { _, new in new }
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw IngeekProvisioningError.storage }
            return
        }
        guard status == errSecSuccess else { throw IngeekProvisioningError.storage }
    }

    static func clear() {
        SecItemDelete(base as CFDictionary)
    }
}

#endif
