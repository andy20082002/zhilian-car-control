#if BLUETOOTH_KEYS_ENABLED
import SwiftUI

/// 数字钥匙领取页。日常使用一键领取，技术分步仅供 Debug 排障。
/// 领取不会自动连接车辆，也不代表已经通过实车解锁验证。
struct DigitalKeyView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var service = DigitalKeyService()
    @State private var confirmingInitialize = false
    @State private var confirmingClaim = false
    @State private var confirmingClaimAll = false
    @State private var showSteps = false

    private var vin: String { model.selected?.vin ?? "" }
    private var licenseReady: Bool { KeyAccessGate.unlocked(vin: vin) }
    /// 这台车在当前账号的车辆列表里，才允许领料。
    /// 防御性校验：VIN 来自选中的车，正常不会不匹配；但换号、列表缓存过期时能挡住误领。
    private var vinAuthorized: Bool {
        guard !vin.isEmpty else { return false }
        return model.vehicles.contains { $0.vin == vin }
    }
    private var carName: String {
        guard let car = model.selected else { return "未选择车辆" }
        let name = car.name.isEmpty ? car.vin : car.name
        return name
    }

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        let claimDisabled = service.busy || vin.isEmpty || !vinAuthorized || model.isDemo || !licenseReady
        ZStack(alignment: .top) {
            theme.background.ignoresSafeArea()
            RadialGradient(
                colors: [(service.hasMaterial ? theme.statusReady : theme.accent).opacity(theme.isDark ? 0.14 : 0.09), .clear],
                center: .top,
                startRadius: 10,
                endRadius: 260
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Hero Vehicle & Key Card
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill((service.hasMaterial ? theme.statusReady : theme.accent).opacity(0.14))
                                .frame(width: 74, height: 74)
                            Image(systemName: service.hasMaterial ? "checkmark.seal.fill" : "key.fill")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(service.hasMaterial ? theme.statusReady : theme.accent)
                        }

                        VStack(spacing: 4) {
                            Text(service.hasMaterial ? "已保存本机钥匙" : "领取本机数字钥匙")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(theme.primaryText)
                            Text(carName + (vin.isEmpty ? "" : " · VIN \(vin.suffix(4))"))
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }

                        HStack(spacing: 6) {
                            Circle()
                                .fill(vinAuthorized ? theme.statusReady : theme.statusWarn)
                                .frame(width: 6, height: 6)
                            Text(vinAuthorized ? "已关联当前账号" : "不在当前车辆列表")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(vinAuthorized ? theme.statusReady : theme.statusWarn)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background((vinAuthorized ? theme.statusReady : theme.statusWarn).opacity(0.12), in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 12, y: 5)

                    // Primary Claim / Return CTA
                    if !service.hasMaterial {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            confirmingClaimAll = true
                        } label: {
                            HStack(spacing: 8) {
                                if service.busy {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                }
                                Text(service.busy ? "正在领取钥匙…" : "一键领取本机钥匙")
                                    .font(.system(size: 16, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(
                                LinearGradient(colors: [theme.accent, theme.accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 18)
                            )
                            .foregroundStyle(theme.isDark ? Color.black : Color.white)
                            .shadow(color: theme.accent.opacity(0.32), radius: 10, y: 4)
                        }
                        .disabled(claimDisabled)
                        .opacity(claimDisabled ? 0.45 : 1)
                    } else {
                        Button {
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "key.horizontal.fill")
                                Text("返回数字钥匙连接车辆")
                                    .font(.system(size: 15, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(theme.statusReady.opacity(0.16), in: RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.statusReady.opacity(0.4), lineWidth: 1))
                            .foregroundStyle(theme.statusReady)
                        }
                        .disabled(service.busy)
                    }

                    // Status Card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("当前状态")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                        Text(userMessage)
                            .font(.subheadline)
                            .foregroundStyle(theme.primaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            Task {
                                await service.syncAccount(vin: vin)
                                if service.step != .idle, service.step != .uncertain, vinAuthorized {
                                    await service.queryKeyStatus(vin: vin)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.clockwise")
                                Text("重新检查领取状态")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(theme.accent.opacity(0.12), in: Capsule())
                        }
                        .disabled(claimDisabled)
                        .opacity(claimDisabled ? 0.45 : 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))

                    if service.hasMaterial {
                        DisclosureGroup("钥匙失效或授权变更？重新领取") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("仅在钥匙失效或账号授权变更后使用。先核对当前账号和车辆，避免重复操作。")
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryText)
                                Button("重新领取钥匙") { confirmingClaimAll = true }
                                    .buttonStyle(.bordered)
                                    .disabled(claimDisabled)
                            }
                            .padding(.top, 8)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                    }

                    #if DEBUG
                    DisclosureGroup("开发诊断", isExpanded: $showSteps) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !service.accountTail.isEmpty {
                                LabeledContent("账号尾号", value: service.accountTail)
                            }
                            LabeledContent("公钥指纹", value: service.fingerprint.isEmpty ? "尚未生成" : String(service.fingerprint.prefix(16)) + "…")
                            LabeledContent("开通阶段", value: service.step.title)
                            if let status = service.keyStatus {
                                LabeledContent("云端钥匙状态", value: "\(status)")
                            }
                            LabeledContent("允许领取", value: service.allowsDownload ? "是" : "否")
                            Divider().overlay(theme.divider)
                            stepsContent
                            Button("清理开通会话", role: .destructive) {
                                service.resetProvisioningSession()
                            }
                            Text("只清理本机保存的开通会话；保留私钥和钥匙材料，不代表删除云端钥匙。")
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                        }
                        .font(.footnote)
                        .padding(.top, 8)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(16)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                    #endif

                    Text("首次使用时联网领取本机钥匙，之后返回数字钥匙页面连接车辆。钥匙能否使用取决于当前车辆授权。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
        .navigationTitle(pageTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            service.loadLocalState()
            if !model.isDemo { await service.syncAccount(vin: vin) }
        }
        .confirmationDialog("初始化本机蓝牙钥匙身份？", isPresented: $confirmingInitialize, titleVisibility: .visible) {
            Button("确认初始化") { Task { await service.initializeIdentity(vin: vin) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这一步会把本机公钥注册到奇瑞钥匙服务，每台设备只应发送一次，重复发送会被服务端拒绝。")
        }
        .confirmationDialog("领取钥匙材料？", isPresented: $confirmingClaim, titleVisibility: .visible) {
            Button("确认领取") { Task { await service.claimKey(vin: vin) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会向钥匙服务请求并在本机保存钥匙材料。请确认账号和车辆正确，并保持设备解锁。")
        }
        .confirmationDialog("领取这台车的钥匙？", isPresented: $confirmingClaimAll, titleVisibility: .visible) {
            Button("确认领取") { Task { await claimAll() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会联网读取授权状态，按需登记本机身份并领取钥匙。若已有钥匙，请仅在失效或授权变更后重新领取。不会自动连接车辆。")
        }
    }

    private var pageTitle: String { "领取钥匙" }

    private var userMessage: String {
        if model.isDemo { return "演示模式不领取钥匙。请登录拥有车辆钥匙权限的账号后使用。" }
        if service.message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "unavailable" {
            return "当前账号的钥匙服务暂不可用，请检查登录状态后重试。"
        }
        if service.message.hasPrefix("✅ 钥匙材料已下载") {
            return "钥匙已保存到本机。请返回数字钥匙页面连接车辆。"
        }
        if service.message.hasPrefix("本机还没有注册蓝牙钥匙身份") {
            return "尚未领取钥匙。确认当前账号和车辆后，点击「领取钥匙」。"
        }
        if service.message.hasPrefix("本机保存的开通会话属于另一个账号") {
            return "账号或设备信息已变化，暂时不能继续领取。请通过「问题反馈」提供记录后处理。"
        }
        return service.message
    }

    // MARK: - 开发诊断中的分步操作

    private var stepsContent: some View {
        Group {
            Button {
                Task { await service.syncAccount(vin: vin) }
            } label: {
                Label("① 用当前登录态读取开通状态", systemImage: "person.badge.key")
            }
            .disabled(service.busy)

            Button {
                confirmingInitialize = true
            } label: {
                Label("② 初始化本机身份（每台设备只发一次）", systemImage: "key.horizontal")
            }
            .disabled(service.busy || service.step != .idle)

            Button {
                guard !vin.isEmpty else { return }
                Task { await service.queryKeyStatus(vin: vin) }
            } label: {
                Label("③ 查询这台车的钥匙状态", systemImage: "magnifyingglass")
            }
            .disabled(service.busy || vin.isEmpty || service.step == .idle)

            Button {
                confirmingClaim = true
            } label: {
                Label("④ 领取钥匙材料到本机", systemImage: "arrow.down.circle")
            }
            .disabled(service.busy || !service.allowsDownload || vin.isEmpty || !vinAuthorized)
        }
    }

    /// 一键走完 ①②③④：每步都还是原来的接口，只是按顺序等上一步跑完；
    /// 任何一步没能推进（阶段没变、不允许领取、曾经结果不确定）就停在这里，
    /// 不硬着头皮往下写，避免把一次性的领料做重。
    private func claimAll() async {
        guard !vin.isEmpty, vinAuthorized, !service.busy, !model.isDemo, licenseReady else { return }
        await service.syncAccount(vin: vin)
        guard service.step != .uncertain else { return }
        if service.step == .idle {
            await service.initializeIdentity(vin: vin)
        }
        guard service.step != .idle, service.step != .uncertain else { return }
        await service.queryKeyStatus(vin: vin)
        guard service.allowsDownload, service.step != .uncertain else { return }
        await service.claimKey(vin: vin)
    }
}

#endif
