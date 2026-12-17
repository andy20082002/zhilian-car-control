import Foundation
import Security
import CryptoKit

/// 只读审计：列出本 App Keychain 里的密钥条目，并尝试导出私钥原始表示。
///
/// 目的：判断银基 SDK 把解开 `encKey` 的那把 RSA 私钥存在哪里、是否可导出。
/// 全程不写、不改、不删任何 Keychain 条目；导出失败只记录状态码，不做回退尝试。
enum KeychainAudit {

    /// 启动时自动落盘一份，方便直接从沙盒拷出来看，不用在界面上点任何东西。
    /// 只读 Keychain，不碰运行时状态；失败也不抛，最多就是文件里写一行错误。
    @discardableResult
    static func writeToDisk() -> URL? {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let url = docs.appendingPathComponent("keychain-audit.txt")
        let body = report() + "\n\n=== 运行环境 ===\n" +
            "bundle: \(Bundle.main.bundleIdentifier ?? "?")\n" +
            "build: \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")\n"
        try? Data(body.utf8).write(to: url, options: .atomic)
        return url
    }

    static func report() -> String {
        var lines: [String] = []
        lines.append("=== Keychain 密钥审计 ===")
        lines.append("时间 \(stamp())")
        lines.append("")

        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &raw)

        if status == errSecItemNotFound {
            lines.append("本 App 名下没有任何密钥条目。")
            lines.append("若 SDK 确实用过钥匙，说明包裹私钥不在 Keychain，可能在文件或安全区。")
            return lines.joined(separator: "\n")
        }
        guard status == errSecSuccess else {
            lines.append("列举失败，OSStatus = \(status)")
            return lines.joined(separator: "\n")
        }
        guard let items = raw as? [[String: Any]], !items.isEmpty else {
            lines.append("没有任何密钥条目。")
            return lines.joined(separator: "\n")
        }

        lines.append("共 \(items.count) 条")
        lines.append("")

        for (index, attrs) in items.enumerated() {
            lines.append("--- 条目 \(index + 1) ---")
            lines.append("tag   : \(tagText(attrs))")
            lines.append("类别  : \(keyClassText(attrs))")
            lines.append("算法  : \(keyTypeText(attrs))")
            if let bits = attrs[kSecAttrKeySizeInBits as String] as? Int {
                lines.append("位数  : \(bits)")
            }
            if let permanent = attrs[kSecAttrIsPermanent as String] as? Bool {
                lines.append("常驻  : \(permanent)")
            }
            if attrs[kSecAttrAccessControl as String] != nil {
                lines.append("访问控制: 存在")
            }
            lines.append("")
        }

        lines.append(contentsOf: privateKeySection())
        return lines.joined(separator: "\n")
    }

    /// 逐条尝试导出 RSA 私钥的原始表示。只读。
    private static func privateKeySection() -> [String] {
        var lines: [String] = ["=== 私钥导出尝试 ==="]

        let listQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var raw: CFTypeRef?
        let listStatus = SecItemCopyMatching(listQuery as CFDictionary, &raw)

        guard listStatus == errSecSuccess,
              let items = raw as? [[String: Any]], !items.isEmpty else {
            lines.append("没有私钥条目（OSStatus \(listStatus)）")
            return lines
        }

        for (index, attrs) in items.enumerated() {
            lines.append("--- 私钥 \(index + 1) ---")
            guard let tag = attrs[kSecAttrApplicationTag as String] as? Data, !tag.isEmpty else {
                lines.append("无 applicationTag，跳过精确定位")
                lines.append("")
                continue
            }
            lines.append("tag: \(humanTag(tag))")

            let query: [String: Any] = [
                kSecClass as String: kSecClassKey,
                kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
                kSecAttrApplicationTag as String: tag,
                kSecReturnRef as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var ref: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &ref)

            guard status == errSecSuccess, let ref else {
                lines.append("取引用失败：OSStatus \(status)")
                lines.append("")
                continue
            }
            guard CFGetTypeID(ref) == SecKeyGetTypeID() else {
                lines.append("返回的不是 SecKey，已跳过")
                lines.append("")
                continue
            }
            let key = ref as! SecKey

            var error: Unmanaged<CFError>?
            if let data = SecKeyCopyExternalRepresentation(key, &error) as Data? {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                lines.append("可导出，\(data.count) 字节")
                lines.append("SHA256: \(digest)")
                lines.append("BASE64: \(data.base64EncodedString())")
            } else {
                let code = error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? -1
                lines.append("不可导出，CFError code = \(code)")
            }
            lines.append("")
        }
        return lines
    }

    private static func tagText(_ attrs: [String: Any]) -> String {
        if let data = attrs[kSecAttrApplicationTag as String] as? Data {
            return humanTag(data)
        }
        return "(无)"
    }

    private static func humanTag(_ data: Data) -> String {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        if let text = String(data: data, encoding: .utf8),
           text.allSatisfy({ $0.isASCII && !$0.isNewline }) {
            return "\"\(text)\" [\(hex)]"
        }
        return "[\(hex)]"
    }

    private static func keyClassText(_ attrs: [String: Any]) -> String {
        guard let value = attrs[kSecAttrKeyClass as String] else { return "(无)" }
        let raw = "\(value)"
        switch raw {
        case "0": return "私钥"
        case "1": return "公钥"
        case "2": return "对称密钥"
        default: return raw
        }
    }

    private static func keyTypeText(_ attrs: [String: Any]) -> String {
        guard let value = attrs[kSecAttrKeyType as String] else { return "(无)" }
        let raw = "\(value)"
        switch raw {
        case "42": return "RSA"
        case "73": return "EC"
        default: return raw
        }
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date())
    }
}
