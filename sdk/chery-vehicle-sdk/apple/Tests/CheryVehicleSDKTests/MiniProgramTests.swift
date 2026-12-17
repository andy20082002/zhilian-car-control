import XCTest
@testable import CheryVehicleSDK

private actor MiniHTTP: HTTPTransport {
    var replies: [HTTPResponse]
    var calls: [(String, URL, [String: String], String?)] = []
    init(_ bodies: [String]) { replies = bodies.map { .init(status: 200, body: $0) } }
    func request(method: String, url: URL, headers: [String:String], body: String?, timeout: TimeInterval) async throws -> HTTPResponse {
        calls.append((method,url,headers,body)); guard !replies.isEmpty else { throw CheryError.transport }; return replies.removeFirst()
    }
    func call(_ i: Int) -> (String, URL, [String:String], String?) { calls[i] }
    func count() -> Int { calls.count }
}
final class MiniProgramTests: XCTestCase {
    func testWireFormatAndLeadingZeroCode() async throws {
        let h = MiniHTTP(["{\"status\":200,\"data\":true}", "{\"status\":200,\"data\":{\"accessToken\":\"synthetic-access\",\"refreshToken\":\"synthetic-refresh\",\"source\":21}}"])
        let c = try CheryClient(config: .bundled(), transport: h, loginChannel: .miniProgram)
        _ = try await c.sendSMSCode(phone: "00000000000")
        try await c.loginSMS(phone: "00000000000", code: "001234")
        let sms = await h.call(0); let login = await h.call(1)
        XCTAssertEqual(URLComponents(url: sms.1, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "client_id", value: "bigapp")])
        XCTAssertNil(sms.2["encryptFlag"]); XCTAssertNil(sms.2["agent"])
        XCTAssertEqual(sms.2["appVersionCode"], "24083001")
        let body = try JSON.parse(sms.3!); XCTAssertEqual(body["template"].text, "ASYNC_VERIFICATION_CODE"); XCTAssertEqual(body["version"].text, "4.0.0"); XCTAssertEqual(body["slideVerifyParam"], .null)
        let value = try JSON.parse(login.3!); XCTAssertEqual(value["verificationCode"].text, "001234"); XCTAssertEqual(value["source"].text, "21"); XCTAssertEqual(value["isCreatePassword"], .bool(false)); XCTAssertEqual(value["deviceId"], .null)
        let session = await c.exportSession(); XCTAssertEqual(session.auth_channel, "mini_program"); XCTAssertTrue(session.sdk.isEmpty)
        let app = try CheryClient(config: .bundled(), transport: h)
        do { try await app.importSession(session); XCTFail() } catch CheryError.authentication {}
    }
    func testFailurePreservesLoginAndDoesNotReplayOrRefresh() async throws {
        let h = MiniHTTP(["{\"status\":401}", "{\"status\":601}"])
        let c = try CheryClient(config: .bundled(), transport: h, loginChannel: .miniProgram)
        var s = Session(); s.auth_channel = "mini_program"; s.phone = "00000000000"; s.app = ["accessToken": .string("previous"), "expireAt": .number(1)]
        try await c.importSession(s)
        do { try await c.loginSMS(phone: s.phone, code: "001234"); XCTFail() } catch CheryError.authentication {}
        let previous = await c.exportSession(); XCTAssertEqual(previous.app["accessToken"]?.text, "previous")
        do { _ = try await c.vehicles(); XCTFail() } catch CheryError.authentication {}
        let cleared = await c.exportSession(); XCTAssertTrue(cleared.app.isEmpty)
        let count = await h.count(); XCTAssertEqual(count, 2)
        let call = await h.call(1); XCTAssertEqual(URLComponents(url: call.1, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "mergeAuthFlag", value: "1"), URLQueryItem(name: "access_token", value: "previous")])
    }
    func testMalformedLoginAndUnsupportedPasswordDoNotReplaceSession() async throws {
        let h = MiniHTTP(["{\"status\":200,\"data\":{\"accessToken\":\"new\",\"refreshToken\":\"refresh\",\"source\":20}}"])
        let c = try CheryClient(config: .bundled(), transport: h, loginChannel: .miniProgram)
        do { try await c.login(phone: "00000000000", password: "test"); XCTFail() } catch CheryError.unsupported {}
        do { try await c.loginSMS(phone: "00000000000", code: "1234"); XCTFail() } catch CheryError.protocolError {}
        let s = await c.exportSession(); XCTAssertTrue(s.app.isEmpty)
        let count = await h.count(); XCTAssertEqual(count, 1)
    }
}
