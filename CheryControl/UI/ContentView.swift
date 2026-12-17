import CheryVehicleSDK
import MapKit
import SwiftUI

// MARK: - Adaptive Studio Theme (Light Porcelain & Dark Obsidian)

struct StudioTheme {
    let scheme: ColorScheme

    var isDark: Bool { scheme == .dark }

    var background: Color {
        isDark ? Color(red: 0.133, green: 0.141, blue: 0.157) : Color(red: 0.933, green: 0.945, blue: 0.961) // #222428 vs #EEF1F5
    }

    var dockSurface: Color {
        isDark ? Color(red: 0.173, green: 0.184, blue: 0.204) : Color.white
    }

    var tileSurface: Color {
        isDark ? Color(red: 0.204, green: 0.216, blue: 0.239) : Color(red: 0.957, green: 0.965, blue: 0.976)
    }

    var pillSurface: Color {
        isDark ? Color.white.opacity(0.07) : Color.white
    }

    var primaryText: Color {
        isDark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15)
    }

    var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.55)
    }

    var tertiaryText: Color {
        isDark ? Color.white.opacity(0.38) : Color.black.opacity(0.35)
    }

    var divider: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    var borderGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color.white.opacity(0.16), Color.white.opacity(0.04)]
                : [Color.black.opacity(0.08), Color.black.opacity(0.04)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var cardShadow: Color {
        isDark ? Color.clear : Color.black.opacity(0.06)
    }

    var accent: Color {
        isDark ? Color(red: 0.48, green: 0.84, blue: 0.98) : Color(red: 0.18, green: 0.45, blue: 0.92)
    }

    var statusReady: Color {
        isDark ? Color(red: 0.24, green: 0.85, blue: 0.58) : Color(red: 0.12, green: 0.68, blue: 0.42)
    }

    var statusWarn: Color {
        Color(red: 0.94, green: 0.56, blue: 0.16)
    }

    var carImageName: String {
        isDark ? "StudioSUV" : "StudioSUVLight"
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var quickActions = HomeQuickActionCoordinator.shared
    @State private var homeQuickAction: PreparedHomeQuickAction?
    private var installedIdentity: String {
        SupporterPresentationPolicy.identity(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "", build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        Group {
            if model.loggedIn {
                MainTabView()
            } else {
                LoginView()
            }
        }
        .tint(theme.accent)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.requestAutomaticRefresh() }
        }
        .onReceive(quickActions.$pendingType) { type in
            guard type != nil, let entry = quickActions.take() else { return }
            Task {
                if let car = await model.prepareHomeQuickAction(entry), !Task.isCancelled {
                    homeQuickAction = PreparedHomeQuickAction(entry: entry, vehicle: car)
                }
            }
        }
        .confirmationDialog(
            homeQuickAction.map { "执行桌面快捷操作「\($0.entry.title)」？" } ?? "确认桌面快捷操作",
            isPresented: Binding(
                get: { homeQuickAction != nil },
                set: { if !$0 { homeQuickAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let request = homeQuickAction {
                Button("确认执行", role: request.entry.action?.isHighRisk == true ? .destructive : nil) {
                    homeQuickAction = nil
                    Task { await model.executeHomeQuickAction(request.entry, vehicleID: request.vehicle.controlID) }
                }
            }
            Button("取消", role: .cancel) { homeQuickAction = nil }
        } message: {
            if let request = homeQuickAction {
                Text("\(request.vehicle.name) · VIN 尾号 \(request.vehicle.shortVIN)")
            }
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil } }
            )
        ) {
            Button("知道了") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

private struct PreparedHomeQuickAction {
    let entry: HomeQuickAction
    let vehicle: Vehicle
}

// MARK: - 3-Tab Shell (爱车 / 车辆 / 我的)

struct MainTabView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        TabView {
            GarageView()
                .tabItem { Label("爱车", systemImage: "car.fill") }

            VehicleTabView()
                .tabItem { Label("车辆", systemImage: "square.grid.2x2") }

            ProfileTabView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
        .tint(theme.accent)
    }
}

// MARK: - Login

struct LoginView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var phone = ""
    @State private var password = ""
    @State private var smsCode = ""
    @State private var imageCode = ""
    @State private var useSMS = false

    private var canSubmit: Bool {
        guard !model.isBusy, phone.count == 11 else { return false }
        return useSMS ? smsCode.count >= 4 : !password.isEmpty
    }

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        ZStack {
            theme.background.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CAR CONNECT")
                            .font(.caption.weight(.semibold))
                            .tracking(2.5)
                            .foregroundStyle(theme.secondaryText)
                            .padding(.top, 44)

                        Text("连接你的爱车")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                    }

                    Picker("服务通道", selection: Binding(
                        get: { model.provider },
                        set: { next in Task { await model.switchProvider(next) } }
                    )) {
                        ForEach(VehicleProvider.allCases, id: \.self) { p in
                            Text(p.title).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.isBusy)

                    Picker("登录方式", selection: $useSMS) {
                        Text("密码登录").tag(false)
                        Text("短信验证码").tag(true)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 0) {
                        TextField("11 位手机号", text: $phone)
                            .accessibilityIdentifier("loginPhone")
                            .keyboardType(.phonePad)
                            .textContentType(.username)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)

                        Divider().overlay(theme.divider)

                        if useSMS {
                            if model.provider == .qq {
                                HStack {
                                    TextField("图形验证码", text: $imageCode)
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 14)
                                    Button("获取图片") {
                                        Task { await model.requestQQImage(phone: phone) }
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.trailing, 14)
                                    .disabled(phone.count != 11 || model.isBusy)
                                }
                                if let b64 = model.qqImageBase64,
                                   let data = Data(base64Encoded: b64),
                                   let uiImage = UIImage(data: data) {
                                    Image(uiImage: uiImage)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(height: 44)
                                        .padding(.bottom, 8)
                                }
                                Divider().overlay(theme.divider)
                            }

                            HStack {
                                TextField("短信验证码", text: $smsCode)
                                    .keyboardType(.numberPad)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 15)

                                TimelineView(.periodic(from: .now, by: 1)) { _ in
                                    let remaining = model.smsCooldownSeconds
                                    Button(remaining > 0 ? "\(remaining)s" : "发送验证码") {
                                        Task { await model.requestSMSCode(phone: phone, imageCode: imageCode) }
                                    }
                                    .accessibilityIdentifier("loginSendSMS")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.trailing, 16)
                                    .disabled(phone.count != 11 || remaining > 0 || model.isBusy)
                                }.fixedSize()
                            }
                        } else {
                            SecureField("账号密码", text: $password)
                                .textContentType(.password)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                        }
                    }
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 10, y: 4)

                    if let hint = model.smsHint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(theme.accent)
                    }

                    VStack(spacing: 12) {
                        Button {
                            let pwd = password
                            password = ""
                            Task {
                                if useSMS {
                                    await model.loginSMS(phone: phone, code: smsCode)
                                } else {
                                    await model.login(phone: phone, password: pwd)
                                }
                            }
                        } label: {
                            HStack {
                                Spacer()
                                if model.isBusy {
                                    ProgressView().tint(theme.isDark ? .black : .white)
                                } else {
                                    Text("登录")
                                        .font(.body.weight(.semibold))
                                }
                                Spacer()
                            }
                            .frame(height: 50)
                            .background(
                                (theme.isDark ? Color.white : theme.accent).opacity(canSubmit ? 1 : 0.3),
                                in: RoundedRectangle(cornerRadius: 14)
                            )
                            .foregroundStyle(theme.isDark ? .black : .white)
                        }
                        .disabled(!canSubmit)

                        Button {
                            model.enterDemo()
                        } label: {
                            Text("体验演示车辆")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.secondaryText)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                        }
                        .disabled(model.isBusy)
                    }

                    Text("非官方独立客户端 · 凭证安全保存在本机钥匙串。")
                        .font(.caption2)
                        .foregroundStyle(theme.tertiaryText)
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)

        }
        .sheet(item: Binding(get: { model.pendingSMSChallenge }, set: { if $0 == nil { model.cancelSMSChallenge() } }), onDismiss: { model.cancelSMSChallenge() }) { request in
            SliderCaptchaView(session: request.session) { result in
                Task { await model.completeSMSChallenge(request, result: result, currentPhone: phone) }
            }
        }
        .onChange(of: phone) { _, _ in model.cancelSMSChallenge() }
        .onChange(of: useSMS) { _, enabled in
            if !enabled { model.cancelSMSChallenge() }
        }
        .onDisappear { model.cancelSMSChallenge() }
    }
}

