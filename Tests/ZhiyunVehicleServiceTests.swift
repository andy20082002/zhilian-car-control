import Foundation
import XCTest
import CheryVehicleSDK
@testable import CheryCore

private let zVIN = "LVTDEMA1234567890"
private final class ZMemory: ZhiyunCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: ZhiyunSession? = .init(deviceID: "stable-device", globalID: "z-session")
    private var ticket: CommandTicket?
    var failMarker = false
    var failAccepted = false
    func loadSession() throws -> ZhiyunSession? { lock.withLock { session } }
    func saveSession(_ value: ZhiyunSession) throws { lock.withLock { session = value } }
    func loadTicket() throws -> CommandTicket? { lock.withLock { ticket } }
    func saveTicket(_ value: CommandTicket) throws {
        try lock.withLock {
            if (!value.accepted && failMarker) || (value.accepted && failAccepted) { throw CredentialStoreError.unavailable }
            ticket = value
        }
    }
    func clearTicket() throws { lock.withLock { ticket = nil } }
}
private actor ZWire: HTTPTransport {
    let store: ZMemory
    var services: [String] = []
    var controls: [JSON] = []
    var markerBeforeSend = false
    var lost = false
    var receiptResult = "0"
    var sequence = "server-seq"
    var expired = false
    var reject = false
    var challenge = false
    var airType = "1"
    var sunroofType = "1"
    var roofAllowed = false
    func allowRoof() { roofAllowed = true }
    var trunkAllowed = false
    func configureExtras(sunroofType: String = "1", trunkAllowed: Bool = false) { self.sunroofType = sunroofType; self.trunkAllowed = trunkAllowed }
    init(_ store: ZMemory) { self.store = store }
    func configure(lost: Bool = false, result: String = "0", sequence: String = "server-seq", expired: Bool = false, reject: Bool = false, challenge: Bool = false, airType: String = "1") {
        self.lost = lost; receiptResult = result; self.sequence = sequence; self.expired = expired; self.reject = reject; self.challenge = challenge; self.airType = airType
    }
    func calls() -> [String] { services }
    func countControls() -> Int { controls.count }
    func markerWasSaved() -> Bool { markerBeforeSend }
    func lastControl() -> JSON? { controls.last }
    func request(method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval) async throws -> HTTPResponse {
        let json = try JSON.parse(body ?? "{}"), service = json["serviceType"].text
        services.append(service)
        var response: JSON = .object(["resultCode": .string("0200")])
        switch service {
        case "900":
            response = expired ? .object(["resultCode": .string("0406"), "resultMsg": .string("会话被替换")]) : .object(["resultCode": .string("0200"), "data": .object(["vehicleList": .array([.object(["vin": .string(zVIN), "vehicleName": .string("智云测试车"), "airType": .string(airType), "sunroofType": .string(sunroofType)])])])])
        case "972":
            let leaf: JSON = .object(["id": .number(20502), "state": .number(trunkAllowed ? 1 : 0)])
            let node: JSON = .object(["id": .number(205), "state": .number(1), "children": .array([leaf])])
            let parent: JSON = .object(["id": .number(2), "state": .number(1), "children": .array([node, .object(["id": .number(209), "state": .number(roofAllowed ? 1 : 0)])])])
            response = .object(["resultCode": .string("0200"), "data": .object(["authoriy": .object(["children": .array([parent])])])])
        case "105":
            response = challenge ? .object(["resultCode": .string("0843"), "resultMsg": .string("需要设备验证")]) : .object(["resultCode": .string("0200"), "globalId": .string("new-z-session")])
        case "970":
            controls.append(json["data"])
            let marker = try store.loadTicket()
            markerBeforeSend = marker?.platform == 2 && marker?.seq == "" && marker?.accepted == false
            if lost { throw CheryError.transport }
            response = reject ? .object(["resultCode": .string("0838"), "resultMsg": .string("无操作权限")]) : .object(["resultCode": .string("0200"), "data": .object(["result": .string("1"), "seq": .string("server-seq")])])
        case "911":
            response = .object(["resultCode": .string("0200"), "data": .object(["vin": .string(zVIN), "seq": .string(sequence), "result": .string(receiptResult), "msg": .string("合成回执"), "lat": .string("31.2"), "lon": .string("121.5")])])
        default: break
        }
        return HTTPResponse(status: 200, body: try response.compact())
    }
}
final class ZhiyunVehicleServiceTests: XCTestCase {
    func testZhiyunPositionReadsRawTelemetryWithoutControls() async throws {
        let store = ZMemory(), http = ZWire(ZMemory())
        let service = try ZhiyunVehicleService(store: store, transport: http)
        _ = try await service.restore()
        let location = try await service.location(vin: zVIN)
        XCTAssertEqual(location.latitude, 31.2)
        XCTAssertEqual(location.longitude, 121.5)
        XCTAssertNil(try store.loadTicket())
    }

