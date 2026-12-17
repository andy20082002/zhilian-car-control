import Foundation
import XCTest
@testable import CheryVehicleSDK

private struct CheryTripCall: Sendable {
  let method: String, url: URL, headers: [String:String], body: JSON
}
private actor CheryTripHTTP: HTTPTransport {
  private var replies: [HTTPResponse]
  private var calls: [CheryTripCall] = []
  init(_ replies: [HTTPResponse]) { self.replies = replies }
  func snapshot() -> [CheryTripCall] { calls }
  func request(method: String,url: URL,headers: [String:String],body: String?,timeout: TimeInterval) async throws -> HTTPResponse {
    calls.append(.init(method:method,url:url,headers:headers,body:try body.map(JSON.parse) ?? .null))
    guard !replies.isEmpty else { throw CheryError.transport }; return replies.removeFirst()
  }
}
final class CheryTripTests: XCTestCase {
  private func vector() throws -> JSON { try JSON.parse(String(contentsOf:Bundle.module.url(forResource:"trip_vectors",withExtension:"json")!)) }
  private func reply(_ value: JSON) throws -> HTTPResponse { .init(status:200,body:try value.compact()) }
  private func cars(_ rows: [JSON]) throws -> HTTPResponse { try reply(.object(["status":.number(200),"data":.array(rows)])) }
  private func car(_ vin: String, _ platform: JSON) -> JSON { .object(["vin":.string(vin),"platform":platform,"tripSwitchStatus":.number(0)]) }
  private func client(_ http: CheryTripHTTP, dtspUser: Bool = false) async throws -> CheryClient {
    var config = try Config.bundled(); config.ntsp_base = "https://trip.example.invalid"; config.ntsp_app_secret = "synthetic-trip-signing"
    let client = try CheryClient(config:config,transport:http)
    var session = Session(); session.app = ["accessToken":.string("synthetic-app-trip")]
    session.sdk = ["sdk_token":.string("synthetic-sdk-trip"),"userId":.string("synthetic-ntsp-user")]
    if dtspUser { session.sdk["dtspUserId"] = .string("synthetic-dtsp-user") }
    try await client.importSession(session); return client
  }
  private let routes = ["tripRecordState":"/asd/v1/vehicle/drive/record/state", "lastTrip":"/asd/v1/vehicle/drive/record/last", "lastTripDetail":"/asd/v1/vehicle/drive/record/last/detail", "tripRecords":"/asd/v1/vehicle/drive/record"]
  private let vectorKeys = ["tripRecordState":"state","lastTrip":"last","lastTripDetail":"detail","tripRecords":"week"]
  private func read(_ client: CheryClient, _ name: String, _ vin: String?) async throws -> JSON {
    switch name {
    case "tripRecordState": return try await client.tripRecordState(vin:vin)
    case "lastTrip": return try await client.lastTrip(vin:vin)
    case "lastTripDetail": return try await client.lastTripDetail(vin:vin)
    default: return try await client.tripRecords(vin:vin)
    }
  }
  func testNTSPRoutesUseOnlyBoundVINAndNormalSDKSignature() async throws {
    let v = try vector(), vin = v["vin"].text
    for platform in [JSON.string("0"),.number(0)] {
      for (name,path) in routes {
        let key = vectorKeys[name]!, raw = v["ntsp"]["data"][key]
        XCTAssertEqual(path,v["ntsp"]["routes"][key].text)
        let http = CheryTripHTTP(try [cars([car(vin,platform)]),reply(.object(["code":.string("000000"),"body":raw]))])
        let client = try await client(http)
        let result = try await read(client,name,vin); XCTAssertEqual(result,raw)
        let calls = await http.snapshot(); XCTAssertEqual(calls.count,2)
        XCTAssertEqual(calls[0].method,"GET"); XCTAssertEqual(calls[0].url.path,"/web/chery/car-service/v2/car-manage/list")
        let request = calls[1]; XCTAssertEqual(request.method,"POST"); XCTAssertEqual(request.url.host,"trip.example.invalid"); XCTAssertEqual(request.url.path,path)
        XCTAssertEqual(request.body,v["ntsp"]["request"]); XCTAssertEqual(request.headers["Authorization"],"synthetic-sdk-trip")
        XCTAssertEqual(request.headers["userId"],"synthetic-ntsp-user"); XCTAssertNil(request.headers["access_token"])
        XCTAssertEqual(request.headers["sign"],try ProtocolCrypto.sign(request.body.object!,secret:"synthetic-trip-signing",nonce:request.headers["nonce"]!,timestamp:request.headers["timestamp"]!,brand:try Config.bundled().brand))
        XCTAssertEqual(request.headers["Content-Type"],"application/json")
      }
    }
  }
  func testNTSPPreservesObjectArrayNullAndJSONStringBodiesWithoutDateTreeAssumptions() async throws {
    let vin = try vector()["vin"].text
    for raw in [JSON.object(["raw":.array([.number(1),.string("point")])]),.array([.object(["distance":.string("native-unit")])]),.null] {
      for stringBody in [false,true] {
        let body = stringBody ? .string(try raw.compact()) : raw
        let http = CheryTripHTTP(try [cars([car(vin,.number(0))]),reply(.object(["code":.string("000000"),"body":body]))]), client = try await client(http)
        let result = try await client.tripRecords(); XCTAssertEqual(result,raw)
        let calls = await http.snapshot(); XCTAssertEqual(calls.count,2)
      }
    }
  }
  func testUnsupportedPlatformsAndDTSPWeekNeverFallBack() async throws {
    let vin = try vector()["vin"].text
    for platform in [JSON.string("2"),.number(2),.null,.bool(false),.bool(true),.string("garbage"),.number(3)] {
      for name in routes.keys {
        let http = CheryTripHTTP(try [cars([car(vin,platform)])]), client = try await client(http,dtspUser:true)
        do { _ = try await read(client,name,vin); XCTFail() } catch CheryError.unsupported {}
        let calls = await http.snapshot(); XCTAssertEqual(calls.count,1)
      }
    }
    for platform in [JSON.string("1"),.number(1)] {
      let http = CheryTripHTTP(try [cars([car(vin,platform)])]), client = try await client(http,dtspUser:true)
      do { _ = try await client.tripRecords(vin:vin); XCTFail() } catch CheryError.unsupported {}
      let calls = await http.snapshot(); XCTAssertEqual(calls.count,1)
    }
  }
  func testBindingStillRequiresOneCurrentAccountVehicle() async throws {
    let vin = try vector()["vin"].text
    for rows in [[],[car("LVVTEST0000000002",.number(0))],[car(vin,.number(0)),car(vin,.number(0))]] {
      let http = CheryTripHTTP(try [cars(rows)]), client = try await client(http)
      do { _ = try await client.tripRecords(vin:vin); XCTFail() } catch CheryError.invalidInput {}
      let calls = await http.snapshot(); XCTAssertEqual(calls.count,1)
    }
  }
  func testNTSPBusinessAndTransportErrorsNeverRetryOrCallDTSPOrWrites() async throws {
    let vin = try vector()["vin"].text
    for name in routes.keys {
      let http = CheryTripHTTP(try [cars([car(vin,.number(0))]),reply(.object(["code":.string("A00088"),"msg":.string("synthetic refusal")]))]), client = try await client(http,dtspUser:true)
      do { _ = try await read(client,name,vin); XCTFail() } catch CheryError.business(let code) { XCTAssertEqual(code,"A00088") }
      let calls = await http.snapshot(); XCTAssertEqual(calls.count,2); XCTAssertEqual(calls[1].url.path,routes[name])
    }
    for failure in [HTTPResponse(status:503,body:""),.init(status:200,body:"not-json")] {
      let http = CheryTripHTTP(try [cars([car(vin,.number(0))])]+[failure]), client = try await client(http)
      do { _ = try await client.tripRecords(vin:vin); XCTFail() } catch {}
      let calls = await http.snapshot(); XCTAssertEqual(calls.count,2)
    }
  }
  func testOneDayTripsUsesSeparateDateFieldsAndPreservesAllRecords() async throws {
    let v = try vector(), vin = v["vin"].text, n = v["ntsp"]
    for platform in [0,1] {
      let raw = n["data"]["day"]
      let response: JSON = platform == 0 ? .object(["code":.string("000000"),"body":raw]) : .object(["resultCode":.string("200"),"data":raw])
      let http = CheryTripHTTP(try [cars([car(vin,.number(Double(platform)))]),reply(response)]), client = try await client(http,dtspUser:true)
      let result = try await client.oneDayTrips(day:n["day"].text,vin:vin)
      XCTAssertEqual(result,raw); XCTAssertEqual(result["dataList"].array?.count,2)
      let calls = await http.snapshot(); XCTAssertEqual(calls.count,2)
      if platform == 0 {
        XCTAssertEqual(calls[1].url.path,n["routes"]["day"].text); XCTAssertEqual(calls[1].body,n["day_request"])
      } else {
        XCTAssertEqual(calls[1].url.path,"/cheryAppData/vehicleTripRecord/oneDay")
        XCTAssertEqual(try JSON.parse(calls[1].body["data"].text),n["dtsp_day_request"])
      }
    }
    for day in n["invalid_days"].array ?? [] {
      let http = CheryTripHTTP([]), client = try await client(http)
      do { _ = try await client.oneDayTrips(day:day.text,vin:vin); XCTFail() } catch CheryError.invalidInput {}
      let calls = await http.snapshot(); XCTAssertTrue(calls.isEmpty)
    }
  }
  func testDTSPExistingThreeBodiesAndRoutesRemainUnchanged() async throws {
    let vin = try vector()["vin"].text
    for platform in [JSON.string("1"),.number(1)] {
      for (name,leaf) in ["tripRecordState":"switchData","lastTrip":"lastTime","lastTripDetail":"lastTimeDetailed"] {
        let raw: JSON = .object(["points":.array([])])
        let http = CheryTripHTTP(try [cars([car(vin,platform)]),reply(.object(["resultCode":.string("200"),"data":raw]))]), client = try await client(http,dtspUser:true)
        let result = try await read(client,name,vin); XCTAssertEqual(result,raw)
        let calls = await http.snapshot(); XCTAssertEqual(calls.count,2); XCTAssertEqual(calls[1].url.path,"/cheryAppData/vehicleTripRecord/"+leaf)
        var expected: [String:JSON] = ["vin":.string(vin)]
        if leaf == "switchData" { expected["userId"] = .string("synthetic-dtsp-user") }
        XCTAssertEqual(try JSON.parse(calls[1].body["data"].text),.object(expected))
        XCTAssertEqual(calls[1].headers["userId"],"synthetic-dtsp-user"); XCTAssertEqual(calls[1].headers["access_token"],"synthetic-sdk-trip")
        XCTAssertNil(calls[1].headers["Authorization"])
      }
    }
  }
}