// MARK: - Tab 1: Garage Console

struct GarageView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("chery.colorScheme") private var colorSchemeMode = "system"
    @AppStorage("chery.holdEngineControl") private var holdEngineControl = true
    @AppStorage("chery.holdUnlockControl") private var holdUnlockControl = true
    @AppStorage("chery.tyreUnit") private var tyreUnitRaw = TyrePressureUnit.bar.rawValue
    @ObservedObject private var macroStore = VehicleMacroStore.shared
    @ObservedObject private var homeTopLayout = HomeTopLayoutStore.shared
    @State private var pendingConfirm: VehicleAction?
    @State private var pendingMacro: VehicleMacro?
    @State private var editingMacro: VehicleMacro?
    @State private var showingNewMacro = false
    @State private var showHomeTopLayout = false
    @State private var showClimate = false
    @State private var closureOperation: String?
    @State private var showLocation = false
    #if BLUETOOTH_KEYS_ENABLED
    @State private var showBluetoothKey = false
    #endif

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        ZStack(alignment: .top) {
            theme.background.ignoresSafeArea()

            // Dynamic Ambient Studio Spotlight reacting to live vehicle state
            RadialGradient(
                colors: [ambientAuraColor(theme: theme).opacity(theme.isDark ? 0.16 : 0.10), .clear],
                center: UnitPoint(x: 0.5, y: 0.34),
                startRadius: 16,
                endRadius: 270
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.55), value: model.snapshot.isEngineRunning)
            .animation(.easeInOut(duration: 0.55), value: model.snapshot.isAirOn)
            .animation(.easeInOut(duration: 0.55), value: model.snapshot.isLocked)

            VStack(spacing: 0) {
                topBar(theme: theme)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)

                if let car = model.selected {
                    if homeTopLayout.config.order == .telemetryFirst {
                        telemetrySection(car: car, theme: theme)
                        Spacer(minLength: 4)
                        carStageSection(car: car, theme: theme)
                        Spacer(minLength: 4)
                    } else {
                        Spacer(minLength: 4)
                        carStageSection(car: car, theme: theme)
                        Spacer(minLength: 4)
                        telemetrySection(car: car, theme: theme)
                            .padding(.bottom, 6)
                    }

                    // One-Tap Scene Macros Strip (hidden completely when user has no macros)
                    if !macroStore.macros.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(macroStore.macros) { macro in
                                let isRunningThis = macroStore.runningMacroID == macro.id
                                Button {
                                    if isRunningThis {
                                        macroStore.cancelRunning()
                                    } else {
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        pendingMacro = macro
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        if isRunningThis {
                                            ProgressView().controlSize(.mini).tint(theme.accent)
                                        } else {
                                            Image(systemName: macro.icon)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(theme.accent)
                                        }
                                        Text(isRunningThis ? "停止" : macro.name)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(theme.primaryText)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(isRunningThis ? theme.accent.opacity(0.16) : theme.pillSurface, in: Capsule())
                                    .overlay(
                                        Capsule().stroke(
                                            isRunningThis ? AnyShapeStyle(theme.accent.opacity(0.6)) : AnyShapeStyle(theme.borderGradient),
                                            lineWidth: 1
                                        )
                                    )
                                    .shadow(color: theme.cardShadow, radius: 5, y: 2)
                                }
                                .contextMenu {
                                    Button {
                                        pendingMacro = macro
                                    } label: {
                                        Label("立即执行", systemImage: "play.fill")
                                    }
                                    Button {
                                        editingMacro = macro
                                    } label: {
                                        Label("编辑组合", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        macroStore.delete(macro.id)
                                    } label: {
                                        Label("删除组合", systemImage: "trash")
                                    }
                                }
                                .disabled((controlsDisabled && !isRunningThis) || (macroStore.runningMacroID != nil && !isRunningThis))
                            }

                            Button {
                                showingNewMacro = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(theme.secondaryText)
                                    .frame(width: 28, height: 28)
                                    .background(theme.pillSurface, in: Circle())
                                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                            }
                            }
                            .padding(.horizontal, 18)
                        }
                        .padding(.bottom, 8)
                    }

                    // Bottom Glass Control Dock (3-Circle Hero + 3x2 Grid)
                    VStack(spacing: 16) {
                        HStack(spacing: 0) {
                            Spacer()

                            DockCircleButton(
                                title: "闪灯鸣笛",
                                icon: "speaker.wave.3.fill",
                                size: 52,
                                theme: theme,
                                isActive: false,
                                isLoading: model.activeAction == .findCar,
                                disabled: controlsDisabled
                            ) {
                                trigger(.findCar)
                            }

                            Spacer()

                            if car.prefersClimateHomeControl {
                                let airOn = model.snapshot.isAirOn == true
                                DockHeroStartButton(
                                    title: airOn ? "关闭空调" : "开启空调",
                                    icon: "fan.fill",
                                    theme: theme,
                                    isRunning: airOn,
                                    isLoading: model.activeAction == .airOn || model.activeAction == .airOff,
                                    disabled: controlsDisabled,
                                    requiresHold: false
                                ) {
                                    showClimate = true
                                }
                            } else {
                                let running = model.snapshot.isEngineRunning == true
                                let engineNeedsHold = holdEngineControl && !model.confirmAllActions
                                DockHeroStartButton(
                                    title: running ? "熄火" : "启动车辆",
                                    icon: "power",
                                    theme: theme,
                                    isRunning: running,
                                    isLoading: model.activeAction == .engineStart || model.activeAction == .engineStop,
                                    disabled: controlsDisabled,
                                    requiresHold: engineNeedsHold
                                ) {
                                    trigger(running ? .engineStop : .engineStart, skipConfirm: engineNeedsHold)
                                }
                            }

                            Spacer()

                            let isLocked = model.snapshot.isLocked
                            let unlockNeedsHold = isLocked == true && holdUnlockControl && !model.confirmAllActions
                            DockCircleButton(
                                title: isLocked == true ? "解锁" : "上锁",
                                icon: isLocked == true ? "lock.open.fill" : "lock.fill",
                                size: 52,
                                theme: theme,
                                isActive: isLocked == false,
                                isLoading: model.activeAction == .lock || model.activeAction == .unlock,
                                disabled: controlsDisabled,
                                requiresHold: unlockNeedsHold
                            ) {
                                trigger(isLocked == true ? .unlock : .lock, skipConfirm: unlockNeedsHold)
                            }

                            Spacer()
                        }
                        .padding(.top, 4)

                        LazyVGrid(columns: gridColumns, spacing: 10) {
                            DockGridButton(
                                title: model.snapshot.isAirOn == true ? "空调 \(model.airTemperature)°" : "空调",
                                icon: "fan.fill",
                                theme: theme,
                                isActive: model.snapshot.isAirOn == true,
                                isLoading: model.activeAction == .airOn || model.activeAction == .airOff,
                                disabled: controlsDisabled,
                                isSpinning: model.snapshot.isAirOn == true
                            ) {
                                showClimate = true
                            }

                            DockGridButton(
                                title: "车窗通风",
                                icon: "wind",
                                theme: theme,
                                isActive: model.snapshot.windowState == "通风中",
                                isLoading: model.activeAction == .windowVent,
                                disabled: controlsDisabled
                            ) {
                                trigger(.windowVent)
                            }

                            DockGridButton(
                                title: "关车窗",
                                icon: "arrow.up.to.line",
                                theme: theme,
                                isActive: false,
                                isLoading: model.activeAction == .windowClose,
                                disabled: controlsDisabled
                            ) {
                                trigger(.windowClose)
                            }

                            let permissions = model.permissions(for: car)
                            if permissions.allows("basic:tailgateOpen", vehicle: car) || permissions.allows("basic:tailgateClose", vehicle: car) {
                            DockGridButton(
                                title: car.isZhiyun && permissions.tailgateOpen != true && permissions.tailgateClose != true ? "后备箱解锁" : "尾门开关",
                                icon: "car.rear",
                                theme: theme,
                                isActive: false,
                                isLoading: model.activeAction == .tailgateOpen,
                                disabled: controlsDisabled,
                                requiresHold: false
                            ) {
                                if car.isZhiyun && permissions.tailgateOpen != true && permissions.tailgateClose != true {
                                    sendConfigured(title: "后备箱解锁", action: "zhiyun:trunkUnlock", params: [:], for: car)
                                } else { closureOperation = "tailgate" }
                            }
                            }

                            if permissions.allows(car.isZhiyun ? "zhiyun:sunroofOpen" : "sunroof", vehicle: car) {
                            DockGridButton(
                                title: "天窗控制",
                                icon: "sun.max",
                                theme: theme,
                                isActive: false,
                                isLoading: false,
                                disabled: controlsDisabled
                            ) {
                                closureOperation = "sunroof"
                            }
                            }

                            DockGridButton(
                                title: "车辆位置",
                                icon: "location.fill",
                                theme: theme,
                                isActive: false,
                                isLoading: false,
                                disabled: model.isBusy
                            ) {
                                showLocation = true
                            }
                        }
                    }
                    .padding(16)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 26))
                    .overlay(RoundedRectangle(cornerRadius: 26).stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 14, y: 6)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                } else {
                    Spacer()
                    ContentUnavailableView(
                        "暂无绑定车辆",
                        systemImage: "car.2",
                        description: Text("点击右上角刷新，或检查官方 App 绑定状态。")
                    )
                    Spacer()
                }
            }

            if model.banner != .idle {
                FloatingToast(
                    banner: model.banner,
                    theme: theme,
                    onQuery: { Task { await model.checkPendingReceipt() } },
                    onDismiss: { Task { await model.dismissPendingCommand() } }
                )
                .padding(.top, 56)
                .padding(.horizontal, 18)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.banner)
        .onAppear { model.requestAutomaticRefresh() }
        .confirmationDialog(closureOperation == "tailgate" ? "尾门控制" : "天窗控制", isPresented: Binding(get: { closureOperation != nil }, set: { if !$0 { closureOperation = nil } }), titleVisibility: .visible) {
            if closureOperation == "tailgate", let car = model.selected {
                if model.permissions(for: car).allows("basic:tailgateOpen", vehicle: car) {
                    Button("打开尾门") { closureOperation = nil; trigger(.tailgateOpen) }
                }
                if model.permissions(for: car).allows("basic:tailgateClose", vehicle: car) {
                    Button("关闭尾门") { closureOperation = nil; trigger(.tailgateClose) }
                }
            } else if let car = model.selected {
                Button("打开天窗") { closureOperation = nil; sendSunroof("1", title: "打开天窗", car: car) }
                Button("天窗通风") { closureOperation = nil; sendSunroof("2", title: "天窗通风", car: car) }
                Button("关闭天窗") { closureOperation = nil; sendSunroof("0", title: "关闭天窗", car: car) }
            }
            Button("取消", role: .cancel) { closureOperation = nil }
        } message: { Text("仅适用于车辆具备对应硬件及远控权限的情况；尾门解锁不等于电动开闭。") }

        .confirmationDialog(
            pendingConfirm.map { "确认\($0.title)？" } ?? "确认操作",
            isPresented: Binding(
                get: { pendingConfirm != nil },
                set: { if !$0 { pendingConfirm = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let action = pendingConfirm {
                Button("确认\(action.title)", role: action == .engineStart || action == .unlock ? .destructive : nil) {
                    pendingConfirm = nil
                    Task { await model.perform(action, airTemp: model.airTemperature) }
                }
            }
            Button("取消", role: .cancel) { pendingConfirm = nil }
        } message: {
            if let action = pendingConfirm {
                Text(model.isDemo ? "演示模式：仅模拟更新界面状态。" : action.confirmHint(for: model.selected))
            }
        }
        .confirmationDialog(
            pendingMacro.map { "执行「\($0.name)」？" } ?? "确认执行组合",
            isPresented: Binding(
                get: { pendingMacro != nil },
                set: { if !$0 { pendingMacro = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let macro = pendingMacro {
                Button("按顺序执行（\(macro.steps.count) 步）") {
                    pendingMacro = nil
                    macroStore.run(macro, model: model)
                }
                Button("编辑此组合") {
                    editingMacro = macro
                    pendingMacro = nil
                }
            }
            Button("取消", role: .cancel) { pendingMacro = nil }
        } message: {
            if let macro = pendingMacro {
                Text("将依次执行：\(macro.summary)\n若任一步骤失败或未确认，会自动停止后续步骤。")
            }
        }
        .sheet(isPresented: $showingNewMacro) {
            MacroEditorSheet(existing: nil)
        }
        .sheet(item: $editingMacro) { macro in
            MacroEditorSheet(existing: macro)
        }
        .sheet(isPresented: $showClimate) {
            ClimateSheet()
                .environmentObject(model)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showLocation) {
            LocationSheet()
                .environmentObject(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHomeTopLayout) {
            NavigationStack {
                HomeTopLayoutSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { showHomeTopLayout = false }
                        }
                    }
            }
            .environmentObject(model)
        }
        #if BLUETOOTH_KEYS_ENABLED
        .sheet(isPresented: $showBluetoothKey) {
            NavigationStack {
                SelfKeyView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showBluetoothKey = false }
                        }
                    }
            }
            .environmentObject(model)
        }
        #endif

    }

    @ViewBuilder
    private func telemetrySection(car: Vehicle, theme: StudioTheme) -> some View {
        TelemetryPillBar(
            car: car,
            snapshot: model.snapshot,
            theme: theme,
            slots: homeTopLayout.config.slots
        )
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .onLongPressGesture(minimumDuration: 0.45) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showHomeTopLayout = true
        }

        HStack(spacing: 6) {
            Image(systemName: model.isDemo ? "play.circle" : "cloud")
            Text(model.isDemo ? "演示车况" : (model.snapshot.freshnessNotice ?? "云端车况 · 按车辆上报时间显示"))
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 18)
        .padding(.top, 4)
        #if BLUETOOTH_KEYS_ENABLED
        #if DEBUG
        HomeKeyConnectionNotice(vin: car.vin, theme: theme) {
            showBluetoothKey = true
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        #else
        if !model.isDemo {
            HomeKeyConnectionNotice(vin: car.vin, theme: theme) {
                showBluetoothKey = true
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
        }
        #endif
        #endif

        // Hybrid electric strip OR EV CLTC/WLTC detail strip
        if model.snapshot.hasElectricEnergy && !car.isPureElectric {
            HybridElectricStrip(snapshot: model.snapshot, theme: theme)
                .padding(.horizontal, 18)
                .padding(.top, 6)
        } else if car.isPureElectric && (model.snapshot.electricRangeCltcKm != "—" || model.snapshot.electricRangeWltcKm != "—") {
            HStack(spacing: 12) {
                if model.snapshot.electricRangeCltcKm != "—" {
                    Text("CLTC \(model.snapshot.electricRangeCltcKm) km")
                }
                if model.snapshot.electricRangeWltcKm != "—" {
                    Text("WLTC \(model.snapshot.electricRangeWltcKm) km")
                }
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(theme.secondaryText)
            .padding(.top, 4)
        }

        // Closure warning badge if present
        let closure = VehicleClosureStatus(snapshot: model.snapshot)
        if closure.hasUnclosed {
            HStack(spacing: 8) {
                Label(closure.title, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.statusWarn)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.statusWarn.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.top, 5)
        }
    }

    @ViewBuilder
    private func carStageSection(car: Vehicle, theme: StudioTheme) -> some View {
        Studio3DCarView(
            car: car,
            snapshot: model.snapshot,
            vin: car.vin,
            vehicleName: car.name,
            theme: theme,
            tyres: model.snapshot.tyres,
            isFlashing: model.activeAction == .findCar,
            isEngineRunning: model.snapshot.isEngineRunning == true,
            isLocked: model.snapshot.isLocked,
            updatedAt: model.snapshot.updatedAt,
            onCustomizeBadges: { showHomeTopLayout = true }
        )
    }

    private func sendSunroof(_ value: String, title: String, car: Vehicle) {
        if car.isZhiyun {
            let action = value == "0" ? "zhiyun:sunroofClose" : value == "2" ? "zhiyun:sunroofVent" : "zhiyun:sunroofOpen"
            sendConfigured(title: title, action: action, params: [:], for: car)
            return
        }
        let type = car.sunroofType ?? "0"
        sendConfigured(title: title, action: "sunroof", params: ["skylightType": .string(type), "controlType": .string(value)], for: car)
    }

    private var controlsDisabled: Bool {
        model.isBusy || (!model.isDemo && (model.pendingTicket != nil || model.selected?.supportsRemoteControl != true))
    }

    private func ambientAuraColor(theme: StudioTheme) -> Color {
        if model.activeAction == .findCar { return .white }
        if model.snapshot.isEngineRunning == true { return theme.statusReady }
        if model.snapshot.isAirOn == true { return theme.accent }
        if model.snapshot.isLocked == false { return theme.statusWarn }
        return theme.accent
    }

    private func topBar(theme: StudioTheme) -> some View {
        HStack(spacing: 10) {
            if model.vehicles.count > 1, let car = model.selected {
                Menu {
                    ForEach(model.vehicles) { item in
                        Button {
                            model.selectVehicle(item)
                        } label: {
                            HStack {
                                Text("\(item.name) · \(item.shortVIN)")
                                if item == car { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(car.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.pillSurface, in: Capsule())
                    .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 6, y: 2)
                }
                .disabled(model.isBusy)
            } else {
                Text(model.selected?.name ?? "智联车控")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.pillSurface, in: Capsule())
                    .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
            }

            if model.isDemo {
                Text("DEMO")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.pillSurface, in: Capsule())
            }

            Spacer()

            #if BLUETOOTH_KEYS_ENABLED
            BluetoothKeyStatusButton(theme: theme) {
                showBluetoothKey = true
            }
            #endif

            // Quick Light/Dark Toggle
            Button {
                colorSchemeMode = theme.isDark ? "light" : "dark"
            } label: {
                Image(systemName: theme.isDark ? "sun.max" : "moon.stars")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.primaryText.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .background(theme.pillSurface, in: Circle())
                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 6, y: 2)
            }

            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.primaryText.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .background(theme.pillSurface, in: Circle())
                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                    .shadow(color: theme.cardShadow, radius: 6, y: 2)
            }
            .disabled(model.isBusy)
        }
    }

    private func trigger(_ action: VehicleAction, skipConfirm: Bool = false) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if model.confirmAllActions && !skipConfirm {
            pendingConfirm = action
        } else {
            Task { await model.perform(action, airTemp: model.airTemperature) }
        }
    }

    private func sendConfigured(title: String, action: String, params: [String: JSON], for car: Vehicle) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let control = ConfiguredControl(title: title, action: action, parameters: params)
        Task { await model.performConfigured(control, expectedVehicleID: car.controlID) }
    }
}

