import UIKit
import SwiftUI

@MainActor final class HomeQuickActionCoordinator: ObservableObject {
    static let shared = HomeQuickActionCoordinator()
    @Published private(set) var pendingType: String?
    private var lastDelivery: (String, TimeInterval)?
    func receive(_ type: String) -> Bool {
        guard HomeQuickActionStore().resolve(type: type) != nil else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let previous = lastDelivery, previous.0 == type, now - previous.1 < 2 { return true }
        lastDelivery = (type, now); pendingType = type
        return true
    }
    func take() -> HomeQuickAction? {
        guard let type = pendingType else { return nil }
        pendingType = nil
        return HomeQuickActionStore().resolve(type: type)
    }
    func dismissPresentedScreens() async {
        let root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        guard let root, root.presentedViewController != nil else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            root.dismiss(animated: false) { continuation.resume() }
        }
    }
    func synchronize(model: AppModel) {
        let store = HomeQuickActionStore()
        guard store.enabled, model.loggedIn, !model.isDemo else { UIApplication.shared.shortcutItems = []; return }
        let preferred = model.selected.flatMap { $0.supportsRemoteControl ? $0 : nil } ?? model.vehicles.first(where: \.supportsRemoteControl)
        if !store.hasConfiguration, let car = preferred {
            try? store.save(HomeQuickActionStore.recommended(vehicle: car, provider: model.provider))
        }
        UIApplication.shared.shortcutItems = store.load().compactMap { entry in
            guard let action = entry.action, let provider = entry.provider else { return nil }
            let car = model.vehicles.first { $0.controlID == entry.vehicleID }
            if provider == model.provider {
                guard let car, ControlLibrary.allows("basic:" + action.rawValue, vehicle: car) else { return nil }
            }
            return UIApplicationShortcutItem(type: entry.shortcutType, localizedTitle: entry.title,
                localizedSubtitle: store.subtitle(for: entry, currentName: car?.name),
                icon: UIApplicationShortcutIcon(systemImageName: action.icon), userInfo: nil)
        }
    }
}

@MainActor final class CheryApplicationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if BLUETOOTH_KEYS_ENABLED
        // 常驻钥匙：用户上次开着的话，冷启动直接接上，不用再进页面点一次。
        if UserDefaults.standard.bool(forKey: SelfKeyChannel.daemonKey),
           let vin = UserDefaults.standard.string(forKey: "dkLastVIN"),
           vin.count >= 11 {
            // 让 UI 先起来再抢链路，避免启动阶段 CoreBluetooth 和界面初始化互相等。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                SelfKeyChannel.shared.startDaemon(expectedName: "", vin: vin)
            }
        }
        #endif
        return true
    }
    func applicationDidBecomeActive(_ application: UIApplication) {
        #if BLUETOOTH_KEYS_ENABLED
        // 回前台补一刀：挂起期间系统可能把 pending connect 清掉，
        // 不补就会出现"打开 App 也没反应"，非得手动点一次。
        SelfKeyChannel.shared.nudgeDaemon()
        #endif
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: session.configuration.name, sessionRole: session.role)
        configuration.delegateClass = HomeQuickActionSceneDelegate.self
        if let item = options.shortcutItem { _ = HomeQuickActionCoordinator.shared.receive(item.type) }
        return configuration
    }
    func application(_ application: UIApplication, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(HomeQuickActionCoordinator.shared.receive(item.type))
    }
}

@MainActor final class HomeQuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let item = options.shortcutItem { _ = HomeQuickActionCoordinator.shared.receive(item.type) }
    }
    func windowScene(_ scene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(HomeQuickActionCoordinator.shared.receive(item.type))
    }
    func sceneWillResignActive(_ scene: UIScene) { HomeQuickActionCoordinator.shared.synchronize(model: .shared) }
}
