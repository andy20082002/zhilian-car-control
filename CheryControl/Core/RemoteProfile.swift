#if BLUETOOTH_KEYS_ENABLED
//
//  RemoteProfile.swift
//  CheryControl
//
//  数字钥匙「连接参数」。
//
//  ## 2026-12-07 起：不再有授权码，也不再向服务端要配置
//
//  原来的设计是「填授权码 → 服务端按 VIN 下发一份加密配置」，好处是关键参数
//  不落进二进制；代价是把「能不能连」绑在了一颗码上：没码的人连资料都补齐不了。
//
//  现在这些参数全部由**本车已核实的资料**在本地派生：
//  - 广播名（CHR + 12 位）= 原始 BLE ID 经 SHA256 派生，来源是车辆列表或 operation 37；
//  - 配对码类型、名称类型只认显式声明，缺失就报缺，不猜；
//  - 领料（00/35/31）要的 appId / 应用指纹 / 请求密钥是**应用级**互操作常量，
//    与账号、车辆无关，本来就该在包里。
//
//  这里不再有任何联网请求，`profile(vin:)` 只读本机已存的事实。
//

#if canImport(UIKit)
import Foundation
import Security
import UIKit

// MARK: - 配置模型

public struct DKProfile: Codable, Sendable, Equatable {
    public var v: Int
    public var vin: String
    /// 车端广播名前缀，正常是 "CHR"。
    public var blePrefix: String
    /// 车端广播名后缀（12 位十六进制）——**这就是那把「名字」**。
    public var bleSuffix: String
    public var rssiThreshold: Int
    /// 状态帧里状态字的起始下标。
    public var statusOffset: Int
    public var statusLength: Int
    public var appId: String
    public var companyId: String
    public var apiBase: String
    public var apiPath: String
    public var model: String?
    public var keyId: String?
    /// 已核实的原始六字节 BLE ID；不是广播名后缀。旧配置缺失时保留 nil。
    public var rawBLEIdentifier: String?
    /// 原厂配对码算法类型；缺失不猜测为 2。
    public var pairCodeType: Int?
    /// 原厂广播名称派生类型；提供时必须与本机已支持的类型一致。
    public var bleNameType: Int?
    /// 领料服务（00/35/31）的两个凭据：
    /// - `dkFingerprint`：请求头里的应用指纹
    /// - `dkParamKey`：请求体 AES 密钥的 base64（16 字节）
    ///
    /// 都是**应用级**常量（与原客户端一致），不含账号令牌或设备私钥。
    public var dkFingerprint: String?
    public var dkParamKey: String?
    /// 过期时间（Unix 秒）。本地派生的配置用远期时间，不参与吊销。
    public var exp: TimeInterval

    public var bleFullName: String { blePrefix + bleSuffix }

    public var isExpired: Bool { Date().timeIntervalSince1970 > exp }
    /// 提前一小时算「快过期」。
    public var needsRenew: Bool { Date().timeIntervalSince1970 > exp - 3600 }
    /// 领料要用的两个凭据齐不齐。
    public var hasProvisioningInterop: Bool {
        !(dkFingerprint ?? "").isEmpty && !(dkParamKey ?? "").isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case v, vin, blePrefix, bleSuffix, rssiThreshold, statusOffset, statusLength
        case appId, companyId, apiBase, apiPath, model, keyId, exp
        case dkFingerprint, dkParamKey
        case rawBLEIdentifier, pairCodeType, bleNameType
    }
}

// MARK: - 存取

public enum DKProfileStore {

    // MARK: 互操作常量
    //
    // 与原客户端一致的固定参数。不是账号令牌，也不是设备私钥：
    // appId 标识「哪个 App」，companyId 是车厂号，指纹是应用指纹，
    // 请求密钥是请求体的 AES 密钥（16 字节，base64）。
    // 它们对所有账号、所有车辆都一样，所以只能放在包里。

    static let interopAPIBase = "https://cloudrivechery.mychery.com"
    static let interopAPIPath = "/cheryAppData/DKtrans/business"
    static let interopAppID = "9b1668a095ad05c7"
    static let interopCompanyID = "001014006"
    static let interopFingerprint = "C029D143F038AFACE6085CAAAF9AA0C6FE25E2AC"
    /// "1234567887654321" 的 base64。
    static let interopParamKey = "MTIzNDU2Nzg4NzY1NDMyMQ=="
    static let interopRSSI = -78
    static let interopStatusOffset = 8
    static let interopStatusLength = 4
    /// 2100-01-01。本地派生的配置不过期；过期语义只对旧版本留下的缓存有意义。
    static let localExpiry: TimeInterval = 4_102_444_800

    // MARK: 状态

    private static let lock = NSLock()
    private static var activeProfile: DKProfile?
    private static var lastError: String?