#if BLUETOOTH_KEYS_ENABLED
private struct BluetoothKeyStatusButton: View {
    let theme: StudioTheme
    let action: () -> Void
    @ObservedObject private var channel = SelfKeyChannel.shared
    @State private var pulse = false

    private var isConnected: Bool { channel.isConnectionVerified }
    private var isConnecting: Bool { !isConnected && channel.running }
    private var isDaemon: Bool { !isConnected && !isConnecting && channel.daemonRunning }

    private var tint: Color {
        if isConnected { return theme.statusReady }
        if isConnecting || isDaemon { return theme.accent }
        return theme.tertiaryText
    }

    private var accessibilityStatus: String {
        if isConnected { return "已连接" }
        if isConnecting { return "连接中" }
        if isDaemon { return "自动守护中" }
        return "未连接"
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if isConnecting {
                    Circle()
                        .stroke(tint.opacity(pulse ? 0.0 : 0.72), lineWidth: 1.8)
                        .frame(width: 34, height: 34)
                        .scaleEffect(pulse ? 1.42 : 1.0)
                } else if isDaemon {
                    Circle()
                        .stroke(tint.opacity(pulse ? 0.45 : 0.14), lineWidth: 1.4)
                        .frame(width: 38, height: 38)
                }

                Image(systemName: isConnected ? "key.radiowaves.forward.fill" : "key.horizontal.fill")
                    .font(.system(size: 13.5, weight: isConnected || isConnecting ? .semibold : .medium))
                    .foregroundStyle(isConnected || isConnecting || isDaemon ? tint : theme.primaryText.opacity(0.86))
                    .frame(width: 34, height: 34)
                    .background(
                        (isConnected || isConnecting || isDaemon)
                            ? AnyShapeStyle(tint.opacity(isConnected ? (theme.isDark ? 0.24 : 0.18) : (theme.isDark ? 0.16 : 0.12)))
                            : AnyShapeStyle(theme.pillSurface),
                        in: Circle()
                    )
                    .overlay(
                        Circle().stroke(
                            (isConnected || isConnecting || isDaemon)
                                ? AnyShapeStyle(tint.opacity(isConnected ? 0.85 : 0.6))
                                : AnyShapeStyle(theme.borderGradient),
                            lineWidth: isConnected ? 1.5 : 1.1
                        )
                    )
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(isConnected || isConnecting || isDaemon ? tint : theme.tertiaryText.opacity(0.75))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(theme.background, lineWidth: 1.5))
                            .offset(x: 0, y: 0)
                    }
                    .shadow(
                        color: isConnected ? tint.opacity(0.45) : (isConnecting ? tint.opacity(0.28) : theme.cardShadow),
                        radius: isConnected ? 9 : 6,
                        y: isConnected ? 0 : 2
                    )
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("蓝牙钥匙")
        .accessibilityValue(accessibilityStatus)
        .onAppear { updateAnimation() }
        .onChange(of: isConnecting) { _, _ in updateAnimation() }
        .onChange(of: isDaemon) { _, _ in updateAnimation() }
    }

    private func updateAnimation() {
        pulse = false
        if isConnecting {
            withAnimation(.easeOut(duration: 1.15).repeatForever(autoreverses: false)) {
                pulse = true
            }
        } else if isDaemon {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
#endif

// MARK: - Tab 2: Vehicle Tools & Extended Controls

struct VehicleTabView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var photoStore = VehiclePhotoStore.shared
    @ObservedObject private var macroStore = VehicleMacroStore.shared
    @State private var showLocation = false
    @State private var showPhotoCalibrator = false
    @State private var editingMacro: VehicleMacro?
    @State private var showingNewMacro = false

    private let twoColumns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            ZStack(alignment: .top) {
                theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let car = model.selected {
                            // Vehicle Summary Card
                            HStack(spacing: 14) {
                                Group {
                                    if let custom = photoStore.customImage(for: car.vin) {
                                        Image(uiImage: custom)
                                            .resizable()
                                            .scaledToFit()
                                    } else {
                                        Image(theme.carImageName)
                                            .resizable()
                                            .scaledToFit()
                                    }
                                }
                                .frame(width: 96, height: 54)
                                .background(theme.background, in: RoundedRectangle(cornerRadius: 10))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderGradient, lineWidth: 0.8))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(car.name)
                                        .font(.headline)
                                        .foregroundStyle(theme.primaryText)
                                    Text("VIN ···· \(car.shortVIN)  ·  \(car.platformLabel)")
                                        .font(.caption)
                                        .foregroundStyle(theme.secondaryText)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)

                            if car.isJetour && !model.isDemo {
                                NavigationLink { JetourControlSettingsView(car: car) } label: {
                                    Label("捷途车控密码", systemImage: "lock.shield")
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                }
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 16))
                            }

                            // One-Tap Scene Macros Card
                            HStack {
                                Text("一键组合场景")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                Spacer()
                                if macroStore.macros.isEmpty {
                                    Button("恢复默认") {
                                        macroStore.resetDefaults()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                    .padding(.trailing, 8)
                                }
                                Button {
                                    showingNewMacro = true
                                } label: {
                                    Label("新建", systemImage: "plus")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                if macroStore.macros.isEmpty {
                                    Text("暂无一键组合，点击右上角「新建」或「恢复默认」。")
                                        .font(.caption)
                                        .foregroundStyle(theme.secondaryText)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                }
                                ForEach(Array(macroStore.macros.enumerated()), id: \.element.id) { index, macro in
                                    let isRunning = macroStore.runningMacroID == macro.id
                                    HStack(spacing: 12) {
                                        Button {
                                            if isRunning { macroStore.cancelRunning() }
                                            else { macroStore.run(macro, model: model) }
                                        } label: {
                                            HStack(spacing: 12) {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .fill(theme.accent.opacity(0.15))
                                                        .frame(width: 32, height: 32)
                                                    if isRunning {
                                                        ProgressView().controlSize(.mini).tint(theme.accent)
                                                    } else {
                                                        Image(systemName: macro.icon)
                                                            .font(.system(size: 14, weight: .semibold))
                                                            .foregroundStyle(theme.accent)
                                                    }
                                                }
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(macro.name)
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(theme.primaryText)
                                                    Text(macro.summary)
                                                        .font(.caption2)
                                                        .foregroundStyle(theme.secondaryText)
                                                        .lineLimit(1)
                                                }
                                                Spacer()
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .disabled(model.isBusy && !isRunning)

                                        HStack(spacing: 8) {
                                            Button {
                                                editingMacro = macro
                                            } label: {
                                                Image(systemName: "pencil")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(theme.secondaryText)
                                                    .frame(width: 28, height: 28)
                                                    .background(theme.tileSurface, in: Circle())
                                            }
                                            Button {
                                                withAnimation { macroStore.delete(macro.id) }
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.red)
                                                    .frame(width: 28, height: 28)
                                                    .background(Color.red.opacity(0.12), in: Circle())
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)

                                    if index < macroStore.macros.count - 1 {
                                        Divider().overlay(theme.divider).padding(.leading, 58)
                                    }
                                }
                            }
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)

                            // Comfort 2x2 Grid
                            Text("舒适与车身")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)

                            LazyVGrid(columns: twoColumns, spacing: 12) {
                                StudioFeatureTile(
                                    title: "座椅加热",
                                    subtitle: "主驾 · 10 分钟",
                                    icon: "flame.fill",
                                    tint: theme.statusWarn,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    send(title: "座椅加热", action: "seat", params: ["seatHeatType": .string("1"), "times": .number(10)], for: car)
                                }

                                StudioFeatureTile(
                                    title: "座椅通风",
                                    subtitle: "主驾 · 10 分钟",
                                    icon: "snowflake",
                                    tint: theme.accent,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    send(title: "座椅通风", action: "seat", params: ["seatVentilationType": .string("1"), "times": .number(10)], for: car)
                                }

                                StudioFeatureTile(
                                    title: "前挡除霜",
                                    subtitle: "加热 · 10 分钟",
                                    icon: "windshield.front.and.heat.waves",
                                    tint: theme.accent,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    send(title: "前挡风除霜", action: "front_windshield", params: ["frontWindshieldHeat": .string("1"), "times": .number(10)], for: car)
                                }

                                StudioFeatureTile(
                                    title: "一键降窗",
                                    subtitle: "透气散热",
                                    icon: "arrow.down.to.line",
                                    tint: theme.statusReady,
                                    theme: theme,
                                    disabled: model.isBusy
                                ) {
                                    Task { await model.perform(.windowOpen) }
                                }
                            }

                            // Tools & Extensions
                            Text("扩展与连接")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                Button {
                                    showLocation = true
                                } label: {
                                    StudioNavRow(
                                        icon: "location.fill",
                                        iconBg: theme.accent,
                                        title: "车辆位置",
                                        subtitle: "查看最近上报停放位置",
                                        theme: theme
                                    )
                                }

                                Divider().overlay(theme.divider).padding(.leading, 58)

                                Button {
                                    showPhotoCalibrator = true
                                } label: {
                                    StudioNavRow(
                                        icon: "photo.badge.plus",
                                        iconBg: theme.accent,
                                        title: "自定义车图与胎压位置",
                                        subtitle: "从相册换车图并拖动对齐四轮胎压",
                                        theme: theme
                                    )
                                }

                                Divider().overlay(theme.divider).padding(.leading, 58)

                                if car.isQQ {
                                    NavigationLink {
                                        QQChargingView(car: car)
                                    } label: {
                                        StudioNavRow(
                                            icon: "bolt.badge.clock.fill",
                                            iconBg: theme.statusReady,
                                            title: "预约充电",
                                            subtitle: "管理每日定时充电计划",
                                            theme: theme
                                        )
                                    }

                                    Divider().overlay(theme.divider).padding(.leading, 58)
                                }

                                NavigationLink {
                                    ControlAreaView(car: car)
                                } label: {
                                    StudioNavRow(
                                        icon: "slider.horizontal.3",
                                        iconBg: theme.statusWarn,
                                        title: "全部车控与自定义",
                                        subtitle: "自由编排主页快捷控制卡片",
                                        theme: theme
                                    )
                                }
                            }
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)
                        } else {
                            ContentUnavailableView("暂无绑定车辆", systemImage: "car.2")
                                .padding(.top, 60)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }

                if model.banner != .idle {
                    FloatingToast(
                        banner: model.banner,
                        theme: theme,
                        onQuery: { Task { await model.checkPendingReceipt() } },
                        onDismiss: { Task { await model.dismissPendingCommand() } }
                    )
                    .padding(.top, 8)
                    .padding(.horizontal, 18)
                }
            }
            .navigationTitle("车辆")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showLocation) {
                LocationSheet()
                    .environmentObject(model)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showPhotoCalibrator) {
                if let car = model.selected {
                    VehiclePhotoCalibratorView(vin: car.vin, vehicleName: car.name, tyres: model.snapshot.tyres)
                }
            }
            .sheet(isPresented: $showingNewMacro) {
                MacroEditorSheet(existing: nil)
            }
            .sheet(item: $editingMacro) { macro in
                MacroEditorSheet(existing: macro)
            }
        }
    }

    private func send(title: String, action: String, params: [String: JSON], for car: Vehicle) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let control = ConfiguredControl(title: title, action: action, parameters: params)
        Task { await model.performConfigured(control, expectedVehicleID: car.controlID) }
    }
}

