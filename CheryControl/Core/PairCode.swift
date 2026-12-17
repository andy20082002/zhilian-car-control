import Foundation
import CryptoKit

/// Pure implementation of both vendor pairing-code branches. This does not load
/// the vendor framework, scan, pair, or write anything to a vehicle.
/// Source binary SHA256: 599aac7d07d461910e64c62d0d956ac70e195ce5b0db84f2badc56ca97b4cf7f.
///
/// 分支选择在 `0x16f838`–`0x16f888`：`pairCodeType == 1` 直接调
/// `pairCodeWithEncryptKey`（imp `0x13b674`），其余按 `pairCodeType == 2`
/// 选 `ingeekPairCode`（imp `0x234c64`）。两者最后都汇到
/// `calculatePairCode:`（imp `0x26ec90`）。
///
/// type 2：manufacturer[0..<4] 原序，XOR 密钥 = SHA256(SHA256(raw 六字节 bleId)) 前四字节。
/// type 1：`0x13ba74` / `0x13bac0` 两条等价路径（数据 ≥5 字节时结果相同）都把
/// manufacturer 前四字节倒序，XOR 密钥是函数里硬编码的八字符 hex 常量
/// （`0x79dcb8` → flags 0x7c8、length 8），即历史上确认过的固定密钥。
/// `0x1779a4` 丢弃首字节，取后三字节大端；`0x26ec90` 取模 1000000。
enum PairCode {
    enum Failure: LocalizedError, Equatable {
        case unsupportedType
        case shortAdvertisement
        case randomFallback
        var errorDescription: String? {
            switch self {
            case .unsupportedType: return "当前版本只支持配对类型 1 与 2，请先核对本车配对配置。"
            case .shortAdvertisement: return "本车广播数据不足，暂不能计算配对码。"
            case .randomFallback: return "当前广播不能确定有效配对码，请重新获取本车广播，不发送兜底码。"
            }
        }
    }

    struct Configuration: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        enum Source: String {
            case explicitType2 = "declared-type-2"
            case explicitType1 = "declared-type-1"
            case cheryM1EIOS = "chery-m1e-ios-prefix4-v2"
        }
        let target: SelfKeyTarget
        let pairCodeType: Int
        let source: Source
        init(rawIdentifier: String, advertisedSuffix: String, pairCodeType: Int,
             source: Source? = nil) throws {
            guard pairCodeType == 1 || pairCodeType == 2 else { throw Failure.unsupportedType }
            // M1E 合同固定是 type 2（SDK name type 2 + 双 SHA256），不允许混搭。
            if source == .cheryM1EIOS, pairCodeType != 2 { throw Failure.unsupportedType }
            let advertised = advertisedSuffix.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = advertised.uppercased().hasPrefix("CHR") ? String(advertised.dropFirst(3)) : advertised
            target = try SelfKeyTarget(rawIdentifier: rawIdentifier, advertisedSuffix: suffix)
            self.pairCodeType = pairCodeType
            self.source = source ?? (pairCodeType == 1 ? .explicitType1 : .explicitType2)
        }
        var description: String { "PairCode.Configuration(type: \(pairCodeType),[redacted])" }
        var debugDescription: String { description }
    }

    struct Candidate: Identifiable {
        let id = UUID()
        let value: Int
        let label: String
        let block: String
        var text: String { String(format: "%06d", value) }
    }

    /// `pairCodeWithEncryptKey` 里硬编码的八字符 hex 常量（cfstring 长度 8）。
    /// 内容在 __DATA 中加密，静态只能读到长度；取值沿用历史上从该分支确认的常量。
    static let type1FixedKeyHex = "aac71eeb"

    static func calculate(in data: Data, configuration: Configuration) throws -> Candidate {
        guard data.count >= 4 else { throw Failure.shortAdvertisement }
        let input: [UInt8]
        let key: [UInt8]
        switch configuration.pairCodeType {
        case 2:
            // iOS CHERY-3.0.11 ingeekPairCode consumes the first four bytes
            // returned by getAdManufacturerData, without an exact-length-5 gate.
            // CoreBluetooth may report a short or extended manufacturer payload.
            // Android ScanRecord's 06 FF search is not an iOS payload length rule.
            let raw = configuration.target.rawIdentifier
            let rawBytes = stride(from: 0, to: raw.count, by: 2).map { offset -> UInt8 in
                let start = raw.index(raw.startIndex, offsetBy: offset)
                return UInt8(raw[start..<raw.index(start, offsetBy: 2)], radix: 16)!
            }
            let first = SHA256.hash(data: Data(rawBytes))
            key = Array(SHA256.hash(data: Data(first)).prefix(4))
            input = Array(data.prefix(4))
        case 1:
            // 0x13ba74: endianData(整体) → subdata(1,4)
            // 0x13bac0: subdata(0,4) → endianData
            // 数据 5 字节时两者都是「前四字节倒序」，这里取与长度无关的写法。
            key = Self.hexBytes(type1FixedKeyHex)
            input = Array(data.prefix(4).reversed())
        default:
            throw Failure.unsupportedType
        }
        guard key.count == 4 else { throw Failure.unsupportedType }
        let encoded = zip(input, key).map { $0 ^ $1 }
        let integer = (Int(encoded[1]) << 16) | (Int(encoded[2]) << 8) | Int(encoded[3])
        let remainder = integer % 1_000_000
        // The native zero-remainder branch creates a random string. It cannot
        // be reconstructed deterministically from the advertisement. Fail
        // explicitly instead of presenting 100000 as a verified passkey.
        guard remainder != 0 else { throw Failure.randomFallback }
        let value = remainder < 100_000 ? remainder + 100_000 : remainder
        let label: String
        switch configuration.source {
        case .cheryM1EIOS: label = "原厂 M1E 适配"
        case .explicitType1: label = "类型 1 · 固定密钥"
        case .explicitType2: label = "类型 2 · 本车原始 ID"
        }
        return Candidate(value: value, label: label, block: nonce(in: data))
    }

    static func hexBytes(_ text: String) -> [UInt8] {
        guard text.count % 2 == 0, text.allSatisfy(\.isHexDigit) else { return [] }
        return stride(from: 0, to: text.count, by: 2).map { offset -> UInt8 in
            let start = text.index(text.startIndex, offsetBy: offset)
            return UInt8(text[start..<text.index(start, offsetBy: 2)], radix: 16)!
        }
    }

    /// Exactly one configured result, never a list of guessed byte orders.
    /// Nil configuration gives no code; callers display the configuration error.
    static func candidates(in data: Data, configuration: Configuration? = nil) -> [Candidate] {
        guard let configuration, let result = try? calculate(in: data, configuration: configuration) else { return [] }
        return [result]
    }

    static func littleEndianBytes(_ value: Int) -> Data {
        guard (100_000...999_999).contains(value) else { return Data() }
        var v = UInt32(value).littleEndian
        return withUnsafeBytes(of: &v) { Data($0) }
    }
    static func littleEndianBytes(_ text: String) -> Data? {
        guard text.utf8.count == 6, text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(text), (100_000...999_999).contains(value) else { return nil }
        return littleEndianBytes(value)
    }
    static func nonce(in data: Data) -> String {
        guard data.count >= 4 else { return "" }
        return data.prefix(4).map { String(format: "%02x", $0) }.joined(separator: " ")
    }
    static func summary(in data: Data, configuration: Configuration? = nil) -> String {
        candidates(in: data, configuration: configuration).map { "\($0.label) = \($0.text)" }.joined(separator: "；")
    }
}
