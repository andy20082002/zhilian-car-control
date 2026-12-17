#if BLUETOOTH_KEYS_ENABLED
#if canImport(UIKit)
import Foundation
import CoreFoundation

/// Stores only verified per-vehicle pairing inputs. It neither obtains account
/// authorization nor makes requests, and never borrows another VIN's profile.
enum SelfPairingConfigurationStore {
    enum ConfigurationError: LocalizedError {
        case missingVIN
        case missingTarget
        case missingNameType
        case invalidTarget
        case targetMismatch
        case expiredProfile
        case missingIdentifier
        case missingType
        case unsupportedNameType
        case invalidCache

        var errorDescription: String? {
            switch self {
            case .missingVIN: return "请先选择本次配对的车辆。"
            case .missingTarget: return "还没有这辆车的蓝牙广播目标，请先读取本车云端资料或选择本车广播。"
            case .missingNameType: return "缺少本车蓝牙名称类型，不能仅凭原始 ID 推测广播名；请先核实云端配置。"
            case .invalidTarget: return "本车广播名配置无效，需要 CHR 加十二位十六进制后缀。"
            case .targetMismatch: return "配对配置与当前车辆广播名不一致，请核对本车资料后重新保存。"
            case .expiredProfile: return "这辆车的远程钥匙配置已过期，请重新获取配置或填写已核实的本车配对资料。"
            case .missingIdentifier: return "缺少本车原始蓝牙 ID，请填写云端原始 BLE ID，不能使用广播名后缀替代。"
            case .missingType: return "缺少本车配对码类型，请核实后填写；只有原始蓝牙 ID 还不能确定算法。"
            case .unsupportedNameType: return "这辆车的蓝牙名称类型尚未支持，不能套用现有配对算法。"
            case .invalidCache: return "本车配对配置缓存不完整或关联不一致，请核对后重新保存。"
            }
        }
    }

    private static let cachePrefix = "dk.selfPairing.configuration."
    private static let cloudPrefix = "dk.selfPairing.cloudMetadata."
    private static let legacyRawPrefix = "dk.vendor.rawBLEIdentifier."
    private static let legacyTypePrefix = "dk.vendor.pairCodeType."

    private struct CloudRecord {
        let target: SelfKeyTarget
        let pairCodeType: Int?
        let bleNameType: Int?
        let legacyPreset: CheryLegacyBLEPreset?
    }