// MARK: - Tab 3: Profile & Appearance Settings

struct ProfileTabView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("chery.colorScheme") private var colorSchemeMode = "system"
    @AppStorage("chery.vehicleControlAuthentication") private var controlAuthentication = true
    @State private var authenticationError: String?
    @State private var changingAuthentication = false
    @AppStorage("chery.holdEngineControl") private var holdEngineControl = true
    @AppStorage("chery.holdUnlockControl") private var holdUnlockControl = true
    @AppStorage("chery.tyreUnit") private var tyreUnitRaw = TyrePressureUnit.bar.rawValue
    @AppStorage("chery.showTyreTemperature") private var showTyreTemperature = true
    @AppStorage("chery.ownerNickname") private var ownerNickname = ""
    @State private var editingNickname = false
    @State private var nicknameDraft = ""
    @State private var qqGroupCopiedAlert = false

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            ZStack {
                theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // Owner Hero Card (with editable nickname)
                        HStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(theme.accent.opacity(0.16))
                                    .frame(width: 52, height: 52)
                                Image(systemName: "person.fill")
                                    .font(.title3)
                                    .foregroundStyle(theme.accent)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ownerNickname.isEmpty ? (model.selected?.name ?? "智联车控") : ownerNickname)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                Text(model.isDemo ? "本地演示 · \(model.provider.title) · \(model.vehicles.count) 台车" : "\(model.provider.title) · \(model.vehicles.count) 台绑定车辆")
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            Spacer()
                            Button {
                                nicknameDraft = ownerNickname
                                editingNickname = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                    .padding(8)
                                    .background(theme.tileSurface, in: Circle())
                            }
                        }
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Service Protocol Switcher Card
                        VStack(alignment: .leading, spacing: 10) {
                            Label("车控协议 / 服务通道", systemImage: "network")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.primaryText)
                            Picker("服务通道", selection: Binding(
                                get: { model.provider },
                                set: { next in Task { await model.switchProvider(next) } }
                            )) {
                                ForEach(VehicleProvider.allCases, id: \.self) { provider in
                                    Text(provider.title).tag(provider)
                                }
                            }
                            .pickerStyle(.segmented)
                            .disabled(model.isBusy)
                            Text("切换服务会保留各自登录态；有未确认指令时需先处理。")
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                        }
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Appearance Card
                        VStack(alignment: .leading, spacing: 12) {
                            Label("外观主题", systemImage: "circle.lefthalf.filled")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.primaryText)
                            Picker("浅色 / 深色模式", selection: $colorSchemeMode) {
                                Text("跟随系统").tag("system")
                                Text("浅色").tag("light")
                                Text("深色").tag("dark")
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(16)
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        // Bound Vehicles Card
                        if !model.vehicles.isEmpty {
                            Text("我的车辆")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                ForEach(Array(model.vehicles.enumerated()), id: \.element.id) { index, car in
                                    HStack(spacing: 12) {
                                        Button {
                                            model.selectVehicle(car)
                                        } label: {
                                            HStack(spacing: 12) {
                                                Image(systemName: "car.fill")
                                                    .foregroundStyle(car == model.selected ? theme.accent : theme.secondaryText)
                                                    .frame(width: 24)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(car.name)
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(theme.primaryText)
                                                    Text("\(car.vin) · \(car.platformLabel)" + (car.powertrainLabel.map { " · \($0)" } ?? ""))
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(theme.secondaryText)
                                                }
                                                Spacer()
                                                if car == model.selected {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(theme.accent)
                                                }
                                            }
                                        }
                                        NavigationLink {
                                            VehicleAliasEditor(car: car)
                                        } label: {
                                            Image(systemName: "pencil.circle")
                                                .foregroundStyle(theme.secondaryText)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    if index < model.vehicles.count - 1 {
                                        Divider().overlay(theme.divider).padding(.leading, 52)
                                    }
                                }
                            }
                            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                            .shadow(color: theme.cardShadow, radius: 10, y: 4)
                        }

                        // Preferences & Diagnostics
                        Text("偏好与工具")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            HStack {
                                Text("启动 / 熄火")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Spacer()
                                Picker("启动方式", selection: $holdEngineControl) {
                                    Text("长按").tag(true)
                                    Text("点按").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 130)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)

                            Divider().overlay(theme.divider).padding(.leading, 16)

                            HStack {
                                Text("解锁车门")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Spacer()
                                Picker("解锁方式", selection: $holdUnlockControl) {
                                    Text("长按").tag(true)
                                    Text("点按").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 130)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)

                            Divider().overlay(theme.divider).padding(.leading, 16)

                            HStack {
                                Text("胎压单位")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Spacer()
                                Picker("胎压单位", selection: $tyreUnitRaw) {
                                    Text("bar").tag(TyrePressureUnit.bar.rawValue)
                                    Text("kPa").tag(TyrePressureUnit.kPa.rawValue)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 130)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)

                            Divider().overlay(theme.divider).padding(.leading, 16)

                            Toggle("显示胎温", isOn: $showTyreTemperature)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                            Divider().overlay(theme.divider).padding(.leading, 16)

                            VStack(alignment: .leading, spacing: 6) {
                                Toggle("面容 / 设备密码二次验证", isOn: Binding(get: { controlAuthentication }, set: { value in
                                    guard !changingAuthentication else { return }
                                    changingAuthentication = true
                                    Task {
                                        defer { changingAuthentication = false }
                                        do {
                                            try await VehicleControlAuthentication.verify()
                                            controlAuthentication = value
                                        } catch { authenticationError = error.localizedDescription }
                                    }
                                }))
                                .disabled(changingAuthentication)
                                Text("默认开启；每次发送车控前验证身份，支持面容 ID、触控 ID 或设备密码。更改此设置也需要验证。")
                                    .font(.caption2).foregroundStyle(theme.secondaryText)
                                if let authenticationError { Text(authenticationError).font(.caption2).foregroundStyle(.orange) }
                                Toggle("所有车控前均弹窗确认", isOn: $model.confirmAllActions)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Text("开启后每次操作都会弹窗确认；关闭时按上方设置的「长按 / 点按」方式直接执行。")
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                HomeQuickActionsSettingsView()
                            } label: {
                                StudioNavRow(
                                    icon: "app.badge",
                                    iconBg: theme.statusWarn,
                                    title: "长按 App 图标操作",
                                    subtitle: "配置桌面长按快捷车控菜单",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                DiagnosticView()
                            } label: {
                                StudioNavRow(
                                    icon: "exclamationmark.bubble",
                                    iconBg: theme.accent,
                                    title: "问题反馈",
                                    subtitle: "遇到问题时查看和导出记录",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            #if BLUETOOTH_KEYS_ENABLED
                            // 日常只保留一个钥匙入口，由页面按本机状态引导领取或连接。
                            NavigationLink {
                                SelfKeyView()
                            } label: {
                                StudioNavRow(
                                    icon: "key.horizontal.fill",
                                    iconBg: theme.statusReady,
                                    title: "数字钥匙",
                                    subtitle: "连接车辆 · 配对与连接状态",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)
                            #endif

                            NavigationLink {
                                AppUpdateView()
                            } label: {
                                StudioNavRow(
                                    icon: "arrow.down.app.fill",
                                    iconBg: theme.statusReady,
                                    title: "检查更新",
                                    subtitle: "查看版本与安装包校验",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            NavigationLink {
                                HomeTopLayoutSettingsView()
                            } label: {
                                StudioNavRow(
                                    icon: "rectangle.3.group",
                                    iconBg: Color(red: 0.35, green: 0.56, blue: 0.98),
                                    title: "首页顶部自定义",
                                    subtitle: "上下位置 · 车况栏位标题与绑定字段",
                                    theme: theme
                                )
                            }

                            Divider().overlay(theme.divider).padding(.leading, 58)

                            Button {
                                openQQGroup()
                            } label: {
                                StudioNavRow(
                                    icon: "bubble.left.and.bubble.right.fill",
                                    iconBg: Color(red: 0.14, green: 0.65, blue: 0.96),
                                    title: "加入交流群",
                                    subtitle: "QQ 群 1083468881 · 车友反馈与交流",
                                    theme: theme
                                )
                            }
                        }
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))
                        .shadow(color: theme.cardShadow, radius: 10, y: 4)

                        Text("支持与交流")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(theme.secondaryText).padding(.horizontal, 4)
                        VStack(spacing: 0) {
                            NavigationLink { VehicleReportsView() } label: {
                                StudioNavRow(icon: "car.side", iconBg: theme.accent, title: "蓝牙钥匙实测库", subtitle: "查看车型、年款和配置，分享你的实测", theme: theme)
                            }
                            Divider().overlay(theme.divider).padding(.leading, 58)
                            NavigationLink { AuthorSponsorView() } label: {
                                StudioNavRow(icon: "cup.and.saucer.fill", iconBg: theme.accent, title: "打赏我", subtitle: "App 完全免费，支持完全自愿", theme: theme)
                            }
                            Divider().overlay(theme.divider).padding(.leading, 58)
                            FollowAuthorButton().padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))

                        // Logout Card
                        Button {
                            model.logout()
                        } label: {
                            Text(model.isDemo ? "退出演示" : "退出登录")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.borderGradient, lineWidth: 1))
                                .shadow(color: theme.cardShadow, radius: 8, y: 3)
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
            .alert("修改昵称", isPresented: $editingNickname) {
                TextField("输入车主昵称", text: $nicknameDraft)
                Button("保存") {
                    ownerNickname = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("留空将默认显示当前车辆名称。")
            }
            .alert("已复制 QQ 群号", isPresented: $qqGroupCopiedAlert) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("未检测到手机 QQ，已为你复制群号 1083468881，可打开 QQ 搜索加入。")
            }
        }
    }

    private func openQQGroup() {
        let groupNumber = "1083468881"
        let urlString = "mqqapi://card/show_pslcard?src_type=internal&version=1&uin=\(groupNumber)&card_type=group&source=qrcode"
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url) { opened in
            if !opened {
                UIPasteboard.general.string = groupNumber
                Task { @MainActor in
                    qqGroupCopiedAlert = true
                }
            }
        }
    }
}

