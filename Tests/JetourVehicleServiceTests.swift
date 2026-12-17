import Foundation
import XCTest
import CommonCrypto
import CheryVehicleSDK
@testable import CheryCore

private final class JetourMemoryStore: JetourCredentialStore, @unchecked Sendable {
    var session: JSON?
    var ticket: CommandTicket?
    var codes: [String: String] = [:]
    func loadControlCode(vin: String) -> String? { codes[vin] }
    var failMarker = false
    var failAccepted = false
    init(session: JSON? = nil) { self.session = session }
    func loadSession() throws -> JSON? { session }
    func saveSession(_ value: JSON) throws { session = value }
    func loadTicket() throws -> CommandTicket? { ticket }
    func saveTicket(_ value: CommandTicket) throws {
        if value.seq.isEmpty ? failMarker : failAccepted { throw CredentialStoreError.unavailable }
        ticket = value
    }
    func clearTicket() { ticket = nil }
}

/// Synthetic crypto fixtures from the upstream SDK; never connects to a vehicle service.
private actor JetourAppTransport: HTTPTransport {
    let fixtures: JSON
    let configuration: JSON
    var requests: [String] = []
    var controls: [JSON] = []
    var model = "fixture-model"
    var permissionModel = ""
    var mode = "success"
    var failAuth = false
    init() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../sdk/chery-vehicle-sdk/apple/Tests/CheryVehicleSDKTests/stsp_vectors.json")
        fixtures = try JSON.parse(String(contentsOf: file))
        configuration = .object(["base_url": .string("https://jetour.mychery.com:86"), "app_id": .string("fixture-app"), "app_secret": .string("fixture-secret"), "public_key_base64": fixtures["public_key_base64"]])
    }
    func setMode(_ value: String) { mode = value }
    func setModel(_ value: String) { model = value }
    func setPermissionModel(_ value: String) { permissionModel = value }
    func setAuthFailure() { failAuth = true }
    func count() -> Int { requests.count }
    func paths() -> [String] { requests }
    func submitted() -> [JSON] { controls }
    private func crypt(_ data: Data, encrypt: Bool) throws -> Data {
        let hex = fixtures["aes_key_hex"].text
        let key = stride(from: 0, to: hex.count, by: 2).map { index -> UInt8 in
            let a = hex.index(hex.startIndex, offsetBy: index), b = hex.index(a, offsetBy: 2)
            return UInt8(hex[a..<b], radix: 16)!
        }
        var result = Data(count: data.count + 16), written = 0
        let capacity = result.count
        let status = result.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { bytes in
                    CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode), bytes.baseAddress, key.count, nil, input.baseAddress, data.count, output.baseAddress, capacity, &written)
                }
            }
        }
        guard status == kCCSuccess else { throw CheryError.protocolError }
        result.count = written; return result
    }
    private func accountDecrypt(_ input: Data, key: Data, iv: Data) throws -> String {
        var output = Data(count: input.count + 16), length = 0
        let capacity = output.count
        let status = output.withUnsafeMutableBytes { out in input.withUnsafeBytes { data in key.withUnsafeBytes { k in iv.withUnsafeBytes { v in
            CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), k.baseAddress, key.count, v.baseAddress, data.baseAddress, input.count, out.baseAddress, capacity, &length)
        } } } }
        guard status == kCCSuccess else { throw CheryError.protocolError }
        output.count = length; return String(decoding: output, as: UTF8.self)
    }
    private func accountOuter(_ wire: String) throws -> String {
        let bytes = try XCTUnwrap(Data(base64Encoded: wire.replacingOccurrences(of: "-", with: "+")))
        return try accountDecrypt(bytes.dropFirst(16), key: Data(base64Encoded: "vVfnp9ozfDQyonMKuqgZUWjtdV+7PtBqtMCwJqz2HKQ=")!, iv: bytes.prefix(16))
    }
    func request(method: String, url: URL, headers: [String: String], body: String?, timeout: TimeInterval) async throws -> HTTPResponse {
        requests.append(url.path)
        if url.host == "uaa-consumer.jetour.com.cn" {
            XCTAssertEqual(headers["encryptFlag"], "true")
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "encryptParam" }?.value)
            XCTAssertEqual(try accountOuter(query), "access_token=&terminal=3")
            let fields = try JSON.parse(accountOuter(try XCTUnwrap(body)))
            XCTAssertEqual(fields["terminal"], .number(3))
            if url.path.hasSuffix("/sms") { return HTTPResponse(status: 200, body: "{\"status\":200}") }
            if url.path.hasSuffix("/common/secret") {
                if mode == "bad-secret" { return HTTPResponse(status: 200, body: "{\"status\":400}") }
                return HTTPResponse(status: 200, body: "{\"status\":200,\"data\":{\"random\":\"0123456789abcdef\",\"iv\":\"abcdef0123456789\"}}")
            }
            XCTAssertTrue(url.path.hasSuffix("/mobile-code-login") || url.path.hasSuffix("/token/secret"))
            XCTAssertEqual(fields["source"], .number(2))
            let password = url.path.hasSuffix("/token/secret")
            let inner = try accountDecrypt(Data(base64Encoded: fields[password ? "password" : "verificationCode"].text)!, key: Data("0123456789abcdef".utf8), iv: Data("abcdef0123456789".utf8))
            XCTAssertEqual(inner, (password ? "synthetic-password" : "123456") + "|0123456789abcdef")
            return HTTPResponse(status: 200, body: "{\"status\":200,\"data\":{\"accessToken\":\"fixture-access\",\"externalToken\":{\"sdkToken\":\"fixture-sdk\"}}}")
        }
        XCTAssertEqual(url.host, "jetour.mychery.com")
        if failAuth { return HTTPResponse(status: 401, body: "{}") }
        let encoded: String
        if url.path.hasSuffix("sdkAuth") { encoded = fixtures["auth"].text }
        else {
            let envelope = try JSON.parse(body!)
            let request = try JSON.parse(String(decoding: crypt(Data(base64Encoded: envelope["body"].text)!, encrypt: false), as: UTF8.self))
            let payload: JSON
            switch url.path {
            case let path where path.hasSuffix("queryBindList"):
                payload = .object(["bindDtos": .array([.object(["vin": .string("LVVTEST0000000001"), "modelCode": .string(model), "vehicleName": .string("捷途测试")])]), "grantDtos": .array([])])
            case let path where path.hasSuffix("queryVehStatusEV"):
                if mode == "empty-state" || mode == "missing-state-service" { return HTTPResponse(status: 200, body: " \n") }
                payload = .object(["vin": request["vin"], "lockParameter": .bool(true), "lfbfDoor": .number(1), "rhbfDoor": .number(0), "lrbfDoor": .number(0), "rrbfDoor": .number(0), "trunkDoor": .number(2), "fuelLevel": .number(90), "drivMileage": .number(574), "mileage": .number(10882), "avgFuelConsumption": .number(12.1), "soc": .number(80), "electricEnduranceMileage": .number(200), "latitude": .number(31.2), "longitude": .number(121.5)])
            case let path where path.hasSuffix("getVehFuns"):
                if mode == "missing-state-service" { return HTTPResponse(status: 200, body: "{\"status\":\"FAILED\",\"errorCode\":\"502\",\"errorMessage\":\"Business Exceptions\",\"extMessage\":\"车辆不存在\"}") }
                payload = .object(["modelCode": .string(permissionModel), "funs": .array([])])
            case let path where path.hasSuffix("remoteControl"):
                controls.append(request)
                if mode == "lost" { throw CheryError.transport }
                if mode == "bad-code" { return HTTPResponse(status: 200, body: "{\"status\":\"FAILED\",\"errorCode\":\"508\",\"errorMessage\":\"userCode Exception\"}") }
                if mode == "rejected" { return HTTPResponse(status: 200, body: "{\"status\":\"FAILED\",\"errorCode\":\"400\",\"errorMessage\":\"synthetic refusal\"}") }
                payload = .object(["sendId": .string("fixture-sequence")])
            case let path where path.hasSuffix("/remote/result"):
                payload = .object(["vin": request["vin"], "sendId": request["sendId"], "status": .string(mode == "pending" ? "CMD_PROCESSING" : "CMD_SUCCEED")])
            default: payload = .object(["vin": request["vin"], "tasks": .array([])])
            }
            encoded = try crypt(Data(payload.compact().utf8), encrypt: true).base64EncodedString()
        }
        return HTTPResponse(status: 200, body: try JSON.object(["status": .string("SUCCEED"), "errorCode": .string("200"), "apiCode": .string("/jetour.mychery.com:86" + url.path), "body": .string(encoded)]).compact())
    }
}

