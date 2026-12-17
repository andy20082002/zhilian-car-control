#if BLUETOOTH_KEYS_ENABLED
import SwiftUI

/// Everyday BLE-key controls. Protocol probes stay outside the user flow.
struct SelfKeyView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var channel = SelfKeyChannel.shared
    @AppStorage("dkLastVIN") private var storedVIN = ""
    @AppStorage("dkSelfKeyDaemon") private var daemonOn = false
    @State private var vin = UserDefaults.standard.string(forKey: "dkLastVIN") ?? ""
    @State private var materialReady: Bool?
    @State private var credentialPresent = false
    @State private var configurationReady = false
    @State private var configurationDetail = ""
    @State private var confirmingType = false
    @State private var fetchingIdentity = false
    @StateObject private var cloudLookup = DigitalKeyService()
    @State private var refreshing = false
    @State private var refreshStage = ""
    @State private var refreshResult = ""
    @State private var refreshedAt: Date?
    @State private var configurationIssue: DigitalKeyConnectionIssue? = .unknown
    @State private var operationError = ""
    @State private var showLog = false
    @State private var unlocked = false
    @State private var radarPulse = false
    #if DEBUG
    @State private var showDeveloperTools = false
    @State private var expectedName = ""
    @State private var rawPairingIdentifier = ""
    #endif

    private var theme: StudioTheme { StudioTheme(scheme: colorScheme) }
    private var targetVIN: String {
        let selected = (model.selected?.vin ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return selected.isEmpty ? vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : selected
    }
    private var vehicleName: String {
        guard let selected = model.selected, selected.vin == targetVIN, !selected.name.isEmpty else {
            return targetVIN.isEmpty ? "尚未选择车辆" : "当前车辆"
        }
        return selected.name
    }
    private var livePairCode: String? { channel.running ? channel.displayedPairingCode : nil }
    private func pairingTargetName() throws -> String {
        let metadata = model.selected?.vin == targetVIN ? model.selected?.bleMetadata : nil
        #if DEBUG
        return try SelfPairingConfigurationStore.expectedName(vin: targetVIN, explicitName: expectedName, metadata: metadata)
        #else
        return try SelfPairingConfigurationStore.expectedName(vin: targetVIN, metadata: metadata)
        #endif
    }

    var body: some View {
        ZStack(alignment: .top) {
            theme.background.ignoresSafeArea()

            // Subtle ambient status aura
            RadialGradient(
                colors: [heroTint.opacity(theme.isDark ? 0.16 : 0.10), .clear],
                center: .top,
                startRadius: 12,
                endRadius: 280
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    connectionSummary
                    if unlocked && materialReady == true {
                        connectionProgress
                    }

                    if !targetVIN.isEmpty {
                        let previewUnlocked: Bool = {
                            #if DEBUG
                            return unlocked || model.isDemo
                            #else
                            return unlocked
                            #endif
                        }()
                        let previewMaterial: Bool = {
                            #if DEBUG
                            return materialReady == true || model.isDemo
                            #else
                            return materialReady == true
                            #endif
                        }()
                        if previewMaterial && previewUnlocked {
                            connectionSection

                            #if DEBUG
                            if model.isDemo {
                                demoPreviewBar
                            }
                            #endif

                            if channel.needsPairing {
                                studioCard {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: "lock.rotation")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(theme.accent)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("首次配对提示")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(theme.primaryText)
                                            Text("请靠近车辆并点「连接车辆」。如果系统弹出蓝牙配对请求，请输入本页顶部显示的六位配对码。")
                                                .font(.caption)
                                                .foregroundStyle(theme.secondaryText)
                                        }
                                    }
                                }
                            }

                            if configurationReady && (!refreshResult.isEmpty || refreshing) {
                                studioCard {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("资料更新")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(theme.secondaryText)
                                        refreshVehicleButton
                                        refreshOutcome
                                    }
                                }
                            }
                        }

                        // 资料没就绪时，这张卡就是唯一能继续操作的入口，
                        // 因此它不能挂在 unlocked 条件里（否则页面只剩提示、没有按钮）。
                        if !configurationReady && !model.isDemo {
                            configWarningCard
                        }

                        keySection
                    } else {
                        studioCard {
                            HStack(spacing: 12) {
                                Image(systemName: "car.side.fill")
                                    .foregroundStyle(theme.statusWarn)
                                Text("请先在首页选择一台车辆后再使用数字钥匙。")
                                    .font(.subheadline)
                                    .foregroundStyle(theme.secondaryText)
                            }
                        }
                    }

                    if !operationError.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(theme.statusWarn)
                            Text(operationError)
                                .font(.caption)
                                .foregroundStyle(theme.primaryText)
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(theme.statusWarn.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.statusWarn.opacity(0.35), lineWidth: 1))
                    }

                    // Bottom utilities card
                    VStack(spacing: 0) {
                        Button { showLog = true } label: {
                            StudioNavRow(
                                icon: "text.bubble.fill",
                                iconBg: theme.accent,
                                title: "连接记录与反馈",
                                subtitle: "查看本次蓝牙连接状态与日志",
                                theme: theme
                            )
                        }
                    }
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 10, y: 4)

                    Text(unlocked ? "首次连接请在车旁完成配对。本页用于近场钥匙连接，首页远程按钮仍通过云端发送。"
                         : "补齐本车连接资料后，本页会自动出现「连接车辆」入口。首次准备资料和领取钥匙需要联网。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
        .navigationTitle(livePairCode.map { "配对码：\($0)" } ?? "数字钥匙")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) { pairingCodeBanner }
        .task { channel.restoreLog(); VehicleKeyMaterial.purgeLegacyCache() }
        .onAppear {
            if (channel.running || channel.daemonRunning),
               channel.vehicleVIN != targetVIN || !KeyAccessGate.unlocked(vin: targetVIN) { disconnect() }
            refreshLocalState()
            loadAutomaticPairingParameters()
            daemonOn = channel.daemonRunning
        }
        .onChange(of: model.selected) { previous, next in
            if previous?.vin != next?.vin {
                if channel.running || channel.daemonRunning { disconnect() }
                operationError = ""
                refreshResult = ""
                refreshedAt = nil
                #if DEBUG
                expectedName = ""
                rawPairingIdentifier = ""
                #endif
            }
            if let next, !next.vin.isEmpty { vin = next.vin }
            refreshLocalState()
            loadAutomaticPairingParameters()
        }
        .onChange(of: channel.daemonRunning) { _, active in daemonOn = active }
        .sheet(isPresented: $showLog) { connectionLog }
        #if DEBUG
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showDeveloperTools = true } label: { Image(systemName: "wrench.and.screwdriver") }
                    .accessibilityLabel("开发者工具")
            }
        }
        .sheet(isPresented: $showDeveloperTools) { developerTools }
        #endif
    }

    private var isDemoPreviewActive: Bool {
        #if DEBUG
        return model.isDemo
        #else
        return false
        #endif
    }

    private var effectiveUnlocked: Bool { unlocked || isDemoPreviewActive }
    private var effectiveMaterialReady: Bool { materialReady == true || isDemoPreviewActive }

    private var heroTint: Color {
        if !effectiveUnlocked { return theme.statusWarn }
        if channel.isConnectionVerified { return theme.statusReady }
        return theme.accent
    }

    @ViewBuilder
    private func studioCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 10, y: 4)
    }

    private var isCurrentVehicleConnection: Bool {
        !targetVIN.isEmpty && channel.vehicleVIN == targetVIN
    }

    private var connectionProgress: some View {
        let current = isCurrentVehicleConnection
        let linked = current && channel.isTransportConnected
        let session = linked && channel.sessionEstablished
        let verified = current && channel.isConnectionVerified
        return studioCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("连接进度")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                connectionStep("手机与车辆蓝牙", complete: linked,
                               detail: linked ? "已连接" : "未连接")
                connectionStep("钥匙会话", complete: session,
                               detail: session ? "已建立" : "待验证")
                connectionStep("车辆回传校验", complete: verified,
                               detail: verified ? "已通过" : "待确认")
                Divider().overlay(theme.divider)
                Text("本页用于近场钥匙连接；首页远程按钮仍通过云端发送。车门和启动结果请以实车反馈为准。")
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func connectionStep(_ title: String, complete: Bool, detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(complete ? theme.statusReady : theme.secondaryText)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(theme.primaryText)
            Spacer(minLength: 8)
            Text(detail).foregroundStyle(complete ? theme.statusReady : theme.secondaryText)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private var connectionSummary: some View {
        let isScanning = effectiveUnlocked && channel.running && !channel.isConnectionVerified
        let current = isCurrentVehicleConnection
        let linked = current && channel.isTransportConnected
        let session = linked && channel.sessionEstablished
        let verified = current && channel.isConnectionVerified

        return VStack(spacing: 16) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "car.side.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                    Text(vehicleName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !targetVIN.isEmpty {
                    Text("VIN ···· \(targetVIN.suffix(4))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(theme.tileSurface, in: Capsule())
                }
            }

            // Concentric Glowing Key Emblem
            ZStack {
                if isScanning {
                    Circle()
                        .stroke(heroTint.opacity(radarPulse ? 0.0 : 0.45), lineWidth: 1.5)
                        .frame(width: radarPulse ? 118 : 74, height: radarPulse ? 118 : 74)
                }
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [heroTint.opacity(channel.isConnectionVerified ? 0.28 : 0.16), heroTint.opacity(0.03)],
                            center: .center,
                            startRadius: 8,
                            endRadius: 50
                        )
                    )
                    .frame(width: 96, height: 96)
                Circle()
                    .stroke(heroTint.opacity(channel.isConnectionVerified ? 0.65 : 0.30), lineWidth: 1.5)
                    .frame(width: 72, height: 72)
                Image(systemName: !effectiveUnlocked ? "lock.shield.fill" : channel.isConnectionVerified ? "key.radiowaves.forward.fill" : "key.horizontal.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(heroTint)
            }
            .frame(height: 100)
            .onAppear {
                if isScanning {
                    withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { radarPulse = true }
                }
            }
            .onChange(of: isScanning) { _, active in
                radarPulse = false
                if active {
                    withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { radarPulse = true }
                }
            }

            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    Text(effectiveUnlocked ? channel.userStatusTitle : "连接资料待完善")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(theme.primaryText)
                    if isScanning {
                        ProgressView().controlSize(.small).tint(theme.accent)
                    }
                }
                Text(effectiveUnlocked ? channel.userStatusMessage : "先补全本车连接资料，再领取或连接这辆车的蓝牙钥匙。")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Integrated Horizontal 3-Step Connection Stepper
            if effectiveUnlocked && effectiveMaterialReady {
                Divider().overlay(theme.divider)

                HStack(spacing: 0) {
                    stepNode(title: "蓝牙链路", active: linked || isScanning, done: linked)
                    stepConnector(done: linked)
                    stepNode(title: "钥匙会话", active: session || linked, done: session)
                    stepConnector(done: session)
                    stepNode(title: "车辆校验", active: verified || session, done: verified)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(heroTint.opacity(channel.isConnectionVerified ? 0.5 : 0.2), lineWidth: 1.2)
        )
        .shadow(color: theme.cardShadow, radius: 14, y: 6)
    }

    private func stepNode(title: String, active: Bool, done: Bool) -> some View {
        VStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(done ? theme.statusReady.opacity(0.18) : (active ? theme.accent.opacity(0.15) : theme.tileSurface))
                    .frame(width: 24, height: 24)
                Image(systemName: done ? "checkmark.circle.fill" : (active ? "dot.radiowaves.left.and.right" : "circle"))
                    .font(.system(size: done ? 14 : 11, weight: .semibold))
                    .foregroundStyle(done ? theme.statusReady : (active ? theme.accent : theme.tertiaryText))
            }
            Text(title)
                .font(.system(size: 10.5, weight: done ? .semibold : .medium))
                .foregroundStyle(done ? theme.statusReady : (active ? theme.primaryText : theme.secondaryText))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func stepConnector(done: Bool) -> some View {
        Rectangle()
            .fill(done ? theme.statusReady.opacity(0.6) : theme.divider)
            .frame(height: 1.5)
            .frame(maxWidth: 28)
            .padding(.bottom, 18)
    }

    private var configWarningCard: some View {
        studioCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(theme.statusWarn)
                    Text(configurationIssue?.title ?? "车辆连接资料待完善")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                }
                Text(configurationIssue?.message ?? "请更新车辆资料，检查本车连接配置。")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 8) {
                    refreshVehicleButton
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.accent.opacity(0.4), lineWidth: 1))
                        .foregroundStyle(theme.accent)
                        .font(.subheadline.weight(.semibold))

                    fetchIdentityButton
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.divider, lineWidth: 1))
                        .foregroundStyle(theme.primaryText)
                        .font(.subheadline.weight(.medium))
                }
                refreshOutcome

                // 只有奇瑞账号能读云端车辆资料：把不可点的原因直接写出来，
                // 免得用户以为是按钮坏了。
                if !model.loggedIn {
                    Text("当前未登录，先回首页登录车辆账号再更新资料。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                } else if model.provider != .chery {
                    Text("当前账号不是奇瑞平台，无法读取本车蓝牙资料。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                } else if !configurationReady {
                    Text("更新后仍提示缺失时，点「从云端补全本车标识」按 VIN 再查一次。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                }

                if canConfirmPairingType(1) || canConfirmPairingType(2) {
                    Divider().overlay(theme.divider)
                    if declaredPairType == nil && canConfirmPairingType(1) && canConfirmPairingType(2) {
                        Text("不知道该选哪个时：先选与车辆一致的编号。系统配对框显示的数字与页面一致，才说明选对了。")
                            .font(.caption2)
                            .foregroundStyle(theme.tertiaryText)
                    }
                    HStack(spacing: 10) {
                        if canConfirmPairingType(1) { confirmTypeButton(1) }
                        if canConfirmPairingType(2) { confirmTypeButton(2) }
                    }
                }

                #if DEBUG
                DisclosureGroup("连接资料详情") {
                    Text(configurationDetail)
                        .font(.caption2.monospaced())
                        .foregroundStyle(theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                #endif
            }
        }
    }

    private var keySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本机钥匙")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if !unlocked {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(theme.statusWarn)
                        Text("资料未补齐：先完成上方「更新车辆资料」")
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                        Spacer()
                    }
                    .padding(16)
                } else if materialReady == nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在检查本机钥匙…")
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                        Spacer()
                    }
                    .padding(16)
                } else if materialReady == true {
                    NavigationLink { DigitalKeyView() } label: {
                        StudioNavRow(
                            icon: "checkmark.seal.fill",
                            iconBg: theme.statusReady,
                            title: "本机钥匙已就绪",
                            subtitle: "点击管理或重新领取本机钥匙",
                            theme: theme
                        )
                    }
                    .disabled(channel.running)
                } else {
                    NavigationLink { DigitalKeyView() } label: {
                        StudioNavRow(
                            icon: "arrow.down.circle.fill",
                            iconBg: theme.statusWarn,
                            title: credentialPresent ? "检查与领取钥匙" : "领取本机钥匙",
                            subtitle: credentialPresent ? "当前钥匙暂不可用，点击检查处理" : "先为这台手机领取钥匙，再到车旁连接",
                            theme: theme
                        )
                    }
                    .disabled(channel.running)
                }
            }
            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
            .shadow(color: theme.cardShadow, radius: 10, y: 4)
        }
    }

    private var connectionSection: some View {
        let isActive = channel.running || channel.daemonRunning
        let connectDisabled = !isActive && (!configurationReady && !isDemoPreviewActive)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                #if DEBUG
                if model.isDemo {
                    if isActive {
                        channel.applyDemoPreview(.idle, vin: targetVIN)
                        daemonOn = false
                    } else {
                        channel.simulateDemoConnect(vin: targetVIN)
                    }
                    return
                }
                #endif
                if isActive { disconnect() } else { connect() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isActive ? "xmark.circle.fill" : "antenna.radiowaves.left.and.right")
                        .font(.system(size: 16, weight: .semibold))
                    Text(isActive ? "断开车辆连接" : "连接车辆")
                        .font(.system(size: 16, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    isActive
                        ? AnyShapeStyle(theme.tileSurface)
                        : AnyShapeStyle(LinearGradient(colors: [theme.accent, theme.accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing)),
                    in: RoundedRectangle(cornerRadius: 18)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(isActive ? theme.divider : theme.accent.opacity(0.4), lineWidth: 1)
                )
                .foregroundStyle(isActive ? theme.primaryText : (theme.isDark ? Color.black : Color.white))
                .shadow(color: isActive ? .clear : theme.accent.opacity(0.32), radius: 10, y: 4)
            }
            .disabled(connectDisabled)
            .opacity(connectDisabled ? 0.45 : 1)

            studioCard {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(get: { daemonOn }, set: setAutomaticConnection)) {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("自动重连")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                Text(daemonOn ? "已开启 · 靠近车辆自动尝试回连" : "首次配对完成后可开启")
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryText)
                            }
                        }
                    }
                    .tint(theme.accent)
                    .disabled(!channel.daemonRunning && (channel.running || (!configurationReady && !isDemoPreviewActive) || channel.needsPairing))

                    Text(daemonOn ? "请保持手机蓝牙开启；后台重连受 iOS 系统调度影响。"
                         : channel.running ? "本次连接保持约 4 分钟。若需开启自动重连，请先断开本次连接。"
                         : "单次连接保持约 4 分钟，适合临时在车旁解锁与启动。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                }
            }
        }
    }

    #if DEBUG
    private var demoPreviewBar: some View {
        studioCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("演示状态快速切换（仅 Debug 预览）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                HStack(spacing: 8) {
                    ForEach(SelfKeyChannel.DemoPreviewState.allCases) { state in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            channel.applyDemoPreview(state, vin: targetVIN)
                            daemonOn = (state == .daemon)
                        } label: {
                            Text(state.rawValue)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.divider, lineWidth: 1))
                                .foregroundStyle(theme.primaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
    #endif

    private var refreshVehicleButton: some View {
        Button { Task { await refreshVehicleConfiguration() } } label: {
            HStack(spacing: 8) {
                if refreshing { ProgressView().controlSize(.small) }
                Text(refreshing ? refreshStage : "更新车辆资料")
            }
        }
        .disabled(refreshing || channel.running || channel.daemonRunning)
    }

    @ViewBuilder private var refreshOutcome: some View {
        if !refreshResult.isEmpty {
            Text(refreshResult).font(.subheadline).foregroundStyle(.secondary)
        }
        if let refreshedAt {
            Text("最近检查：" + refreshedAt.formatted(date: .omitted, time: .standard))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Refresh only vehicle metadata and this VIN's authorized configuration.
    /// Never register, claim, scan or connect as a side effect of this button.
    @MainActor private func refreshVehicleConfiguration() async {
        guard !refreshing else { return }
        let requestedVIN = targetVIN
        let requestedProvider = model.provider
        let requestedControlID = model.selected?.controlID
        guard !requestedVIN.isEmpty else {
            refreshResult = "请先在首页选择车辆。"
            return
        }
        refreshing = true
        refreshStage = "正在读取车辆资料…"
        refreshResult = ""
        defer { refreshing = false; refreshStage = "" }
        func stillSelected() -> Bool {
            targetVIN == requestedVIN && model.provider == requestedProvider
                && model.selected?.controlID == requestedControlID
        }
        let listResult = await model.refreshVehicleListForDigitalKey()
        guard stillSelected() else {
            refreshLocalState()
            loadAutomaticPairingParameters()
            let message = !model.loggedIn ? "登录状态已失效，请重新登录后更新。"
                : model.selected == nil ? "车辆列表未找到可用车辆，请检查当前账号与车辆权限。"
                : "当前车辆已切换，本次更新已停止。请更新新选车辆的资料。"
            finishRefresh(message, result: "context_changed")
            return
        }
        switch listResult {
        case .busy:
            finishRefresh("首页正在更新，请稍后再点一次。", result: "busy")
            return
        case .notLoggedIn:
            finishRefresh("请先登录车辆账号，再更新资料。", result: "login_required")
            return
        case .demo:
            finishRefresh("演示车辆不读取真实连接资料。", result: "demo")
            return
        case .failure(let message):
            refreshLocalState()
            loadAutomaticPairingParameters()
            finishRefresh(message, result: "vehicle_list_failed")
            return
        case .success, .unavailable:
            break
        }
        refreshStage = "正在更新连接配置…"
        guard stillSelected() else {
            refreshLocalState()
            loadAutomaticPairingParameters()
            let message = !model.loggedIn ? "登录状态已失效，请重新登录后更新。"
                : model.selected == nil ? "车辆列表未找到可用车辆，请检查当前账号与车辆权限。"
                : "当前车辆已切换，本次更新已停止。请更新新选车辆的资料。"
            finishRefresh(message, result: "context_changed")
            return
        }
        refreshLocalState()
        // Only this successful read establishes the original Chery protocol
        // contract. Reopening a page with a cached selected car cannot do so.
        let verifiedList: Bool
        if case .success = listResult { verifiedList = requestedProvider == .chery }
        else { verifiedList = false }
        loadAutomaticPairingParameters(verifiedVehicleList: verifiedList)
        // 必须放在记录之后：这一步按「刚读到的最新资料」重新派生连接参数，
        // 顺序反了就会拿上一轮的旧资料判成败，页面显示「未就绪」但实际已就绪。
        let profileUpdated = await DKProfileStore.ensure(vin: requestedVIN, force: true)
        if !profileUpdated {
            finishRefresh("本车连接资料还不完整，广播名拼不出来。当前资料检查："
                + (configurationIssue?.message ?? "请补全本车原始蓝牙 ID 后重试。"),
                result: "profile_failed")
        } else if configurationReady {
            finishRefresh(listResult == .unavailable
                ? "连接配置已更新，本车连接资料已就绪。当前车辆平台未提供额外蓝牙资料。"
                : "车辆资料与连接配置已更新，可以连接车辆。", result: "ready")
        } else {
            finishRefresh("更新已完成，但连接资料仍不完整。" + (configurationIssue?.message ?? "请导出连接记录反馈。"),
                          result: "metadata_incomplete")
        }
    }

    private func finishRefresh(_ message: String, result: String) {
        refreshResult = message
        refreshedAt = Date()
        channel.appendExternalLog(["车辆资料更新：" + result + "；" + message])
        DiagnosticLog.shared.record("key.configuration_refresh", ["result": result, "message": message])
    }

    /// 车辆列表没带 bleMac 时的兜底：operation 37 按 VIN 向奇瑞查一次本车标识。
    /// 只取标识，不下发钥匙、不改发放状态。
    private var fetchIdentityButton: some View {
        Button {
            fetchIdentityFromCloud()
        } label: {
            HStack(spacing: 8) {
                if fetchingIdentity { ProgressView().controlSize(.small) }
                Text(fetchingIdentity ? "正在向云端查询…" : "从云端补全本车标识")
            }
        }
        .disabled(fetchingIdentity || refreshing || model.isBusy || !model.loggedIn
                  || model.isDemo || model.provider != .chery || channel.running)
    }

    private func fetchIdentityFromCloud() {
        guard !fetchingIdentity else { return }
        fetchingIdentity = true
        operationError = ""
        Task {
            defer { fetchingIdentity = false }
            do {
                let raw = try await cloudLookup.fetchVehicleBLEIdentifier(vin: targetVIN)
                // M1E 的车辆列表把名称类型声明为 1，实际派生契约是 2；补全时按契约写。
                let nameType = isM1EVehicle ? 2 : currentMetadata?.bleNameType
                try SelfPairingConfigurationStore.record(
                    rawIdentifier: raw, nameType: nameType, vin: targetVIN)
                loadAutomaticPairingParameters()
                channel.appendExternalLog(["云端补全：已取得本车原始蓝牙 ID（尾号 \(shortTail(raw))）"])
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                configurationDetail = message
                operationError = message
                channel.appendExternalLog(["云端补全失败：\(message)"])
            }
        }
    }

    private var currentMetadata: VehicleBLEMetadata? {
        model.selected?.vin == targetVIN ? model.selected?.bleMetadata : nil
    }

    /// 原厂 M1E 的车辆列表把名称类型写成 1，但广播名/配对码实际都按 type 2 派生。
    /// 这是已逆向确认的平台契约，只用于「把缺失的类型显式确认下来」。
    private var isM1EVehicle: Bool {
        guard let metadata = currentMetadata else {
            return SelfPairingConfigurationStore.diagnostics(vin: targetVIN).algorithmSource == .cheryM1EIOS
        }
        if metadata.legacyCheryPreset != nil { return true }
        return metadata.modelCode?.uppercased() == "M1E" && metadata.dkType == 1
    }

    /// 云端已声明的配对类型；奇瑞列表通常不给，缺就是 nil。
    private var declaredPairType: Int? {
        currentMetadata?.pairCodeType ?? SelfPairingConfigurationStore.diagnostics(vin: targetVIN).cloudPairCodeType
    }

    /// A name algorithm never establishes the pairing-code algorithm.
    /// Offer repair only when this VIN has an explicitly supported pair type.
    private func canConfirmPairingType(_ type: Int) -> Bool {
        guard type == 1 || type == 2 else { return false }
        guard !configurationReady else { return false }
        guard SelfPairingConfigurationStore.rawIdentifier(vin: targetVIN) != nil else { return false }
        // 云端已声明类型时只允许确认该类型，避免把 1 覆盖成 2。
        if let declared = declaredPairType { return declared == type }
        let local = SelfPairingConfigurationStore.diagnostics(vin: targetVIN)
        let nameType = currentMetadata?.bleNameType ?? local.cloudNameType
        // 名称类型必须是 2；M1E 的列表声明为 1，但派生契约仍是 2。
        // 名称类型缺失时不能凭 ID 猜广播名，两种类型都先不给入口。
        return nameType == 2 || isM1EVehicle
    }

    /// 配对方式 1 = 固定密钥 + 广播倒序；2 = 本车原始 ID 双 SHA256。
    private func confirmTypeButton(_ type: Int) -> some View {
        Button { confirmPairingType(type) } label: {
            if confirmingType {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在保存…")
                }
            } else {
                Label("配对方式 \(type)", systemImage: "checkmark.shield")
                    .font(.caption.weight(.semibold))
            }
        }
        .buttonStyle(.bordered)
        .disabled(confirmingType || channel.running)
    }

    private var configurationDiagnostics: some View {
        let metadata = currentMetadata
        let local = SelfPairingConfigurationStore.diagnostics(vin: targetVIN)
        return Section {
            DisclosureGroup("资料检查") {
                LabeledContent("车辆列表资料", value: metadata == nil ? "未返回" : "已返回")
                LabeledContent("连接标识", value: rawIdentitySummary(metadata: metadata))
                LabeledContent("识别方式", value: local.algorithmSource == .cheryM1EIOS
                    ? "原厂 M1E 适配" : metadata?.bleNameType.map(String.init) ?? "未提供")
                LabeledContent("配对方式", value: local.algorithmSource == .cheryM1EIOS
                    ? "原厂算法适配" : (metadata?.pairCodeType ?? local.cloudPairCodeType).map(String.init) ?? "未提供")
                LabeledContent("连接参数", value: unlocked ? "已就绪" : "待完善")
                LabeledContent("本机连接资料", value: local.localRawTail == nil ? "无" : "有")
                Text(configurationIssue?.message ?? "本车连接资料已就绪。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func shortTail(_ identifier: String) -> String {
        let value = identifier.uppercased()
        return value.count <= 4 ? value : "…" + String(value.suffix(4))
    }

    /// 车辆列表、云端补全结果、本机缓存三处任一有值都算「有」，并标出来源。
    private func rawIdentitySummary(metadata: VehicleBLEMetadata?) -> String {
        if let raw = metadata?.rawIdentifier { return "有（车辆列表 \(shortTail(raw))）" }
        if let raw = SelfPairingConfigurationStore.rawIdentifier(vin: targetVIN) {
            return "有（云端 \(shortTail(raw))）"
        }
        return "缺"
    }

    private func confirmPairingType(_ type: Int) {
        guard canConfirmPairingType(type), !channel.running, !channel.daemonRunning,
              let raw = SelfPairingConfigurationStore.rawIdentifier(vin: targetVIN) else { return }
        confirmingType = true
        operationError = ""
        do {
            // M1E 的列表把名称类型写成 1，而派生契约是 2。先把这个类型对齐写回本车配置，
            // 否则 save/resolve 会一直停在 missingType 或 unsupportedNameType。
            let declared = currentMetadata?.bleNameType
                ?? SelfPairingConfigurationStore.diagnostics(vin: targetVIN).cloudNameType
            if declared != 2 {
                try SelfPairingConfigurationStore.record(rawIdentifier: raw, nameType: 2, vin: targetVIN)
            }
            let name = try pairingTargetName()
            try SelfPairingConfigurationStore.save(rawIdentifier: raw, type: type,
                                                   vin: targetVIN, expectedName: name)
            loadAutomaticPairingParameters()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            configurationDetail = message
            operationError = issue(for: error).message
        }
        confirmingType = false
    }

    @ViewBuilder private var pairingCodeBanner: some View {
        if let code = livePairCode {
            VStack(spacing: 6) {
                Text("蓝牙配对码").font(.caption).foregroundStyle(.secondary)
                Text(code).font(.system(size: 40, weight: .bold, design: .monospaced))
                Text("输入系统配对框 · 点数字可复制").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(.regularMaterial)
            .onTapGesture { UIPasteboard.general.string = code }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityHint("复制本次蓝牙配对码")
        }
    }

    private var connectionLog: some View {
        NavigationStack {
            ScrollView {
                Text(configurationSummary + "\n\n" + (channel.lines.isEmpty
                    ? "暂无连接记录。资料未完善时，也可以导出本页反馈。"
                    : channel.lines.joined(separator: "\n")))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle("连接记录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let url = channel.exportLogURL(configurationSummary: configurationSummary) {
                        ShareLink(item: url) { Label("导出记录", systemImage: "square.and.arrow.up") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { showLog = false } }
            }
        }
    }

    private func refreshLocalState() {
        unlocked = KeyAccessGate.unlocked(vin: targetVIN)
        guard unlocked else { materialReady = false; credentialPresent = false; return }
        let status = VehicleKeyMaterial.status()
        materialReady = status.ready
        credentialPresent = status.hasCredential
    }

    /// Opening this page consumes only the selected vehicle and local cache.
    /// Registration and key download always require an explicit user action.
    private func loadAutomaticPairingParameters(verifiedVehicleList: Bool = false) {
        configurationReady = false
        do {
            let name = try pairingTargetName()
            if model.provider == .chery, !model.isDemo,
               let car = model.selected, car.vin == targetVIN,
               let metadata = car.bleMetadata, metadata.rawIdentifier != nil {
                try SelfPairingConfigurationStore.record(metadata: metadata, vin: targetVIN, expectedName: name,
                                                        verifiedVehicleList: verifiedVehicleList)
            }
            // 记录之后再激活：解析要用到刚写入的这份资料（M1E 原厂分支尤其依赖它）。
            _ = DKProfileStore.activateLocal(vin: targetVIN)
            _ = try SelfPairingConfigurationStore.resolve(vin: targetVIN, expectedName: name)
            configurationReady = true
            configurationIssue = nil
            configurationDetail = "本车连接资料已就绪。"
        } catch {
            configurationIssue = issue(for: error)
            configurationDetail = error.localizedDescription
        }
        unlocked = configurationReady
        if unlocked { refreshLocalState() }
        #if DEBUG
        rawPairingIdentifier = SelfPairingConfigurationStore.rawIdentifier(vin: targetVIN) ?? ""
        #endif
    }

    /// Only field presence and explicit numeric types enter this preflight report.
    /// No credentials, raw identifier, broadcast name or full VIN are included.
    private var diagnosticPlatform: String {
        guard let platform = model.selected?.platform,
              platform.range(of: "^[A-Za-z0-9_-]{1,24}$", options: .regularExpression) != nil else { return "未识别" }
        return platform
    }

    private var configurationSummary: String {
        let profile = DKProfileStore.profile(vin: targetVIN)
        let metadata = model.selected?.vin == targetVIN ? model.selected?.bleMetadata : nil
        func flag(_ present: Bool) -> String { present ? "有" : "无" }
        func type(_ value: Int?) -> String { value.map(String.init) ?? "未提供" }
        return [
            "车辆连接资料检查",
            "车辆：VIN 尾号 " + (targetVIN.isEmpty ? "未选择" : String(targetVIN.suffix(4))),
            "账号服务：" + model.provider.rawValue,
            "车控平台：" + diagnosticPlatform,
            "连接资料：" + (unlocked ? "已就绪" : "待完善"),
            "本机钥匙材料：" + (materialReady == true ? "存在（不代表当前车辆认证成功）" : "未就绪"),
            "配置结果：" + (configurationIssue?.rawValue ?? "ready"),
            "算法来源：" + (SelfPairingConfigurationStore.diagnostics(vin: targetVIN).algorithmSource?.rawValue ?? "未确定"),
            "说明：" + (configurationIssue?.message ?? "本车连接资料已就绪。"),
            "车辆列表字段：原始标识=" + flag(metadata?.rawIdentifier != nil)
                + "，配对类型=" + type(metadata?.pairCodeType) + "，名称类型=" + type(metadata?.bleNameType),
            "连接参数字段：原始标识=" + flag(profile?.rawBLEIdentifier != nil)
                + "，配对类型=" + type(profile?.pairCodeType) + "，名称类型=" + type(profile?.bleNameType),
            "最近更新：" + (refreshResult.isEmpty ? "本页尚未更新" : refreshResult),
        ].joined(separator: "\n")
    }

    private func issue(for error: Error) -> DigitalKeyConnectionIssue {
        if let error = error as? SelfPairingConfigurationStore.ConfigurationError {
            switch error {
            case .missingVIN, .missingTarget: return .missingTarget
            case .missingNameType: return .missingNameType
            case .invalidTarget: return .invalidTarget
            case .targetMismatch: return .targetMismatch
            case .expiredProfile: return .expiredProfile
            case .missingIdentifier: return .missingIdentifier
            case .missingType: return .missingPairingType
            case .unsupportedNameType: return .unsupportedNameType
            case .invalidCache: return .invalidCache
            }
        }
        if error is SelfKeyTarget.ValidationError { return .targetMismatch }
        if let error = error as? PairCode.Failure, error == .unsupportedType { return .unsupportedPairingType }
        return .unknown
    }

    private func connect() {
        operationError = ""
        storedVIN = targetVIN
        vin = targetVIN
        do {
            let name = try pairingTargetName()
            if channel.needsPairing { channel.clearPairingBlock() }
            channel.start(expectedName: name, vin: targetVIN, monitorSeconds: 240)
        } catch { operationError = issue(for: error).message }
    }
    private func disconnect() { channel.stop(); daemonOn = false }
    private func setAutomaticConnection(_ on: Bool) {
        operationError = ""
        #if DEBUG
        if model.isDemo {
            channel.applyDemoPreview(on ? .daemon : .idle, vin: targetVIN)
            daemonOn = on
            return
        }
        #endif
        if !on { channel.stopDaemon(); daemonOn = false; return }
        do {
            let name = try pairingTargetName()
            storedVIN = targetVIN
            channel.startDaemon(expectedName: name, vin: targetVIN)
            daemonOn = channel.daemonRunning
        } catch {
            daemonOn = false
            operationError = issue(for: error).message
        }
    }

    #if DEBUG
    private var developerTools: some View {
        NavigationStack {
            Form {
                Section("本车资料") {
                    LabeledContent("VIN", value: targetVIN)
                    TextField("广播名覆盖（留空自动读取）", text: $expectedName)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    if let name = try? pairingTargetName() { LabeledContent("已识别广播", value: name) }
                    Text(configurationDetail).font(.caption).textSelection(.enabled)
                    refreshVehicleButton
                    TextField("原始蓝牙 ID", text: $rawPairingIdentifier)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button("确认类型 2 并保存本车参数") {
                        do {
                            try SelfPairingConfigurationStore.save(rawIdentifier: rawPairingIdentifier,
                                type: 2, vin: targetVIN, expectedName: pairingTargetName())
                            loadAutomaticPairingParameters()
                        } catch { configurationDetail = error.localizedDescription }
                    }.disabled(channel.running)
                }
                Section("诊断信息") {
                    LabeledContent("阶段", value: channel.phase.title)
                    LabeledContent("状态帧", value: "\(channel.frameCount)")
                    Text(channel.detail).font(.caption)
                }
            }
            .navigationTitle("开发者工具").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { showDeveloperTools = false } } }
        }
    }
    #endif
}
#endif