private struct BluetoothSymbolShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        // Center spine
        p.move(to: CGPoint(x: w * 0.50, y: 0))
        p.addLine(to: CGPoint(x: w * 0.50, y: h))
        // Upper loop
        p.move(to: CGPoint(x: w * 0.50, y: 0))
        p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.27))
        p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.72))
        // Lower loop
        p.move(to: CGPoint(x: w * 0.50, y: h))
        p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.73))
        p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.28))
        return p
    }
}

private struct StudioFeatureTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let theme: StudioTheme
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(tint.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.body.weight(.medium))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.borderGradient, lineWidth: 1))
            .shadow(color: theme.cardShadow, radius: 8, y: 3)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

struct StudioNavRow: View {
    let icon: String
    let iconBg: Color
    let title: String
    let subtitle: String
    let theme: StudioTheme

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(iconBg.opacity(0.15))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconBg)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.primaryText)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.tertiaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

// MARK: - Telemetry Pill Bar

struct TelemetryPillBar: View {
    let car: Vehicle
    let snapshot: VehicleSnapshot
    let theme: StudioTheme
    var slots: [TelemetrySlotConfig] = HomeTopLayoutConfig.defaultSlots

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                if idx > 0 {
                    divider
                }
                let resolved = TelemetryFieldResolver.resolve(
                    slot: slot,
                    car: car,
                    snapshot: snapshot,
                    theme: theme
                )
                slotColumn(resolved)
            }
        }
        .padding(.vertical, 10)
        .background(theme.pillSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: theme.cardShadow, radius: 8, y: 3)
    }

    @ViewBuilder
    private func slotColumn(_ resolved: ResolvedTelemetrySlot) -> some View {
        VStack(spacing: 4) {
            if let dotColor = resolved.statusDotColor {
                HStack(spacing: 4) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                    Text(resolved.value)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(resolved.valueColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
            } else {
                Text(resolved.value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(resolved.valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }

            if let pct = resolved.progressPercent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.divider)
                        Capsule()
                            .fill(pct > 20 ? theme.statusReady : theme.statusWarn)
                            .frame(width: max(0, geo.size.width * min(1, max(0, pct / 100))))
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 12)
            }

            Text(resolved.bottomLabel)
                .font(.system(size: 10))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(resolved.accessibilityLabel)
        .accessibilityValue(resolved.accessibilityValue)
    }

    private var divider: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(width: 1, height: 24)
    }
}

