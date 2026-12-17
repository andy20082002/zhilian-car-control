import Foundation

/// Correlates classic handshake replies without treating wire stage/result as
/// successful authentication. The caller must still decrypt and validate the
/// challenge or session confirmation. No transport, credentials or state live here.
enum SelfKeyHandshakeResponse {
    enum Failure: LocalizedError, Equatable {
        case shortPrefix(actual: Int)
        case peerError(UInt8)
        case invalidExpectedCount
        case ciphertextLength(expected: Int, actual: Int)

        var errorDescription: String? {
            switch self {
            case .shortPrefix(let actual):
                return "车辆握手应答不完整（前缀应为 6 字节，实际 \(actual) 字节）。"
            case .peerError(let code):
                return String(format: "车辆握手应答返回错误码 0x%02X。", code)
            case .invalidExpectedCount:
                return "握手密文长度配置无效。"
            case .ciphertextLength(let expected, let actual):
                return "车辆握手应答密文长度不符（应为 \(expected) 字节，实际 \(actual) 字节）。"
            }
        }
    }

    /// The body carries the request's serial and type. The outer frame's
    /// messageId belongs to the vehicle and is intentionally not an input.
    /// Correlated negative replies also match so they produce a peer error
    /// instead of being silently ignored until the request times out.
    static func matches(type: UInt8, command: UInt8, payload: Data,
                        requestSerial: UInt16, requestType: UInt8) -> Bool {
        guard type == 0x90 || type == 0x64, command == 0xa1,
              payload.count >= 6 else { return false }
        let prefix = Array(payload.prefix(6))
        let answerSerial = UInt16(prefix[0]) << 8 | UInt16(prefix[1])
        // 0x90's echo is observed in M1E and distinguishes its capability,
        // authentication and session replies. The older 0x64 capture did not
        // retain its body echo, so keep the SDK's serial-only association for
        // that transport. Exact phase ciphertext length and crypto checks still
        // follow; an arbitrary frame is never authentication success.
        return answerSerial == requestSerial && (type == 0x64 || prefix[2] == requestType)
    }

    /// Common prefix: answerSerial BE(2), answerID, stage, result, errorCode.
    /// Stage and result are retained protocol observations, not a crypto gate.
    static func ciphertext(payload: Data, expectedCount: Int) throws -> Data {
        guard expectedCount > 0 else { throw Failure.invalidExpectedCount }
        guard payload.count >= 6 else { throw Failure.shortPrefix(actual: payload.count) }
        let prefix = Array(payload.prefix(6))
        guard prefix[5] == 0 else { throw Failure.peerError(prefix[5]) }
        let actual = payload.count - 6
        guard actual == expectedCount else {
            throw Failure.ciphertextLength(expected: expectedCount, actual: actual)
        }
        return Data(payload.dropFirst(6))
    }
}
