import XCTest
import CheryVehicleSDK
@testable import CheryCore

final class VehiclePermissionProfileTests: XCTestCase {
    private func car(_ powertrain: String = "fuel", platform: String = "zhiyun") throws -> Vehicle {
        var value = try Vehicle(vin: "LVTDB21B7TD123456", name: "Test", platform: platform)
        value.powertrain = powertrain
        return value
    }
    private func permissions(open: String, close: String, trunk: String = "1") -> JSON {
        .object(["authoriy": .object(["children": .array([
            .object(["id": .string("2"), "state": .string("1"), "children": .array([
                .object(["id": .string("205"), "state": .string("1"), "children": .array([
                    .object(["id": .string("20502"), "state": .string(trunk)])])]),
                .object(["id": .string("207"), "state": .string("1"), "children": .array([
                    .object(["id": .string("20701"), "state": .string(open)]),
                    .object(["id": .string("20702"), "state": .string(close)])])])])])])])])
    }
    func testMissingPermissionsDoNotExposeZhiyunControls() throws {
        let vehicle = try car()
        for action in ["zhiyun:trunkUnlock", "zhiyun:electricTailgateOpen", "zhiyun:electricTailgateClose", "zhiyun:sunroofOpen", "basic:tailgateOpen", "basic:tailgateClose"] {
            XCTAssertFalse(VehiclePermissionProfile().allows(action, vehicle: vehicle), action)
        }
    }
    func testUnlockDoesNotGrantPoweredTailgate() throws {
        let vehicle = try car()
        let profile = VehiclePermissionProfile(body: permissions(open: "0", close: "0"), vehicle: vehicle)
        XCTAssertTrue(profile.allows("zhiyun:trunkUnlock", vehicle: vehicle))
        XCTAssertTrue(profile.allows("basic:tailgateOpen", vehicle: vehicle))
        XCTAssertFalse(profile.allows("zhiyun:electricTailgateOpen", vehicle: vehicle))
        XCTAssertFalse(profile.allows("basic:tailgateClose", vehicle: vehicle))
    }
    func testOpenAndClosePermissionsAreIndependent() throws {
        let vehicle = try car()
        let profile = VehiclePermissionProfile(body: permissions(open: "1", close: "0", trunk: "0"), vehicle: vehicle)
        XCTAssertTrue(profile.allows("zhiyun:electricTailgateOpen", vehicle: vehicle))
        XCTAssertFalse(profile.allows("zhiyun:electricTailgateClose", vehicle: vehicle))
        XCTAssertFalse(profile.allows("zhiyun:trunkUnlock", vehicle: vehicle))
    }
    func testHybridAndElectricHomePreferClimateButKeepHybridEngineCapability() throws {
        XCTAssertTrue(try car("hybrid").prefersClimateHomeControl)
        XCTAssertTrue(try car("electric").prefersClimateHomeControl)
        XCTAssertFalse(try car("fuel").prefersClimateHomeControl)
        XCTAssertTrue(ControlLibrary.allows("basic:engineStart", vehicle: try car("hybrid")))
        XCTAssertFalse(ControlLibrary.allows("basic:engineStart", vehicle: try car("electric")))
    }
}