// MARK: - Studio 3D Car Stage

private struct StudioCarStage: View {
    let theme: StudioTheme
    let isFlashing: Bool
    let isEngineRunning: Bool
    let updatedAt: String

    var body: some View {
        VStack(spacing: 4) {
            Image(theme.carImageName)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 225)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.10),
                            .init(color: .black, location: 0.90),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .brightness(isFlashing ? 0.08 : 0)
                .shadow(
                    color: isEngineRunning ? theme.statusReady.opacity(0.22) : .clear,
                    radius: 24,
                    y: 8
                )

            Text("更新于 \(updatedAt)")
                .font(.system(size: 10))
                .foregroundStyle(theme.tertiaryText)
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - Dock Controls

private struct HybridElectricStrip: View {
    let snapshot: VehicleSnapshot
    let theme: StudioTheme

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accent)
                Text("电池 \(snapshot.batteryPercent)%")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)
            }

            let pct = Double(snapshot.batteryPercent) ?? 0
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.divider)
                    Capsule()
                        .fill(theme.accent)
                        .frame(width: max(0, geo.size.width * min(1, max(0, pct / 100))))
                }
            }
            .frame(height: 3.5)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("纯电")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.secondaryText)
                Text(snapshot.electricRangeKm)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)
                Text("km")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.pillSurface, in: Capsule())
        .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
    }
}

