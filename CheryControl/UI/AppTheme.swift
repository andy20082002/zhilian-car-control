import SwiftUI
import UIKit

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue = Color(red: 158.0 / 255, green: 240.0 / 255, blue: 181.0 / 255)
}
extension EnvironmentValues {
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}
extension Color {
    var legibleForeground: Color {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
        let hex = String(format: "%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
        return ThemeRGB(hex: hex)?.usesDarkText == true ? .black : .white
    }
}
@MainActor final class AppThemeStore: ObservableObject {
    @Published private(set) var hex: String
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hex = ThemeRGB(hex: defaults.string(forKey: "chery.themeAccentHex") ?? "")?.hex ?? ThemeRGB.defaultHex
    }
    var color: Color {
        let rgb = ThemeRGB(hex: hex)!
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
    func setHex(_ text: String) {
        guard let rgb = ThemeRGB(hex: text), rgb.hex != hex else { return }
        hex = rgb.hex; defaults.set(hex, forKey: "chery.themeAccentHex")
    }
    func setColor(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        setHex(String(format: "%02X%02X%02X", Int((min(1, max(0, r)) * 255).rounded()), Int((min(1, max(0, g)) * 255).rounded()), Int((min(1, max(0, b)) * 255).rounded())))
    }
}

struct ThemeSettingsView: View {
    @EnvironmentObject var theme: AppThemeStore
    @Environment(\.appAccent) private var themeAccent
    @AppStorage("chery.showTyreStrip") private var showTyres = true
    @AppStorage("chery.showTyreTemperature") private var showTyreTemperature = true
    @AppStorage("chery.tyrePressureUnit") private var pressureUnit = TyrePressureUnit.bar.rawValue
    @State private var input = ""
    private let presets = [("薄荷", "9EF0B5"), ("海蓝", "6DB8FF"), ("紫罗兰", "BD9BFF"), ("樱粉", "FF9CC5"), ("琥珀", "F4C267"), ("青绿", "4DDCC8")]
    var body: some View {
        Form {
            Section {
                ColorPicker("自定义主题色", selection: Binding(get: { theme.color }, set: { theme.setColor($0) }), supportsOpacity: false)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
                    ForEach(presets, id: \.1) { name, hex in
                        Button { theme.setHex(hex) } label: {
                            VStack(spacing: 6) {
                                let rgb = ThemeRGB(hex: hex)!
                                Circle().fill(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
                                    .frame(width: 30, height: 30)
                                    .overlay { if theme.hex == hex { Image(systemName: "checkmark").foregroundStyle(theme.color.legibleForeground) } }
                                Text(name).font(.caption).foregroundStyle(.primary)
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(.plain).accessibilityLabel(name + (theme.hex == hex ? "，已选择" : ""))
                    }
                }.padding(.vertical, 8)
                TextField("十六进制颜色，例如 #9EF0B5", text: $input).font(.body.monospaced())
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                if !input.isEmpty && ThemeRGB(hex: input) == nil {
                    Text("请输入 6 位 RGB 颜色，可带 # 前缀。当前主题不会被无效输入覆盖。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("恢复默认薄荷色") { theme.setHex(ThemeRGB.defaultHex) }
            } header: { Text("主题色 · 实时生效") } footer: { Text("按钮、图标、选中态、进度条与 DIY 高亮统一跟随主题色，修改后自动保存在本机。橙色和红色告警保持原意。当前背景仍使用深色布局。") }
            Section("效果预览") {
                VStack(alignment: .leading, spacing: 12) {
                    Label("主题预览", systemImage: "paintpalette.fill").foregroundStyle(themeAccent)
                    ProgressView(value: 0.65).tint(themeAccent)
                    Text("按钮预览").font(.subheadline.weight(.semibold)).padding(.vertical, 10).frame(maxWidth: .infinity)
                        .foregroundStyle(themeAccent.legibleForeground).background(themeAccent, in: Capsule())
                }.padding(.vertical, 6)
            }
            Section("胎压条") {
                Toggle("首页显示胎压", isOn: $showTyres)
                Toggle("显示胎温", isOn: $showTyreTemperature)
                Picker("胎压单位", selection: $pressureUnit) {
                    ForEach(TyrePressureUnit.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                }
                Text("仅在车辆上报有效胎压或胎温时显示。250 kPa 等于 2.5 bar；未上报值显示为 —。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("主题与显示")
            .onAppear { input = "#" + theme.hex }
            .onChange(of: input) { _, value in if ThemeRGB(hex: value) != nil { theme.setHex(value) } }
            .onChange(of: theme.hex) { _, value in if ThemeRGB(hex: input)?.hex != value { input = "#" + value } }
    }
}
