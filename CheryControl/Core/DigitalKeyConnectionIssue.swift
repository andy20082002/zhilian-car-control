/// A safe, user-facing explanation of why a vehicle connection is not ready.
/// The caller uses `nil` for readiness; this type contains no vehicle identifiers,
/// server responses or key material, and does not perform any recovery action.
public enum DigitalKeyConnectionIssue: String, CaseIterable, Equatable, Sendable {
    case missingIdentifier
    case missingPairingType
    case missingNameType
    case missingTarget
    case invalidTarget
    case targetMismatch
    case expiredProfile
    case unsupportedPairingType
    case unsupportedNameType
    case invalidCache
    case unknown

    public var title: String {
        switch self {
        case .missingIdentifier: return "车辆连接标识待补齐"
        case .missingPairingType: return "车辆配对方式待补齐"
        case .missingNameType: return "车辆识别方式待补齐"
        case .missingTarget: return "车辆广播资料待补齐"
        case .invalidTarget: return "车辆广播资料有误"
        case .targetMismatch: return "车辆连接资料不匹配"
        case .expiredProfile: return "车辆连接资料已过期"
        case .unsupportedPairingType: return "当前版本暂不支持此配对方式"
        case .unsupportedNameType: return "当前版本暂不支持此识别方式"
        case .invalidCache: return "本机车辆连接资料无法读取"
        case .unknown: return "车辆连接尚未准备好"
        }
    }

    public var message: String {
        switch self {
        case .missingIdentifier:
            return "当前车辆缺少连接标识。请先更新车辆资料；仍提示缺失时，联系提供方补齐本车连接资料后再连接。"
        case .missingPairingType:
            return "当前车辆缺少配对方式配置。请先更新车辆资料；仍提示缺失时，联系提供方补齐本车配对方式后再连接。"
        case .missingNameType:
            return "当前车辆缺少识别方式配置。请先更新车辆资料；仍提示缺失时，联系提供方补齐本车识别方式后再连接。"
        case .missingTarget:
            return "当前车辆缺少广播资料。请先更新车辆资料；仍提示缺失时，联系提供方补齐本车广播资料后再连接。"
        case .invalidTarget:
            return "本车广播资料格式有误。请更新车辆资料；仍提示异常时，联系提供方核对本车广播资料。"
        case .targetMismatch:
            return "连接资料与当前车辆不一致，已暂停连接。请重新选择当前车辆并更新车辆资料；仍提示不一致时，联系提供方核对本车配置。"
        case .expiredProfile:
            return "本机保存的车辆连接资料已过期。请联网更新车辆资料后重试；无法更新时，联系提供方核对本车资料。"
        case .unsupportedPairingType:
            return "当前版本无法处理本车的配对方式。请更新到最新版本；仍不支持时，将连接记录发给提供方进行适配。"
        case .unsupportedNameType:
            return "当前版本无法处理本车的识别方式。请更新到最新版本；仍不支持时，将连接记录发给提供方进行适配。"
        case .invalidCache:
            return "本机保存的车辆连接资料无法读取。请联网更新车辆资料后重试；仍失败时，将连接记录发给提供方核查。"
        case .unknown:
            return "暂时无法准备车辆连接。请更新车辆资料后重试；仍无法连接时，在“连接记录与反馈”中导出记录并发给提供方。"
        }
    }
}