    /// Recover only this VIN's known target. An explicitly entered malformed
    /// name is an error, not permission to pick another nearby CHR peripheral.
    static func expectedName(vin: String, explicitName: String = "", metadata: VehicleBLEMetadata? = nil) throws -> String {
        let vin = try canonicalVIN(vin)
        if let metadata, try canonicalVIN(metadata.vin) != vin { throw ConfigurationError.targetMismatch }
        if let explicit = nonempty(explicitName) { return try canonicalName(explicit) }
        let profile = freshProfile(vin: vin)
        if let profile, let target = try profileTargetName(profile) { return target }
        if let cloud = try cloudRecord(vin: vin) { return cloud.target.advertisedName }
        if let stored = UserDefaults.standard.object(forKey: cachePrefix + vin) {
            guard let record = stored as? [String: Any], record["vin"] as? String == vin,
                  let name = nonempty(record["expectedName"] as? String),
                  let raw = nonempty(record["rawIdentifier"] as? String) else { throw ConfigurationError.invalidCache }
            let savedName = try canonicalName(name)
            let target = try SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(savedName.dropFirst(3)))
            return target.advertisedName
        }
        // No known name: derive only from an explicitly declared name type 2.
        // A pairCodeType or dkType value is not a substitute for bleNameType.
        if let metadata {
            guard let raw = nonempty(metadata.rawIdentifier) else { throw ConfigurationError.missingIdentifier }
            return try derivedName(raw: raw, nameType: metadata.legacyCheryPreset?.sdkNameType ?? metadata.bleNameType)
        }
        if let profile, let raw = nonempty(profile.rawBLEIdentifier) {
            return try derivedName(raw: raw, nameType: profile.bleNameType)
        }
        if profile == nil, !matchingProfiles(vin: vin).isEmpty { throw ConfigurationError.expiredProfile }
        throw ConfigurationError.missingTarget
    }

    /// A read-only cloud result contributes inputs, never a new key or a
    /// guessed algorithm. Unknown types remain absent in the saved record.
    static func record(metadata: VehicleBLEMetadata, vin: String, expectedName: String,
                       verifiedVehicleList: Bool = false) throws {
        let vin = try canonicalVIN(vin)
        guard try canonicalVIN(metadata.vin) == vin else { throw ConfigurationError.targetMismatch }
        let expected = try Self.expectedName(vin: vin, explicitName: expectedName, metadata: metadata)
        guard let raw = nonempty(metadata.rawIdentifier) else { throw ConfigurationError.missingIdentifier }
        let target = try SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(expected.dropFirst(3)))
        var record: [String: Any] = [
            "version": 2, "vin": vin, "expectedName": expected,
            "rawIdentifier": target.rawIdentifier
        ]
        if let type = metadata.pairCodeType { record["pairCodeType"] = type }
        if let type = metadata.bleNameType { record["bleNameType"] = type }
        if let model = nonempty(metadata.modelCode) { record["modelCode"] = model }
        if let type = metadata.dkType { record["dkType"] = type }
        if let prefix = metadata.bleNamePrefix { record["bleNamePrefix"] = prefix }
        if let type = metadata.bleLocationType { record["bleLocationType"] = type }
        if let type = metadata.bleAdvertisingType { record["bleAdvertisingType"] = type }
        if let preset = metadata.legacyCheryPreset {
            // A page reload / a selected cached car must not establish new
            // protocol provenance. Only a successful Chery list read may do
            // that. An identical previously verified snapshot survives reload.
            var previous = UserDefaults.standard.dictionary(forKey: cloudPrefix + vin) ?? [:]
            let previousPreset = previous.removeValue(forKey: "legacyPreset") as? String
            let sameSnapshot = previousPreset == preset.rawValue && NSDictionary(dictionary: previous).isEqual(to: record)
            if verifiedVehicleList || sameSnapshot { record["legacyPreset"] = preset.rawValue }
        }
        // Explicit unsupported types are retained so an old manual type 2
        // cannot hide the latest cloud declaration during resolve/save.
        UserDefaults.standard.set(record, forKey: cloudPrefix + vin)
    }

    /// 写入一条来自 operation 37 的已核实原始 ID。
    ///
    /// 名称由「原始 ID + 名称类型」确定性派生，所以类型必须显式给 2，或取本车
    /// 有效配置里已声明的 2；两者都没有就整条拒绝，绝不用 ID 猜类型。
    /// 已记录的配对码类型不会因为这次补全被清掉。
    static func record(rawIdentifier: String, nameType: Int?, vin: String) throws {
        let vin = try canonicalVIN(vin)
        guard let declared = nameType ?? freshProfile(vin: vin)?.bleNameType else {
            throw ConfigurationError.missingNameType
        }
        guard declared == 2 else { throw ConfigurationError.unsupportedNameType }
        guard let raw = SelfKeyTarget.normalized(rawIdentifier) else {
            throw SelfKeyTarget.ValidationError.badIdentifier
        }
        let expected = try canonicalName("CHR" + SelfKeyTarget.derivedSuffix(forRaw: raw))
        let target = try SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(expected.dropFirst(3)))
        var record: [String: Any] = [
            "version": 1, "vin": vin, "expectedName": expected,
            "rawIdentifier": target.rawIdentifier, "bleNameType": declared,
            "identifierSource": "operation37"
        ]
        if let type = freshProfile(vin: vin)?.pairCodeType ?? (try? cloudRecord(vin: vin))?.pairCodeType {
            record["pairCodeType"] = type
        }
        UserDefaults.standard.set(record, forKey: cloudPrefix + vin)
    }

    /// UI prefill only. A raw ID is not a complete executable configuration.
    /// It is always selected by this VIN, and checked against its own target.
    static func rawIdentifier(vin: String) -> String? {
        guard let vin = try? canonicalVIN(vin) else { return nil }
        if let profile = freshProfile(vin: vin), let raw = nonempty(profile.rawBLEIdentifier) {
            guard let name = try? profileTargetName(profile),
                  let target = try? SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(name.dropFirst(3))) else { return nil }
            return target.rawIdentifier
        }
        if let cloud = try? cloudRecord(vin: vin) { return cloud.target.rawIdentifier }
        if let record = UserDefaults.standard.dictionary(forKey: cachePrefix + vin),
           record["vin"] as? String == vin,
           let raw = nonempty(record["rawIdentifier"] as? String),
           let name = record["expectedName"] as? String,
           let expected = try? canonicalName(name),
           let target = try? SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(expected.dropFirst(3))) {
            return target.rawIdentifier
        }
        return UserDefaults.standard.string(forKey: legacyRawPrefix + vin).flatMap(SelfKeyTarget.normalized)
    }

    /// 只读诊断：只回答「有没有」，不回传任何完整标识。
    /// 用于普通界面定位到底卡在奇瑞资料、本机云端配置，还是本机缓存。
    struct Diagnostics {
        var cloudRawTail: String?
        var cloudPairCodeType: Int?
        var cloudNameType: Int?
        var profilePresent = false
        var profileExpired = false
        var localRawTail: String?
        var localPairCodeType: Int?
        var localConfirmed = false
        var legacyPresent = false
        var algorithmSource: PairCode.Configuration.Source?
    }

    static func diagnostics(vin: String) -> Diagnostics {
        var result = Diagnostics()
        guard let vin = try? canonicalVIN(vin) else { return result }
        if let cloud = try? cloudRecord(vin: vin) {
            result.cloudRawTail = tail(cloud.target.rawIdentifier)
            result.cloudPairCodeType = cloud.pairCodeType
            result.cloudNameType = cloud.bleNameType
        }
        let profiles = matchingProfiles(vin: vin)
        result.profilePresent = !profiles.isEmpty
        result.profileExpired = !profiles.isEmpty && freshProfile(vin: vin) == nil
        if let record = UserDefaults.standard.dictionary(forKey: cachePrefix + vin),
           record["vin"] as? String == vin {
            if let raw = nonempty(record["rawIdentifier"] as? String) { result.localRawTail = tail(raw) }
            result.localPairCodeType = explicitInteger(record["pairCodeType"])
            result.localConfirmed = nonempty(record["confirmedRawIdentifier"] as? String) != nil
        }
        result.legacyPresent = nonempty(UserDefaults.standard.string(forKey: legacyRawPrefix + vin)) != nil
        if let name = try? expectedName(vin: vin), let resolved = try? resolve(vin: vin, expectedName: name) {
            result.algorithmSource = resolved.source
        }
        return result
    }

    private static func tail(_ identifier: String) -> String {
        let value = identifier.uppercased()
        return value.count <= 4 ? value : "…" + String(value.suffix(4))
    }

    static func resolve(vin: String, expectedName: String) throws -> PairCode.Configuration {
        let vin = try canonicalVIN(vin)
        let expected = try Self.expectedName(vin: vin, explicitName: expectedName)
        let defaults = UserDefaults.standard
        let profiles = matchingProfiles(vin: vin)
        let fresh = freshProfile(vin: vin)
        let cloud = try cloudRecord(vin: vin)
        if let cloud { try validateCloud(cloud, expectedName: expected) }
        if let fresh { try validateProfile(fresh, expectedName: expected, cloud: cloud) }
        let preferredRaw = nonempty(fresh?.rawBLEIdentifier) ?? cloud?.target.rawIdentifier
        let declaredType = fresh?.pairCodeType ?? cloud?.pairCodeType
        if let cloud, cloud.legacyPreset != nil {
            guard fresh != nil else { throw ConfigurationError.expiredProfile }
            return try PairCode.Configuration(rawIdentifier: cloud.target.rawIdentifier,
                advertisedSuffix: expected, pairCodeType: 2, source: .cheryM1EIOS)
        }
        if let raw = preferredRaw, let type = declaredType {
            return try PairCode.Configuration(rawIdentifier: raw, advertisedSuffix: expected, pairCodeType: type)
        }

        if let stored = defaults.object(forKey: cachePrefix + vin) {
            guard let record = stored as? [String: Any], record["vin"] as? String == vin,
                  let name = record["expectedName"] as? String,
                  let raw = nonempty(record["rawIdentifier"] as? String) else { throw ConfigurationError.invalidCache }
            let savedName = try canonicalName(name)
            let target = try SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(savedName.dropFirst(3)))
            let type = explicitInteger(record["pairCodeType"])
            if let cloud {
                // A new explicit manual confirmation can fill a missing cloud
                // type, but only for the exact same VIN, target and raw bytes.
                // Old manual records have no confirmedRawIdentifier marker.
                let confirmed = record["confirmedRawIdentifier"] as? String
                guard savedName == expected,
                      target.rawIdentifier == cloud.target.rawIdentifier,
                      confirmed == target.rawIdentifier,
                      preferredRaw.flatMap(SelfKeyTarget.normalized) == target.rawIdentifier,
                      let type else { throw ConfigurationError.missingType }
                return try PairCode.Configuration(rawIdentifier: target.rawIdentifier, advertisedSuffix: expected, pairCodeType: type)
            }
            guard savedName == expected else { throw ConfigurationError.targetMismatch }
            guard let type = declaredType ?? type else { throw ConfigurationError.missingType }
            return try PairCode.Configuration(rawIdentifier: preferredRaw ?? target.rawIdentifier,
                advertisedSuffix: expected, pairCodeType: type)
        }

        // Raw-only legacy entries never imply type 2. With a current cloud
        // record lacking type, old legacy confirmations are not inherited.
        if cloud != nil { throw ConfigurationError.missingType }
        let legacyRaw = nonempty(defaults.string(forKey: legacyRawPrefix + vin))
        if let raw = preferredRaw ?? legacyRaw {
            guard let type = declaredType ?? explicitInteger(defaults.object(forKey: legacyTypePrefix + vin)) else {
                throw ConfigurationError.missingType
            }
            return try PairCode.Configuration(rawIdentifier: raw, advertisedSuffix: expected, pairCodeType: type)
        }
        if fresh == nil, !profiles.isEmpty { throw ConfigurationError.expiredProfile }
        throw ConfigurationError.missingIdentifier
    }

    static func save(rawIdentifier: String, type: Int, vin: String, expectedName: String) throws {
        let vin = try canonicalVIN(vin)
        let expected = try Self.expectedName(vin: vin, explicitName: expectedName)
        let configuration = try PairCode.Configuration(rawIdentifier: rawIdentifier,
            advertisedSuffix: expected, pairCodeType: type)
        let cloud = try cloudRecord(vin: vin)
        if let fresh = freshProfile(vin: vin) { try validateProfile(fresh, expectedName: expected, cloud: cloud) }
        if let cloud {
            try validateCloud(cloud, expectedName: expected)
            guard cloud.target.rawIdentifier == configuration.target.rawIdentifier else { throw ConfigurationError.targetMismatch }
        }
        let defaults = UserDefaults.standard
        defaults.set([
            "version": 1, "vin": vin, "expectedName": expected,
            "rawIdentifier": configuration.target.rawIdentifier,
            "confirmedRawIdentifier": configuration.target.rawIdentifier,
            "pairCodeType": type
        ], forKey: cachePrefix + vin)
        defaults.set(configuration.target.rawIdentifier, forKey: legacyRawPrefix + vin)
        defaults.set(type, forKey: legacyTypePrefix + vin)
    }

    private static func cloudRecord(vin: String) throws -> CloudRecord? {
        guard let value = UserDefaults.standard.object(forKey: cloudPrefix + vin) else { return nil }
        guard let record = value as? [String: Any], record["vin"] as? String == vin,
              let name = record["expectedName"] as? String,
              let raw = nonempty(record["rawIdentifier"] as? String) else { throw ConfigurationError.invalidCache }
        let expected = try canonicalName(name)
        let target = try SelfKeyTarget(rawIdentifier: raw, advertisedSuffix: String(expected.dropFirst(3)))
        let pairType = explicitInteger(record["pairCodeType"])
        let nameType = explicitInteger(record["bleNameType"])
        guard record["pairCodeType"] == nil || pairType != nil,
              record["bleNameType"] == nil || nameType != nil else { throw ConfigurationError.invalidCache }
        var preset: CheryLegacyBLEPreset?
        if let marker = record["legacyPreset"] {
            guard let source = marker as? String,
                  explicitInteger(record["version"]) == 2,
                  let verified = CheryLegacyBLEPreset.resolve(modelCode: record["modelCode"] as? String,
                    dkType: explicitInteger(record["dkType"]), prefix: record["bleNamePrefix"] as? String,
                    nameType: nameType, locationType: explicitInteger(record["bleLocationType"]),
                    advertisingType: explicitInteger(record["bleAdvertisingType"]), pairCodeType: pairType),
                  verified.rawValue == source else { throw ConfigurationError.invalidCache }
            preset = verified
        }
        return CloudRecord(target: target, pairCodeType: pairType, bleNameType: nameType, legacyPreset: preset)
    }

    private static func validateCloud(_ record: CloudRecord, expectedName: String) throws {
        guard record.target.advertisedName == expectedName else { throw ConfigurationError.targetMismatch }
        if let type = record.bleNameType, type != 2, record.legacyPreset == nil { throw ConfigurationError.unsupportedNameType }
        // 两条已复现的原厂分支：1 = 固定密钥 + 广播倒序，2 = 双 SHA256 派生。
        if let type = record.pairCodeType, type != 1, type != 2 { throw PairCode.Failure.unsupportedType }
    }

    private static func matchingProfiles(vin: String) -> [DKProfile] {
        [DKProfileStore.active, DKProfileStore.cached(vin: vin)].compactMap { $0 }
            .filter { $0.vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == vin }
    }
    private static func freshProfile(vin: String) -> DKProfile? {
        matchingProfiles(vin: vin).filter { $0.exp.isFinite && !$0.isExpired }.max { $0.exp < $1.exp }
    }
    private static func validateProfile(_ profile: DKProfile, expectedName: String, cloud: CloudRecord?) throws {
        if let knownName = try profileTargetName(profile), knownName != expectedName { throw ConfigurationError.targetMismatch }
        if let cloud, cloud.legacyPreset != nil {
            // A profile's numeric 1 is interpreted only alongside the exact
            // same VIN's verified list contract and matching raw/hash target.
            guard try profileTargetName(profile) != nil,
                  nonempty(profile.rawBLEIdentifier).flatMap(SelfKeyTarget.normalized) == cloud.target.rawIdentifier else {
                throw ConfigurationError.targetMismatch
            }
        }
        if let type = profile.bleNameType, type != 2,
           !(type == 1 && cloud?.legacyPreset != nil) { throw ConfigurationError.unsupportedNameType }
        if let type = profile.pairCodeType, type != 1, type != 2 { throw PairCode.Failure.unsupportedType }
    }
    private static func profileTargetName(_ profile: DKProfile) throws -> String? {
        if let prefix = nonempty(profile.blePrefix), prefix.uppercased() != "CHR" {
            throw ConfigurationError.invalidTarget
        }
        if nonempty(profile.bleSuffix) != nil { return try canonicalName(profile.bleFullName) }
        guard let raw = nonempty(profile.rawBLEIdentifier), profile.bleNameType == 2 else { return nil }
        return try derivedName(raw: raw, nameType: profile.bleNameType)
    }
    private static func derivedName(raw: String, nameType: Int?) throws -> String {
        guard let nameType else { throw ConfigurationError.missingNameType }
        guard nameType == 2 else { throw ConfigurationError.unsupportedNameType }
        guard let normalized = SelfKeyTarget.normalized(raw) else { throw SelfKeyTarget.ValidationError.badIdentifier }
        return try canonicalName("CHR" + SelfKeyTarget.derivedSuffix(forRaw: normalized))
    }
    private static func canonicalVIN(_ vin: String) throws -> String {
        let value = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !value.isEmpty else { throw ConfigurationError.missingVIN }
        return value
    }
    private static func canonicalName(_ name: String) throws -> String {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.unicodeScalars.allSatisfy({ $0.isASCII }) else { throw ConfigurationError.invalidTarget }
        let name = text.uppercased()
        guard name.hasPrefix("CHR"), name.count == 15,
              name.dropFirst(3).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw ConfigurationError.invalidTarget }
        return name
    }
    private static func nonempty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    private static func explicitInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue == Double(number.intValue) else { return nil }
        return number.intValue
    }
}
#endif
#endif