final class JetourVehicleServiceTests: XCTestCase {
    private func session() -> JSON { .object(["version": .number(1), "provider": .string("jetour"), "device_id": .string("fixture-device"), "sdk_token": .string("fixture-sdk"), "access_token": .string("fixture-access")]) }
    func testAccountLoginAndRestoreKeepDeviceIdentityAndProviderIsolation() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore()
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        let device = store.session?["device_id"].text
        _ = try await service.sendSMSCode(phone: "13800000000", slideVerifyParam: .null)
        try await service.loginSMS(phone: "13800000000", code: "123456")
        XCTAssertEqual(store.session?["device_id"].text, device)
        let count = await http.count()
        let restored = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        let ready = await restored.restore(); XCTAssertTrue(ready)
        let after = await http.count(); XCTAssertEqual(count, after)
        let cars = try await restored.vehicles(), car = try XCTUnwrap(cars.first)
        XCTAssertTrue(car.isJetour); XCTAssertTrue(car.isSTSP); XCTAssertFalse(car.isNTSP)
        XCTAssertEqual(car.controlID, "jetour:LVVTEST0000000001")
        XCTAssertEqual(car.platformLabel, "捷途 STSP")
        let quick = HomeQuickAction(title: "锁车", vehicle: car, provider: .jetour, action: .lock)
        XCTAssertNoThrow(try quick.validate())
        XCTAssertTrue(VehicleDataLibrary.keys(for: car).contains("scenes"))
        XCTAssertTrue(ControlLibrary.allows("stspFeature:charge_limit", vehicle: car))
    }
    func testNormalizedTelemetryUsesJetourEnumsAndValidCoordinates() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        let state = try await service.state(vin: "LVVTEST0000000001")
        XCTAssertEqual(state.isLocked, true)
        XCTAssertEqual(state.batteryPercent, "80")
        XCTAssertEqual(state.fuelPercent, "90")
        XCTAssertEqual(state.rangeKm, "574")
        XCTAssertEqual(state.odometerKm, "10882")
        XCTAssertEqual(state.averageFuelConsumption, "12.1")
        XCTAssertEqual(state.closureReadings.first { $0.id == "frontLeftDoor" }?.state, .notClosed)
        XCTAssertEqual(state.closureReadings.first { $0.id == "frontRightDoor" }?.state, .closed)
        XCTAssertEqual(state.closureReadings.first { $0.id == "trunk" }?.state, .closed)
        XCTAssertNil(state.windowState)
        let location = try await service.location(vin: "LVVTEST0000000001")
        XCTAssertEqual(location.latitude, 31.2)
    }
    func testAcceptedTicketRestoresAndReceiptClearsWithoutReplay() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        let ticket = try await service.submit(.lock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10)
        XCTAssertEqual(ticket.seq, "fixture-sequence")
        let commands = await http.submitted()
        XCTAssertEqual(commands.count, 1); XCTAssertEqual(commands[0]["modelCode"].text, "fixture-model")
        try await service.logout(); XCTAssertNotNil(store.ticket)
        let restarted = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        try await restarted.login(phone: "13800000000", password: "synthetic-password")
        let receipt = try await restarted.result(wait: false, timeout: 1, interval: 1)
        XCTAssertEqual(receipt.status, "success"); XCTAssertNil(store.ticket)
        let final = await http.submitted(); XCTAssertEqual(final.count, 1)
    }
    func testUncertainSubmissionPersistsMarkerAndBlocksDuplicateAcrossRestart() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        await http.setMode("lost")
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await service.submit(.windowVent, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() } catch CheryError.uncertain {}
        XCTAssertEqual(store.ticket?.seq, "")
        let restarted = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await restarted.submit(.windowClose, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() } catch CheryError.busy {}
        do { _ = try await restarted.result(wait: false, timeout: 1, interval: 1); XCTFail() } catch is PendingReceiptUnavailable {}
        let sent = await http.submitted(); XCTAssertEqual(sent.count, 1)
        try await restarted.dismissPendingCommand(expectedSequence: ""); XCTAssertNil(store.ticket)
    }
    func testMissingModelAndJournalFailurePreventPhysicalSubmission() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        await http.setModel("")
        do { _ = try await service.submit(.unlock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() } catch is VehicleShortcutError {}
        await http.setModel("fixture-model"); store.failMarker = true
        do { _ = try await service.submit(.unlock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() } catch {}
        let sent = await http.submitted(); XCTAssertTrue(sent.isEmpty); XCTAssertNil(store.ticket)
    }
    func testExplicitAuthenticationFailureExpiresSessionButPreservesDeviceAndJournal() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        store.ticket = CommandTicket(vin: "LVVTEST0000000001", seq: "old-ticket", action: "jetour:lock", platform: 2)
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        await http.setAuthFailure()
        do { _ = try await service.vehicles(); XCTFail() } catch is SessionExpiredError {}
        XCTAssertEqual(store.session?["device_id"].text, "fixture-device")
        XCTAssertEqual(store.session?["sdk_token"], .null)
        XCTAssertNotNil(store.ticket)
    }
    func testAllBasicActionsAndDIYFeaturesUseTheJetourControlRoute() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        for action in VehicleAction.allCases {
            let ticket = try await service.submit(action, vin: "LVVTEST0000000001", airTemp: 25, airMinutes: 10)
            XCTAssertTrue(ticket.action.hasPrefix("jetour:"))
            try await service.dismissPendingCommand(expectedSequence: ticket.seq)
        }
        let feature = ConfiguredControl(title: "充电上限", action: "stspFeature:charge_limit", parameters: ["soc": .number(80)])
        let ticket = try await service.submitConfigured(feature, vin: "LVVTEST0000000001")
        try await service.dismissPendingCommand(expectedSequence: ticket.seq)
        let sent = await http.submitted()
        XCTAssertEqual(sent.count, VehicleAction.allCases.count + 1)
        XCTAssertTrue(sent.allSatisfy { $0["modelCode"].text == "fixture-model" })
        do {
            _ = try await service.submitConfigured(ConfiguredControl(title: "无效入口", action: "window_open"), vin: "LVVTEST0000000001")
            XCTFail("Internal SDK action must not bypass the DIY library")
        } catch CheryError.unsupported {}
    }
    func testAcceptedStorageFailureRetainsKnownReceiptInMemory() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        store.failAccepted = true
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await service.submit(.lock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() } catch is CredentialStoreError {}
        let pending = await service.pendingCommand()
        XCTAssertEqual(pending?.seq, "fixture-sequence")
        XCTAssertEqual(store.ticket?.seq, "")
        let receipt = try await service.result(wait: false, timeout: 1, interval: 1)
        XCTAssertEqual(receipt.status, "success")
        let sent = await http.submitted(); XCTAssertEqual(sent.count, 1)
    }

    func testRevokedVehicleDoesNotExpireTheWholeAccount() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await service.state(vin: "LVVTEST0000000002"); XCTFail() } catch is VehicleShortcutError {}
        let restored = await service.restore(); XCTAssertTrue(restored)
        XCTAssertEqual(store.session?["sdk_token"].text, "fixture-sdk")
    }

    func testBusinessRejectionClearsOnlyTheCommandAndKeepsLogin() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        await http.setMode("rejected")
        do { _ = try await service.submit(.lock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() }
        catch let error as STSPError { XCTAssertEqual(error.code, "400") }
        XCTAssertNil(store.ticket)
        let ready = await service.restore(); XCTAssertTrue(ready)
        XCTAssertEqual(store.session?["sdk_token"].text, "fixture-sdk")
        let sent = await http.submitted(); XCTAssertEqual(sent.count, 1)
    }

    func testControlPasswordIsVehicleScopedAndOutsideSessionAndTicket() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        store.codes["LVVTEST0000000001"] = "123456"
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        let ticket = try await service.submit(.lock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10)
        let sent = await http.submitted(); XCTAssertEqual(sent[0]["pcode"].text, "123456")
        XCTAssertFalse(try store.session!.compact().contains("123456"))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(ticket), as: UTF8.self).contains("123456"))
        try await service.dismissPendingCommand(expectedSequence: ticket.seq)
        store.codes["LVVTEST0000000001"] = "invalid"
        do { _ = try await service.submit(.lock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() } catch CheryError.invalidInput {}
        let after = await http.submitted(); XCTAssertEqual(after.count, 1)
    }
    func testPassword508KeepsLoginAndProvidesSettingsHint() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        await http.setMode("bad-code")
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await service.submit(.lock, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10); XCTFail() }
        catch let error as VehicleShortcutError { XCTAssertTrue(error.message.contains("捷途车控密码")) }
        let ready = await service.restore(); XCTAssertTrue(ready); XCTAssertNil(store.ticket)
    }
    func testSecretFailureDoesNotLoginOrFallBackToJava() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore()
        await http.setMode("bad-secret")
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { try await service.loginSMS(phone: "13800000000", code: "123456"); XCTFail() }
        catch let error as STSPError { XCTAssertEqual(error.code, "400") }
        let paths = await http.paths(); XCTAssertEqual(paths, ["/api/v1/common/secret"])
        XCTAssertEqual(store.session?["sdk_token"], .null)
    }

    func testControlPasswordIsRedactedInDiagnosticObjects() {
        let result = DiagnosticRedactor.clean(["pcode": "123456", "status": "508"]) as? [String: Any]
        XCTAssertEqual(result?["pcode"] as? String, "[REDACTED]")
        XCTAssertEqual(result?["status"] as? String, "508")
    }

    func testJetourTelemetryAliasesPreserveZeroAndStringNumbers() {
        let value = VehicleSnapshot(jetour: .object(["fuelLevel": .string("0"), "drivMileage": .string("0"), "mileage": .string("10882"), "avgFuelConsumption": .string("12.1")]))
        XCTAssertEqual(value.fuelPercent, "0"); XCTAssertEqual(value.rangeKm, "0")
        XCTAssertEqual(value.odometerKm, "10882"); XCTAssertEqual(value.averageFuelConsumption, "12.1")
        let canonical = VehicleSnapshot(jetour: .object(["oilSurplus": .number(0), "fuelLevel": .number(90), "mileageSurplus": .number(0), "drivMileage": .number(574)]))
        XCTAssertEqual(canonical.fuelPercent, "0"); XCTAssertEqual(canonical.rangeKm, "0")
    }
    func testJetourMissingAndInvalidTelemetryStayUnknownAndOtherProtocolsAreUnchanged() {
        let bad = VehicleSnapshot(jetour: .object(["fuelLevel": .number(101), "drivMileage": .number(65535), "mileage": .number(-1), "avgFuelConsumption": .string("unavailable")]))
        XCTAssertEqual(bad.fuelPercent, "—"); XCTAssertEqual(bad.rangeKm, "—")
        XCTAssertEqual(bad.odometerKm, "—"); XCTAssertEqual(bad.averageFuelConsumption, "—")
        let empty = VehicleSnapshot(jetour: .object([:]))
        XCTAssertEqual(empty.fuelPercent, "—"); XCTAssertEqual(empty.rangeKm, "—")
        let stsp = VehicleSnapshot(stsp: .object(["fuelLevel": .number(90), "drivMileage": .number(574), "mileage": .number(10882)]))
        XCTAssertEqual(stsp.fuelPercent, "—"); XCTAssertEqual(stsp.rangeKm, "—"); XCTAssertEqual(stsp.odometerKm, "—")
    }

    func testModelCodeFallsBackToThisVehiclesPermissionResponse() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        await http.setModel(""); await http.setPermissionModel("F26")
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        let ticket = try await service.submit(.findCar, vin: "LVVTEST0000000001", airTemp: 24, airMinutes: 10)
        let sent = await http.submitted()
        XCTAssertEqual(sent.count, 1); XCTAssertEqual(sent[0]["modelCode"].text, "F26")
        XCTAssertEqual(ticket.seq, "fixture-sequence")
        let paths = await http.paths(); XCTAssertTrue(paths.contains { $0.hasSuffix("getVehFuns") })
    }
    func testModelCodeRejectsMissingSentinelAndNonStringValues() {
        for value in [JSON.null, .string(""), .string("0"), .string("0xFFFF"), .string("unknown"), .number(0), .string("model/code")] {
            XCTAssertNil(JetourVehicleService.modelCode(in: .object(["modelCode": value])))
        }
        XCTAssertEqual(JetourVehicleService.modelCode(in: .object(["modelCode": .string(" F26 ")])), "F26")
    }

    func testJetourEngineStateUsesReportedRPMNotReceiptOrVehiclePowerEnums() {
        let running = VehicleSnapshot(jetour: .object(["engineSpeedNow": .number(799), "vehStatus": .number(1)]))
        XCTAssertEqual(running.isEngineRunning, true)
        XCTAssertEqual(VehicleSnapshot(jetour: .object(["engineSpeedNow": .string("799")])).isEngineRunning, true)
        XCTAssertEqual(VehicleSnapshot(jetour: .object(["engineSpeedNow": .number(0)])).isEngineRunning, false)
        XCTAssertEqual(VehicleSnapshot(jetour: .object(["engineSpeedNow": .string("0")])).isEngineRunning, false)
        for value in [JSON.null, .number(-1), .number(65535), .number(4294967295), .bool(true), .string("unknown")] {
            XCTAssertNil(VehicleSnapshot(jetour: .object(["engineSpeedNow": value, "vehStatus": .number(1), "engineState": .string("1"), "result": .string("CMD_SUCCEED")])).isEngineRunning)
        }
        XCTAssertNil(VehicleSnapshot(stsp: .object(["engineSpeedNow": .number(799)])).isEngineRunning)
    }

    func testEmptyHTTP200StateShowsServiceExplanationWithoutExpiringSession() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        await http.setMode("empty-state")
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await service.state(vin: "LVVTEST0000000001"); XCTFail() }
        catch let error as JetourEmptyStateResponse {
            XCTAssertEqual(error.httpStatus, 200)
            XCTAssertTrue(ErrorFormatter.message(for: error).contains("未返回车况数据"))
        }
        let ready = await service.restore(); XCTAssertTrue(ready)
        XCTAssertEqual(store.session?["sdk_token"].text, "fixture-sdk")
        let controls = await http.submitted(); XCTAssertTrue(controls.isEmpty)
    }

    func testBoundVehicleMissingFromStateBackendGetsSpecificExplanationWithoutControlOrLogout() async throws {
        let http = try JetourAppTransport(), store = JetourMemoryStore(session: session())
        await http.setMode("missing-state-service")
        let service = try JetourVehicleService(store: store, transport: http, configuration: http.configuration)
        do { _ = try await service.state(vin: "LVVTEST0000000001"); XCTFail() }
        catch let error as JetourVehicleNotRegistered {
            XCTAssertTrue(ErrorFormatter.message(for: error).contains("当前捷途车况服务"))
        }
        let ready = await service.restore(); XCTAssertTrue(ready)
        let paths = await http.paths()
        XCTAssertEqual(paths.filter { $0.hasSuffix("queryVehStatusEV") }.count, 1)
        XCTAssertEqual(paths.filter { $0.hasSuffix("getVehFuns") }.count, 1)
        let controls = await http.submitted(); XCTAssertTrue(controls.isEmpty)
        await http.setMode("success")
        let recovered = try await service.state(vin: "LVVTEST0000000001")
        XCTAssertEqual(recovered.fuelPercent, "90")
    }

    func testJetourNTSPIsReadOnlyAndHasNoSTSPControls() throws {
        let car = try JetourVehicleService.vehicle(.object(["vin": .string("LVVTEST0000000001"), "platform": .number(0)]))
        XCTAssertTrue(car.isJetour); XCTAssertFalse(car.isSTSP); XCTAssertFalse(car.supportsRemoteControl)
        XCTAssertFalse(ControlLibrary.allows("basic:lock", vehicle: car))
        XCTAssertEqual(VehicleDataLibrary.keys(for: car), ["state", "location"])
    }

}
