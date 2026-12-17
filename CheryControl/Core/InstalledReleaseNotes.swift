import Foundation

/// Compiled into this binary so installed-version notes remain available offline.
public enum InstalledReleaseNotes {
    public static let text = """
    • 新增蓝牙钥匙实测库：在「我的 → 支持与交流」查看车型、年款、配置及车友反馈，支持提交实测和分享。

    【蓝牙钥匙特别声明】
    蓝牙钥匙，生死自理，不进行适配，纯粹懒。
    """
}
public enum SupporterPresentationPolicy {
    public static func identity(version: String, build: String) -> String { version + "(" + build + ")" }
    public static func shouldPresent(current: String, lastPresented: String, isActive: Bool, isBusy: Bool, hasAlert: Bool, isDemo: Bool) -> Bool {
        !current.isEmpty && current != lastPresented && isActive && !isBusy && !hasAlert && !isDemo
    }
}