private struct DockHeroStartButton: View {
    let title: String
    var icon: String = "power"
    let theme: StudioTheme
    let isRunning: Bool
    let isLoading: Bool
    let disabled: Bool
    let requiresHold: Bool
    let action: () -> Void

    @State private var holdProgress: CGFloat = 0
    @State private var isPressing = false
    @State private var pulse = false
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // Breathing studio halo
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                (isRunning ? theme.statusReady : theme.accent).opacity(isPressing ? 0.30 : (isRunning ? 0.22 : 0.11)),
                                .clear
                            ],
                            center: .center,
                            startRadius: 24,
                            endRadius: 48
                        )
                    )
                    .frame(width: 92, height: 92)
                    .scaleEffect(isRunning && pulse ? 1.08 : 1.0)
                    .animation(isRunning ? .easeInOut(duration: 1.8).repeatForever(autoreverses: true) : .default, value: pulse)

                // Machined metallic outer bevel ring
                Circle()
                    .fill(theme.tileSurface)
                    .frame(width: 72, height: 72)
                    .overlay(
                        Circle().stroke(
                            isRunning
                                ? AnyShapeStyle(theme.statusReady.opacity(0.75))
                                : AnyShapeStyle(
                                    LinearGradient(
                                        colors: theme.isDark
                                            ? [Color.white.opacity(0.32), Color.white.opacity(0.06)]
                                            : [Color.black.opacity(0.14), Color.black.opacity(0.04)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                ),
                            lineWidth: 1.6
                        )
                    )
                    .shadow(color: theme.cardShadow, radius: 8, y: 4)

                if holdProgress > 0 {
                    Circle()
                        .trim(from: 0, to: holdProgress)
                        .stroke(isRunning ? theme.statusWarn : theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 72, height: 72)
                        .rotationEffect(.degrees(-90))
                }

                if isLoading {
                    ProgressView().tint(theme.primaryText)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 25, weight: .light))
                        .foregroundStyle(isRunning ? theme.statusReady : theme.primaryText)
                }
            }
            .scaleEffect(isPressing ? 0.93 : 1.0)
            .contentShape(Circle())
            .onAppear { pulse = true }
            .onTapGesture {
                guard !disabled, !requiresHold else { return }
                action()
            }
            .onLongPressGesture(minimumDuration: requiresHold ? 0.45 : 0.01, maximumDistance: 28, pressing: { pressing in
                guard !disabled, requiresHold else {
                    isPressing = pressing
                    return
                }
                isPressing = pressing
                if pressing {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    startHold()
                } else {
                    cancelHold()
                }
            }, perform: {
                guard !disabled, requiresHold else { return }
                cancelHold()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                action()
            })

            VStack(spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isRunning ? theme.statusReady : theme.primaryText)
                if requiresHold {
                    Text("长按触发")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.tertiaryText)
                }
            }
        }
        .opacity(disabled && !isLoading ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: isPressing)
    }

    private func startHold() {
        timer?.invalidate()
        holdProgress = 0
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { t in
            let p = min(1.0, Date().timeIntervalSince(start) / 0.45)
            holdProgress = p
            if p >= 1.0 { t.invalidate() }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
    }
}

private struct DockCircleButton: View {
    let title: String
    let icon: String
    let size: CGFloat
    let theme: StudioTheme
    let isActive: Bool
    let isLoading: Bool
    let disabled: Bool
    var requiresHold: Bool = false
    let action: () -> Void

    @State private var holdProgress: CGFloat = 0
    @State private var isPressing = false
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(theme.tileSurface)
                    .frame(width: size, height: size)
                    .overlay(
                        Circle().stroke(
                            isActive ? AnyShapeStyle(theme.statusWarn.opacity(0.6)) : AnyShapeStyle(theme.borderGradient),
                            lineWidth: 1
                        )
                    )
                    .shadow(color: theme.cardShadow, radius: 4, y: 2)

                if holdProgress > 0 {
                    Circle()
                        .trim(from: 0, to: holdProgress)
                        .stroke(theme.statusWarn, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .frame(width: size, height: size)
                        .rotationEffect(.degrees(-90))
                }

                if isLoading {
                    ProgressView().controlSize(.small).tint(theme.primaryText)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(isActive ? theme.statusWarn : theme.primaryText)
                }
            }
            .scaleEffect(isPressing ? 0.93 : 1.0)
            .contentShape(Circle())
            .onTapGesture {
                guard !disabled, !requiresHold else { return }
                action()
            }
            .onLongPressGesture(minimumDuration: requiresHold ? 0.45 : 0.01, maximumDistance: 24, pressing: { pressing in
                guard !disabled, requiresHold else {
                    isPressing = pressing
                    return
                }
                isPressing = pressing
                if pressing { startHold() } else { cancelHold() }
            }, perform: {
                guard !disabled, requiresHold else { return }
                cancelHold()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                action()
            })

            Text(requiresHold ? "\(title)(长按)" : title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(theme.secondaryText)
        }
        .opacity(disabled && !isLoading ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: isPressing)
    }

    private func startHold() {
        timer?.invalidate()
        holdProgress = 0
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { t in
            let p = min(1.0, Date().timeIntervalSince(start) / 0.45)
            holdProgress = p
            if p >= 1.0 { t.invalidate() }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
    }
}