    /// 当前激活的配置。`IngeekVendorConstants` 直接读它。
    public static var active: DKProfile? {
        lock.lock(); defer { lock.unlock() }
        return activeProfile
    }

    public static var lastFailure: String? {
        lock.lock(); defer { lock.unlock() }
        return lastError
    }

    public static func activate(_ profile: DKProfile?) {
        lock.lock()
        activeProfile = profile
        lock.unlock()
        if let p = profile {
            appendTrace("· 连接参数就绪：\(p.bleFullName)  rssi≥\(p.rssiThreshold)")
        } else {
            appendTrace("· 连接参数已清空（广播名拼不出来，将无法连接）")
        }
    }

    // MARK: 解析

    /// 当前车辆的连接参数。先看本车已核实资料，再退回旧版本留下的缓存。
    ///
    /// 只读本机事实，不联网、不校验任何码。
    public static func profile(vin requestedVIN: String) -> DKProfile? {
        let vin = requestedVIN.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !vin.isEmpty else { return nil }
        if let derived = derived(vin: vin) { return derived }
        if let cached = cached(vin: vin), !cached.isExpired { return cached }
        return nil
    }

    /// 由本车已核实的资料派生连接参数。
    ///
    /// 缺广播名就返回 nil —— 绝不拿别的车、也绝不拿 VIN 现编一个名字。
    /// 配对码类型 / 名称类型**不从资料外推**，缺就留给 `resolve()` 去报缺。
    private static func derived(vin: String) -> DKProfile? {
        guard let name = try? SelfPairingConfigurationStore.expectedName(vin: vin) else { return nil }
        let diagnostics = SelfPairingConfigurationStore.diagnostics(vin: vin)
        return DKProfile(
            v: 2,
            vin: vin,
            blePrefix: String(name.prefix(3)),
            bleSuffix: String(name.dropFirst(3)),
            rssiThreshold: interopRSSI,
            statusOffset: interopStatusOffset,
            statusLength: interopStatusLength,
            appId: interopAppID,
            companyId: interopCompanyID,
            apiBase: interopAPIBase,
            apiPath: interopAPIPath,
            model: nil,
            keyId: nil,
            rawBLEIdentifier: SelfPairingConfigurationStore.rawIdentifier(vin: vin),
            pairCodeType: nil,
            bleNameType: diagnostics.cloudNameType,
            dkFingerprint: interopFingerprint,
            dkParamKey: interopParamKey,
            exp: localExpiry
        )
    }

    /// 同步激活本车连接参数。给同步的前置检查（`KeyAccessGate`）用。
    ///
    /// M1E 的原厂适配分支在 `resolve()` 里要求「当前有一份新鲜的配置」，
    /// 冷启动时 `active` 还是 nil，所以必须先激活再解析，否则会被判成过期。
    @discardableResult
    public static func activateLocal(vin: String) -> Bool {
        let vin = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !vin.isEmpty else { return false }
        guard let p = profile(vin: vin) else { return false }
        if active != p { activate(p) }
        return true
    }

    /// 确保指定 VIN 的参数已激活。成功返回 true。
    ///
    /// `force` 保留原语义：用户刚点了「更新车辆资料」，必须按当前资料重新派生一次，
    /// 否则页面看到的是上一轮的结果。
    @discardableResult
    public static func ensure(vin: String, force: Bool = false) async -> Bool {
        let vin = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !vin.isEmpty else {
            lock.lock(); lastError = "未选择车辆"; lock.unlock()
            return false
        }
        if !force, let active, active.vin == vin { return true }

        if activateLocal(vin: vin) {
            lock.lock(); lastError = nil; lock.unlock()
            return true
        }

        lock.lock(); lastError = "本车连接资料还不完整"; lock.unlock()
        if active?.vin == vin { activate(nil) }
        appendTrace("⚠️ 本车连接资料不完整，广播名拼不出来")
        return false
    }

    // MARK: 旧缓存（只读，兼容升级前存的配置）

    public static func cached(vin: String) -> DKProfile? {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: cacheAccount(vin),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let p = try? JSONDecoder().decode(DKProfile.self, from: data) else { return nil }
        return p
    }

    private static let service = "cn.local.CheryControl.dkprofile"
    private static func cacheAccount(_ vin: String) -> String { "profile_" + vin }

    /// 供设置页手动清除（换账号、换车时用）。
    public static func reset() {
        lock.lock()
        let vin = activeProfile?.vin
        activeProfile = nil
        lastError = nil
        lock.unlock()
        guard let vin else { return }
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: cacheAccount(vin),
        ]
        SecItemDelete(q as CFDictionary)
    }

    private static func appendTrace(_ line: String) {
        IngeekVendorBridge.appendTrace(line)
    }
}

#endif

#endif
