import SwiftUI

struct JetourControlSettingsView: View {
    let car: Vehicle
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isConfigured = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("车辆", value: car.name)
                LabeledContent("VIN 尾号", value: car.shortVIN)
                LabeledContent("当前密码", value: isConfigured ? "已保存" : "未设置")
            }
            Section("六位车控密码") {
                SecureField(isConfigured ? "输入新密码以替换" : "输入官方 App 中设置的车控密码", text: $code)
                    .keyboardType(.numberPad).textContentType(.password)
                Text("部分捷途车型控车时需要此密码，与账号登录密码和手机锁屏密码不同。请先在官方捷途 App 中设置。保存后仅存入本机钥匙串，并按本车辆使用；不会写入 DIY 配置或指令票据。留空不会覆盖已有密码。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("保存到本机钥匙串") {
                    do {
                        try KeychainStore.saveJetourControlCode(code, vin: car.vin)
                        code = ""; isConfigured = true; dismiss()
                    } catch { message = ErrorFormatter.message(for: error) }
                }
                .disabled(code.range(of: "^[0-9]{6}$", options: .regularExpression) == nil)
                if isConfigured {
                    Button("移除本机保存的密码", role: .destructive) {
                        do {
                            try KeychainStore.saveJetourControlCode(nil, vin: car.vin)
                            code = ""; isConfigured = false
                        } catch { message = ErrorFormatter.message(for: error) }
                    }
                }
            }
            if let message { Section { Text(message).foregroundStyle(.red) } }
        }
        .navigationTitle("捷途车控密码")
        .onAppear {
            do { isConfigured = try KeychainStore.loadJetourControlCode(vin: car.vin)?.isEmpty == false }
            catch { message = ErrorFormatter.message(for: error) }
        }
        .onDisappear { code = "" }
    }
}