private struct DockGridButton: View {
    let title: String
    let icon: String
    let theme: StudioTheme
    let isActive: Bool
    let isLoading: Bool
    let disabled: Bool
    var requiresHold: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isPressing = false
    @State private var holdProgress: CGFloat = 0
    @State private var spin = false
    @State private var timer: Timer?

    var body: some View {
        ZStack(alignment: .leading) {
            if holdProgress > 0 {
                GeometryReader { geo in
                    theme.accent.opacity(0.22)
                        .frame(width: geo.size.width * holdProgress)
                }
            }

            VStack(spacing: 6) {
                if isLoading {
                    ProgressView().controlSize(.small).tint(theme.accent).frame(height: 18)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isActive ? theme.accent : theme.primaryText.opacity(0.9))
                        .frame(height: 18)
                        .rotationEffect(.degrees(isSpinning && spin ? 360 : 0))
                        .animation(isSpinning ? .linear(duration: 2.2).repeatForever(autoreverses: false) : .default, value: spin)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isActive ? theme.accent : theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
        }
        .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isActive ? AnyShapeStyle(theme.accent.opacity(0.45)) : AnyShapeStyle(theme.borderGradient), lineWidth: 1)
        )
        .scaleEffect(isPressing ? 0.96 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .opacity(disabled && !isLoading ? 0.45 : 1)
        .onAppear { spin = true }
        .onTapGesture {
            guard !disabled, !requiresHold else { return }
            action()
        }
        .onLongPressGesture(minimumDuration: requiresHold ? 0.45 : 0.01, maximumDistance: 24, pressing: { pressing in
            guard !disabled, requiresHold else {
                isPressing = pressing
                return
            }
            isPressing = pressing
            if pressing {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                startHold()
            } else {
                cancelHold()
            }
        }, perform: {
            guard !disabled, requiresHold else { return }
            cancelHold()
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            action()
        })
        .animation(.easeOut(duration: 0.15), value: isPressing)
    }

    private func startHold() {
        timer?.invalidate()
        holdProgress = 0
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { t in
            let p = min(1.0, Date().timeIntervalSince(start) / 0.45)
            holdProgress = p
            if p >= 1.0 { t.invalidate() }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
    }
}

private struct FloatingToast: View {
    let banner: CommandBannerState
    let theme: StudioTheme
    let onQuery: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            switch banner {
            case .idle:
                EmptyView()
            case .working(let text):
                ProgressView().controlSize(.small).tint(theme.accent)
                Text(text).font(.caption.weight(.medium))
            case .success(let text):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.statusReady)
                Text(text).font(.caption.weight(.medium))
            case .failure(let text):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                Text(text).font(.caption.weight(.medium)).lineLimit(2)
            case .pending(_, let text):
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(theme.statusWarn)
                Text(text).font(.caption).lineLimit(2)
                Button("查询", action: onQuery)
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
                Button("忽略", action: onDismiss)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .foregroundStyle(theme.primaryText)
        .background(theme.dockSurface.opacity(0.96), in: Capsule())
        .overlay(Capsule().stroke(theme.borderGradient, lineWidth: 1))
        .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.12), radius: 12, y: 5)
    }
}

// MARK: - Sheets

private struct ClimateSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var thermalColor: Color {
        let t = Double(model.airTemperature - 16) / 14.0
        if t < 0.4 { return Color(red: 0.35, green: 0.78, blue: 1.0) }
        if t > 0.65 { return Color(red: 0.98, green: 0.56, blue: 0.24) }
        return Color(red: 0.28, green: 0.84, blue: 0.65)
    }

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            ZStack {
                theme.background.ignoresSafeArea()

                RadialGradient(
                    colors: [thermalColor.opacity(0.18), .clear],
                    center: .top,
                    startRadius: 10,
                    endRadius: 240
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.3), value: model.airTemperature)

                VStack(spacing: 20) {
                    // Temperature Readout + Stepper
                    VStack(spacing: 14) {
                        HStack(spacing: 28) {
                            Button {
                                if model.airTemperature > 16 {
                                    model.airTemperature -= 1
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            } label: {
                                Image(systemName: "minus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                    .frame(width: 44, height: 44)
                                    .background(theme.tileSurface, in: Circle())
                                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                            }
                            .disabled(model.airTemperature <= 16)

                            Text("\(model.airTemperature)°C")
                                .font(.system(size: 52, weight: .light, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(thermalColor)
                                .frame(minWidth: 120)

                            Button {
                                if model.airTemperature < 30 {
                                    model.airTemperature += 1
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(theme.primaryText)
                                    .frame(width: 44, height: 44)
                                    .background(theme.tileSurface, in: Circle())
                                    .overlay(Circle().stroke(theme.borderGradient, lineWidth: 1))
                            }
                            .disabled(model.airTemperature >= 30)
                        }

                        // Quick Thermal Presets
                        HStack(spacing: 8) {
                            presetPill("18° 极速制冷", temp: 18, theme: theme)
                            presetPill("24° 舒适", temp: 24, theme: theme)
                            presetPill("28° 暖风", temp: 28, theme: theme)
                        }
                    }
                    .padding(18)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.borderGradient, lineWidth: 1))

                    // Duration Selector
                    VStack(alignment: .leading, spacing: 10) {
                        Text("运行时长")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                        HStack(spacing: 8) {
                            ForEach([5, 10, 15, 30], id: \.self) { mins in
                                Button {
                                    model.airMinutes = mins
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Text("\(mins) 分")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(model.airMinutes == mins ? thermalColor.opacity(0.2) : theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(model.airMinutes == mins ? AnyShapeStyle(thermalColor.opacity(0.6)) : AnyShapeStyle(theme.borderGradient), lineWidth: 1)
                                        )
                                        .foregroundStyle(model.airMinutes == mins ? thermalColor : theme.primaryText)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.borderGradient, lineWidth: 1))

                    // Action Buttons
                    HStack(spacing: 12) {
                        Button {
                            dismiss()
                            Task { await model.perform(.airOff) }
                        } label: {
                            Text("关闭空调")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.borderGradient, lineWidth: 1))
                                .foregroundStyle(.red)
                        }

                        Button {
                            dismiss()
                            Task { await model.perform(.airOn, airTemp: model.airTemperature, airMinutes: model.airMinutes) }
                        } label: {
                            Text("开启空调")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(thermalColor, in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)
                        }
                    }

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle("空调控制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
        }
    }

    private func presetPill(_ title: String, temp: Int, theme: StudioTheme) -> some View {
        let active = model.airTemperature == temp
        return Button {
            model.airTemperature = temp
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? thermalColor.opacity(0.18) : theme.tileSurface, in: Capsule())
                .overlay(Capsule().stroke(active ? AnyShapeStyle(thermalColor.opacity(0.6)) : AnyShapeStyle(theme.borderGradient), lineWidth: 1))
                .foregroundStyle(active ? thermalColor : theme.secondaryText)
        }
    }
}

private struct LocationSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var loading = true

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在获取车辆位置…")
                } else if let coordinate {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                    ))) {
                        Marker(model.selected?.name ?? "爱车", systemImage: "car.fill", coordinate: coordinate)
                            .tint(theme.accent)
                    }
                    .ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView(
                        "暂无位置信息",
                        systemImage: "location.slash",
                        description: Text(model.locationError ?? "请确认车辆已开启定位上报。")
                    )
                }
            }
            .navigationTitle("车辆位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
            .task {
                coordinate = await model.fetchLocation()
                loading = false
            }
        }
    }
}

#if BLUETOOTH_KEYS_ENABLED
/// Read-only status. Remote controls keep their existing execution path.
private struct HomeKeyConnectionNotice: View {
    let vin: String
    let theme: StudioTheme
    let openKey: () -> Void
    @ObservedObject private var channel = SelfKeyChannel.shared

    var body: some View {
        if channel.vehicleVIN == vin && (channel.running || channel.daemonRunning) {
            Button(action: openKey) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: channel.isConnectionVerified
                          ? "key.radiowaves.forward.fill" : "antenna.radiowaves.left.and.right")
                        .foregroundStyle(channel.isConnectionVerified ? theme.statusReady : theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(channel.userStatusTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primaryText)
                        Text("近场钥匙连接 · 远程按钮仍使用网络")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
                .padding(10)
                .background(theme.tileSurface, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看数字钥匙连接进度")
        }
    }
}
#endif
