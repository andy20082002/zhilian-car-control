#if BLUETOOTH_KEYS_ENABLED
#if canImport(UIKit)
import Foundation
import CoreBluetooth

/// A passive scan result. Names are candidates only; signal strength does not
/// establish which VIN owns a nearby peripheral.
public struct CheryDeviceScanResult: Sendable {
    public enum Failure: Sendable {
        case busy
        case authorizationDenied
        case bluetoothOff
        case unsupported
        case readinessTimeout
        case interrupted
        case cancelled
    }

    public let devices: [(name: String, rssi: Int)]
    public let failure: Failure?
    public let completedAt: Date

    public var message: String {
        switch failure {
        case .busy: return "另一项蓝牙扫描正在进行，请稍后重试。"
        case .authorizationDenied: return "未获准使用蓝牙，请到系统设置中允许本 App 访问蓝牙后重试。"
        case .bluetoothOff: return "手机蓝牙已关闭，请在系统设置中开启蓝牙后重试。"
        case .unsupported: return "当前设备不支持此蓝牙扫描。"
        case .readinessTimeout: return "等待蓝牙就绪超时。请确认系统蓝牙权限提示已处理，并保持 App 在前台后重试。"
        case .interrupted: return "蓝牙扫描被中断，请保持 App 在前台、确认蓝牙已开启后重试。"
        case .cancelled: return "本次蓝牙扫描已取消。"
        case nil: return devices.isEmpty
            ? "未扫描到车辆广播。请靠近车辆、保持 App 在前台后重试。"
            : "扫描已完成，请核对本车广播；信号强弱不能单独确认车辆归属。"
        }
    }

    init(devices: [(name: String, rssi: Int)] = [], failure: Failure? = nil) {
        self.devices = devices
        self.failure = failure
        self.completedAt = Date()
    }
}

/// 只读的信号探测。
///
/// 目的很单纯：SDK 报「未搜索到车辆 / Scanning timeout」时，无法区分是
/// 「名字没匹配上」还是「离车太远被信号过滤」。这个探测在连接前先扫几秒，
/// 把附近 CHR 设备的 RSSI 写进日志，用来客观判断手机离车多远。
///
/// 只扫描、不连接、不读写任何特征值。
final class BleProbe: NSObject, CBCentralManagerDelegate {

    private var central: CBCentralManager?
    private var found: [String: Int] = [:]
    private var completion: ((CheryDeviceScanResult) -> Void)?
    private var finished = false
    private var collecting = false
    private var scanSeconds: Double = 5
    private var readinessTimer: DispatchWorkItem?
    private var collectionTimer: DispatchWorkItem?

    func scan(seconds: Double, completion: @escaping ([(String, Int)]) -> Void) {
        scanResult(seconds: seconds) { completion($0.devices) }
    }

    /// All callers and CoreBluetooth delegate callbacks use the main queue.
    /// The readiness deadline bounds permission waits; the collection interval
    /// starts only after Bluetooth has actually become powered on.
    func scanResult(seconds: Double, readinessTimeout: Double = 15,
                    completion: @escaping (CheryDeviceScanResult) -> Void) {
        if self.completion != nil { stop(failure: .cancelled) }
        self.completion = completion
        found = [:]
        finished = false
        collecting = false
        scanSeconds = seconds.isFinite ? min(30, max(0.01, seconds)) : 5
        let wait = readinessTimeout.isFinite ? min(60, max(0.01, readinessTimeout)) : 15
        let timer = DispatchWorkItem { [weak self] in self?.stop(failure: .readinessTimeout) }
        readinessTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: timer)
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func cancel() {
        stop(failure: .cancelled)
    }

    private func stop(failure: CheryDeviceScanResult.Failure? = nil) {
        guard !finished else { return }
        finished = true
        collecting = false
        readinessTimer?.cancel(); readinessTimer = nil
        collectionTimer?.cancel(); collectionTimer = nil
        central?.stopScan()
        central?.delegate = nil
        central = nil
        let candidates: [(name: String, rssi: Int)] = found.map { (name: $0.key, rssi: $0.value) }
        let list = candidates.sorted { first, second in
            if first.rssi == second.rssi { return first.name < second.name }
            return first.rssi > second.rssi
        }
        let callback = completion
        completion = nil
        // Interrupted observations must not be mistaken for a fresh, complete
        // scan from which a new vehicle configuration can be registered.
        callback?(CheryDeviceScanResult(devices: failure == nil ? list : [], failure: failure))
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !finished, self.central === central else { return }
        switch central.state {
        case .poweredOn:
            guard !collecting else { return }
            collecting = true
            readinessTimer?.cancel(); readinessTimer = nil
            central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
            let timer = DispatchWorkItem { [weak self] in self?.stop() }
            collectionTimer = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + scanSeconds, execute: timer)
        case .unauthorized: stop(failure: .authorizationDenied)
        case .poweredOff: stop(failure: .bluetoothOff)
        case .unsupported: stop(failure: .unsupported)
        case .unknown, .resetting:
            if collecting { stop(failure: .interrupted) }
        @unknown default: stop(failure: .interrupted)
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard !finished, collecting, self.central === central else { return }
        let advertisedName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? ""
        let name = advertisedName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard name.count == 15, name.hasPrefix("CHR"),
              name.unicodeScalars.allSatisfy({ $0.isASCII }),
              name.dropFirst(3).allSatisfy({ $0.isHexDigit }) else { return }
        let value = RSSI.intValue
        guard (-127..<0).contains(value) else { return }
        // 保留每台设备见过的最强信号
        if let old = found[name], old >= value { return }
        found[name] = value
    }
}
#endif

#endif