    func testConfiguredRoofPassesActualTypeAndRestoresOriginalReceipt() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        await wire.allowRoof()
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await service.restore()
        let ticket = try await service.submitConfigured(.init(title: "天窗通风", action: "zhiyun:sunroofVent"), vin: zVIN)
        XCTAssertEqual(ticket.action, "zhiyun:sunroofVent")
        let sent = await wire.lastControl()
        XCTAssertEqual(sent?["instruction"], .string("1109"))
        XCTAssertEqual(sent?["paras"]["3026"], .number(1))
        XCTAssertEqual(sent?["paras"]["3017"], .number(2))
        let restored = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await restored.restore()
        let result = try await restored.result(wait: false)
        XCTAssertEqual(result.status, "success")
        let count = await wire.countControls(); XCTAssertEqual(count, 1)
    }
    func testConfiguredTrunkRequiresExplicitPermissionBeforeMarkerOrControl() async throws {
        for allowed in [false, true] {
            let store = ZMemory(), wire: ZWire; wire = ZWire(store)
            await wire.configureExtras(trunkAllowed: allowed)
            let service = try ZhiyunVehicleService(store: store, transport: wire)
            _ = try await service.restore()
            do { _ = try await service.submitConfigured(.init(title: "后备箱解锁", action: "zhiyun:trunkUnlock"), vin: zVIN); XCTAssertTrue(allowed) }
            catch { XCTAssertFalse(allowed) }
            let count = await wire.countControls(); XCTAssertEqual(count, allowed ? 1 : 0)
            XCTAssertEqual(try store.loadTicket() != nil, allowed)
        }
    }
    func testMissingRoofTypeDoesNotSendOrPersistMarker() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        await wire.configureExtras(sunroofType: "")
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await service.restore()
        do { _ = try await service.submitConfigured(.init(title: "天窗", action: "zhiyun:sunroofOpen"), vin: zVIN); XCTFail() } catch {}
        XCTAssertNil(try store.loadTicket())
        let count = await wire.countControls(); XCTAssertEqual(count, 0)
    }
    func testAcceptedJournalWrongSequenceSpecialReceiptAndFinalResult() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        let restored = try await service.restore(); XCTAssertTrue(restored)
        let cars = try await service.vehicles(); XCTAssertTrue(cars[0].isZhiyun)
        XCTAssertEqual(cars[0].controlID, "zhiyun:" + zVIN)
        let ticket = try await service.submit(.windowOpen, vin: zVIN)
        let saved = await wire.markerWasSaved(); XCTAssertTrue(saved)
        XCTAssertEqual(try store.loadTicket(), ticket)
        await wire.configure(result: "0", sequence: "old-seq")
        let mismatch = try await service.result(wait: false); XCTAssertEqual(mismatch.status, "pending")
        await wire.configure(result: "5")
        let special = try await service.result(wait: false); XCTAssertEqual(special.status, "pending")
        XCTAssertEqual(try store.loadTicket(), ticket)
        do { _ = try await service.submit(.lock, vin: zVIN); XCTFail() } catch CheryError.busy {}
        await wire.configure()
        let result = try await service.result(wait: false); XCTAssertEqual(result.status, "success")
        XCTAssertNil(try store.loadTicket())
        let count = await wire.countControls(); XCTAssertEqual(count, 1)
    }
    func testLostSubmissionSurvivesRestartAndNeverReplays() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        await wire.configure(lost: true)
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await service.restore()
        do { _ = try await service.submit(.lock, vin: zVIN); XCTFail() } catch ZhiyunError.uncertain {}
        XCTAssertEqual(try store.loadTicket()?.seq, "")
        let restarted = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await restarted.restore()
        do { _ = try await restarted.submit(.unlock, vin: zVIN); XCTFail() } catch CheryError.busy {}
        do { _ = try await restarted.result(wait: false); XCTFail() } catch is PendingReceiptUnavailable {}
        let count = await wire.countControls(); XCTAssertEqual(count, 1)
        try await restarted.dismissPendingCommand(expectedSequence: "")
        XCTAssertNil(try store.loadTicket())
    }
    func testStorageFailureStopsSubmissionAndAcceptedWriteFailureKeepsSequenceInMemory() async throws {
        for acceptedFailure in [false, true] {
            let store = ZMemory(), wire: ZWire; wire = ZWire(store)
            store.failMarker = !acceptedFailure; store.failAccepted = acceptedFailure
            let service = try ZhiyunVehicleService(store: store, transport: wire)
            _ = try await service.restore()
            do { _ = try await service.submit(.lock, vin: zVIN); XCTFail() } catch is CredentialStoreError {}
            let count = await wire.countControls(); XCTAssertEqual(count, acceptedFailure ? 1 : 0)
            if acceptedFailure {
                let pending = await service.pendingCommand(); XCTAssertEqual(pending?.seq, "server-seq")
                XCTAssertEqual(try store.loadTicket()?.seq, "")
            }
        }
    }
    func testDeviceChallengeRequiresSeparateVerificationAndNewLoginCode() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await service.sendSMSCode(phone: "10000000000")
        await wire.configure(challenge: true)
        do { try await service.loginSMS(phone: "10000000000", code: "123456"); XCTFail() }
        catch ZhiyunError.service(let code, _) { XCTAssertEqual(code, "0843") }
        try await service.sendDeviceCode(phone: "10000000000")
        try await service.verifyDevice(phone: "10000000000", code: "654321")
        await wire.configure()
        _ = try await service.sendSMSCode(phone: "10000000000")
        try await service.loginSMS(phone: "10000000000", code: "112233")
        XCTAssertEqual(try store.loadSession()?.deviceID, "stable-device")
        XCTAssertEqual(try store.loadSession()?.globalID, "new-z-session")
        let calls = await wire.calls(); XCTAssertEqual(calls, ["920", "921", "105", "107", "108", "920", "921", "105"])
    }
    func testExpiredSessionKeepsTicketAndStableDeviceIdentity() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await service.restore()
        let ticket = try await service.submit(.lock, vin: zVIN)
        await wire.configure(expired: true)
        do { _ = try await service.vehicles(); XCTFail() } catch is SessionExpiredError {}
        XCTAssertEqual(try store.loadSession()?.globalID, "")
        XCTAssertEqual(try store.loadSession()?.deviceID, "stable-device")
        XCTAssertEqual(try store.loadTicket(), ticket)
    }
    func testRejectClearsMarkerAndUnknownClimateTypeSendsNoControl() async throws {
        let store = ZMemory(), wire: ZWire; wire = ZWire(store)
        let service = try ZhiyunVehicleService(store: store, transport: wire)
        _ = try await service.restore()
        await wire.configure(reject: true)
        do { _ = try await service.submit(.lock, vin: zVIN); XCTFail() } catch ZhiyunError.service {}
        XCTAssertNil(try store.loadTicket())
        await wire.configure(airType: "")
        do { _ = try await service.submit(.airOn, vin: zVIN); XCTFail() } catch is VehicleShortcutError {}
        XCTAssertNil(try store.loadTicket())
        let count = await wire.countControls(); XCTAssertEqual(count, 1)
    }
    func testVehicleIdentifiersCannotCrossProviders() throws {
        let chery = try Vehicle(vin: zVIN, name: "同一辆车", platform: "0")
        let zhiyun = try Vehicle(vin: zVIN, name: "同一辆车", platform: "zhiyun")
        XCTAssertThrowsError(try VehicleShortcutPolicy.vehicle(id: chery.controlID, from: [zhiyun]))
        XCTAssertThrowsError(try VehicleShortcutPolicy.vehicle(id: zhiyun.controlID, from: [chery]))
        XCTAssertEqual(try VehicleShortcutPolicy.vehicle(id: zhiyun.controlID, from: [zhiyun]), zhiyun)
    }
    func testZhiyunCredentialsAreRedacted() throws {
        let result = try XCTUnwrap(DiagnosticRedactor.clean(["globalId": "session-secret", "validateCode": "123456", "deviceId": "device-secret"]) as? [String: Any])
        for key in ["globalId", "validateCode", "deviceId"] { XCTAssertEqual(result[key] as? String, "[REDACTED]") }
    }
    func testZhiyunTelemetryDoesNotConfuseReceiptOrServerTimeWithVehicleState() throws {
        let state: JSON = .object([
            "doorLock": .string("0"), "engineState": .string("0"), "airState": .number(0),
            "oilSurplus": .string("35"), "mileageSurplus": .string("282"), "odometer": .string("22139"),
            "result": .string("0"), "time": .string("2026-11-29 15:02:34"),
            "systemDatetime": .string("2026-11-29 15:28:30")])
        let snapshot = VehicleSnapshot(zhiyun: state)
        XCTAssertEqual(snapshot.isLocked, true); XCTAssertEqual(snapshot.isEngineRunning, false)
        XCTAssertEqual(snapshot.isAirOn, false); XCTAssertNil(snapshot.windowState)
        XCTAssertEqual(snapshot.rangeKm, "282"); XCTAssertEqual(snapshot.fuelPercent, "35")
        XCTAssertEqual(snapshot.odometerKm, "22139")
        XCTAssertEqual(snapshot.updatedAt, "2026-11-29 15:02:34")
        let missing = VehicleSnapshot(zhiyun: .object(["result": .string("0"), "engineState": .string("ffff"), "oilSurplus": .number(-1)]))
        XCTAssertNil(missing.isEngineRunning); XCTAssertNil(missing.isLocked); XCTAssertNil(missing.isAirOn)
        XCTAssertEqual(missing.fuelPercent, "—"); XCTAssertEqual(missing.updatedAt, "未知")
        let running = VehicleSnapshot(zhiyun: .object(["engineState": .string("1"), "airState": .number(1)]))
        XCTAssertEqual(running.isEngineRunning, true); XCTAssertEqual(running.isAirOn, true)
    }

    func testSDK08EnergyAndProtocolSpecificPowertrain() throws {
        let raw: JSON = .object(["electricitySurplus": .string("0"), "electricitymileage": .number(52.5), "oilSurplus": .number(101)])
        for state in [VehicleSnapshot(from: raw), VehicleSnapshot(zhiyun: raw)] {
            XCTAssertEqual(state.batteryPercent, "0")
            XCTAssertEqual(state.electricRangeKm, "52.5")
            XCTAssertTrue(state.hasElectricEnergy)
        }
        XCTAssertEqual(VehicleSnapshot(zhiyun: raw).fuelPercent, "—")
        let invalid: JSON = .object(["electricitySurplus": .string("ffff"), "electricitymileage": .number(-1)])
        XCTAssertFalse(VehicleSnapshot(from: invalid).hasElectricEnergy)
        XCTAssertFalse(VehicleSnapshot(zhiyun: invalid).hasElectricEnergy)
        let vehicle: JSON = .object(["vin": .string(zVIN), "platform": .string("1"), "powerType": .string("2"), "engineType": .string("3")])
        XCTAssertEqual(try Vehicle(vehicle).powertrain, "hybrid")
        XCTAssertEqual(try VehicleCapabilities.profile(vehicle, protocolName: "zhiyun0300")["powertrain"].text, "fuel")
    }

}
