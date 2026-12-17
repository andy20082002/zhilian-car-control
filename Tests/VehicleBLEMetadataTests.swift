import XCTest
import CheryVehicleSDK
@testable import CheryCore

final class VehicleBLEMetadataTests: XCTestCase {
    private let vin = "LVVTEST0000000001"
    private let otherVIN = "LVVTEST0000000002"

    private func row(_ fields: [String: JSON] = [:]) -> JSON {
        .object(fields.merging(["vin": .string(vin), "platform": .string("0")]) { old, _ in old })
    }

    /// Synthetic instance of the separately recovered Chery Android 3.0.9
    /// wrapper contract. The car-list name value stays 1, not SDK enum value 2.
    private var m1eFields: [String: JSON] {
        ["platform": .string("1"), "bleMac": .string("001122334455"),
         "modelCode": .string("M1E"), "dkType": .number(1),
         "bleNamePrefix": .string("CHR"), "bleNameType": .number(1),
         "bleLocationType": .number(1), "bleAdvertisingType": .number(1)]
    }

    func testVehiclePreservesExplicitMetadataWithoutInferringType() throws {
        let car = try Vehicle(row(["bleMac": .string("00:11:22:33:44:55"),
            "dkType": .number(1), "dkVersion": .number(3)]))
        XCTAssertEqual(car.bleMetadata?.vin, vin)
        XCTAssertEqual(car.bleMetadata?.rawIdentifier, "001122334455")
        XCTAssertNil(car.bleMetadata?.pairCodeType)
        XCTAssertNil(car.bleMetadata?.bleNameType)
        XCTAssertNil(try Vehicle(vin: vin, name: "合成车辆", platform: "0").bleMetadata)
    }

    func testCustomerObjectAndJSONStringProduceSameMetadata() throws {
        let customer: JSON = .object(["vin": .string(vin), "modelCode": .string("SYNTHETIC_MODEL")])
        let fields: [String: JSON] = ["rawBLEIdentifier": .string("001122334455"),
            "bleMac": .string("00-11-22-33-44-55"), "pairCodeType": .string("2"),
            "bleNameType": .number(2), "customerData": customer]
        let parsed = VehicleBLEMetadata(row(fields), expectedVIN: vin)
        var serialized = fields
        serialized["customerData"] = .string(try customer.compact())
        XCTAssertEqual(parsed, VehicleBLEMetadata(row(serialized), expectedVIN: vin))
        XCTAssertEqual(parsed?.pairCodeType, 2)
        XCTAssertEqual(parsed?.bleNameType, 2)
        XCTAssertEqual(parsed?.modelCode, "SYNTHETIC_MODEL")
    }

    func testExplicitUnsupportedTypesArePreservedForCaller() {
        let value = VehicleBLEMetadata(row(["pairCodeType": .number(9), "bleNameType": .string("4"),
            "vehicleModel": .string("SYNTHETIC_MODEL")]), expectedVIN: vin)
        XCTAssertEqual(value?.pairCodeType, 9)
        XCTAssertEqual(value?.bleNameType, 4)
        XCTAssertEqual(value?.modelCode, "SYNTHETIC_MODEL")
    }

    func testConflictingAddressesTypesAndModelsRejectWholeMetadata() {
        let conflicts: [[String: JSON]] = [
            ["bleMac": .string("001122334455"), "rawBLEIdentifier": .string("AABBCCDDEEFF")],
            ["pairCodeType": .number(2), "customerData": .object(["pairCodeType": .number(1)])],
            ["bleNameType": .number(2), "customerData": .object(["bleNameType": .number(1)])],
            ["vehicleModel": .string("SYNTHETIC_A"), "customerData": .object(["modelCode": .string("SYNTHETIC_B")])]
        ]
        for fields in conflicts { XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: vin)) }
    }

    func testSelectedVINAndNestedVINMustMatch() {
        let fields: [String: JSON] = ["bleMac": .string("001122334455")]
        XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: otherVIN))
        XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: ""))
        XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: "not-a-vin"))
        XCTAssertNil(VehicleBLEMetadata(.object(fields), expectedVIN: vin))
        var nested = fields
        nested["customerData"] = .object(["vin": .string(otherVIN)])
        XCTAssertNil(VehicleBLEMetadata(row(nested), expectedVIN: vin))
    }

    func testMalformedFieldsNeverBecomePairingInputs() {
        let invalid: [[String: JSON]] = [
            ["bleMac": .string("CHR48F4634D1002")],
            ["bleMac": .string("12345678-1234-1234-1234-123456789012")],
            ["bleMac": .string("0:011:22:33:44:55")],
            ["bleMac": .string("ﬀ1122334455")],
            ["bleMac": .bool(true)], ["pairCodeType": .bool(true)],
            ["pairCodeType": .number(2.5)], ["bleNameType": .string("２")],
            ["customerData": .string("invalid json")],
            ["customerData": .string("[]")]
        ]
        for fields in invalid { XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: vin)) }
        XCTAssertNil(VehicleBLEMetadata(row(["bleNameSuffix": .string("48F4634D1002"),
            "peripheralIdentifier": .string("12345678-1234-1234-1234-123456789012")]), expectedVIN: vin))
    }

    func testDescriptionRedactsIdentity() {
        let value = VehicleBLEMetadata(row(["bleMac": .string("001122334455")]), expectedVIN: vin)!
        for text in [String(describing: value), String(reflecting: value)] {
            XCTAssertFalse(text.contains("001122334455"))
            XCTAssertFalse(text.contains(vin))
        }
    }

    func testExactM1EContractSelectsNamedPresetWithoutInventingCloudPairingType() throws {
        let metadata = try XCTUnwrap(VehicleBLEMetadata(row(m1eFields), expectedVIN: vin))
        XCTAssertEqual(metadata.legacyCheryPreset, .m1eAndroid309)
        XCTAssertEqual(metadata.legacyCheryPreset?.sdkNameType, 2)
        XCTAssertEqual(metadata.bleNameType, 1, "The cloud enum must not be rewritten to the SDK enum")
        XCTAssertNil(metadata.pairCodeType, "A recovered SDK algorithm is not a cloud declaration")
        XCTAssertEqual(metadata.rawIdentifier, "001122334455")

        // A declaration of the already supported algorithm is allowed, but is
        // retained as an explicit field rather than being manufactured above.
        var explicit = m1eFields
        explicit["pairCodeType"] = .string("2")
        let declared = try XCTUnwrap(VehicleBLEMetadata(row(explicit), expectedVIN: vin))
        XCTAssertEqual(declared.pairCodeType, 2)
        XCTAssertEqual(declared.legacyCheryPreset, .m1eAndroid309)
    }

    func testExactM1EFL1ProContractAndStrictBoundaries() throws {
        var fields = m1eFields; fields["modelCode"] = .string("M1EFL1")
        let pro = try XCTUnwrap(VehicleBLEMetadata(row(fields), expectedVIN: vin))
        XCTAssertEqual(pro.legacyCheryPreset, .m1efl1Android309)
        XCTAssertEqual(pro.legacyCheryPreset?.sdkNameType, 2)
        XCTAssertEqual(pro.bleNameType, 1); XCTAssertNil(pro.pairCodeType)
        XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: otherVIN))
        for key in ["modelCode", "dkType", "bleNamePrefix", "bleNameType", "bleLocationType", "bleAdvertisingType"] {
            var missing = fields; missing.removeValue(forKey: key)
            XCTAssertNil(VehicleBLEMetadata(row(missing), expectedVIN: vin)?.legacyCheryPreset, key)
        }
        for model in ["M1EFL1_X", "M1EFL1_SQRF4J16C_730DHB", "m1efl1", "UNKNOWN"] {
            var unknown = fields; unknown["modelCode"] = .string(model)
            XCTAssertNil(VehicleBLEMetadata(row(unknown), expectedVIN: vin)?.legacyCheryPreset)
        }
        for type in [0, 1, 3] {
            var unsupported = fields; unsupported["pairCodeType"] = .number(Double(type))
            XCTAssertNil(VehicleBLEMetadata(row(unsupported), expectedVIN: vin)?.legacyCheryPreset)
        }
        var explicit = fields; explicit["pairCodeType"] = .number(2)
        XCTAssertEqual(VehicleBLEMetadata(row(explicit), expectedVIN: vin)?.legacyCheryPreset, .m1efl1Android309)
        var conflicting = fields; conflicting["customerData"] = .object(["modelCode": .string("M1E")])
        XCTAssertNil(VehicleBLEMetadata(row(conflicting), expectedVIN: vin))
        for (key, value) in [("dkType", JSON.number(2)), ("bleNamePrefix", .string("OTHER")), ("bleNameType", .number(2)), ("bleLocationType", .number(2)), ("bleAdvertisingType", .number(2))] {
            var changed = fields; changed[key] = value
            XCTAssertNil(VehicleBLEMetadata(row(changed), expectedVIN: vin)?.legacyCheryPreset, key)
        }
    }

    func testM1EContractRequiresEveryDeclaredFieldAndNeverDefaultsMissingValues() throws {
        let required = ["modelCode", "dkType", "bleNamePrefix", "bleNameType", "bleLocationType", "bleAdvertisingType"]
        for key in required {
            var missing = m1eFields
            missing.removeValue(forKey: key)
            let metadata = try XCTUnwrap(VehicleBLEMetadata(row(missing), expectedVIN: vin), key)
            XCTAssertNil(metadata.legacyCheryPreset, "Missing \(key) must not select a vehicle algorithm")
            missing[key] = .string(" \n")
            XCTAssertNil(VehicleBLEMetadata(row(missing), expectedVIN: vin)?.legacyCheryPreset, "Blank \(key) must not act as a default")
        }
        let nameOnly = try XCTUnwrap(VehicleBLEMetadata(row(["bleMac": .string("001122334455"), "bleNameType": .number(1)]), expectedVIN: vin))
        XCTAssertNil(nameOnly.legacyCheryPreset, "Cloud name 1 alone does not identify this contract")
    }

    func testM1EContractRejectsEachChangedFieldAndModelOrPrefixLookalikes() throws {
        let changes: [(String, JSON)] = [
            ("modelCode", .string("M1E_OTHER")), ("modelCode", .string("m1e")),
            ("dkType", .number(2)), ("bleNamePrefix", .string("OTHER")),
            ("bleNamePrefix", .string("chr")), ("bleNamePrefix", .string("ＣＨＲ")),
            ("bleNameType", .number(2)), ("bleLocationType", .number(0)),
            ("bleAdvertisingType", .number(2))
        ]
        for (key, value) in changes {
            var fields = m1eFields
            fields[key] = value
            let metadata = try XCTUnwrap(VehicleBLEMetadata(row(fields), expectedVIN: vin), key)
            XCTAssertNil(metadata.legacyCheryPreset, "Changed \(key) must not match by model prefix or fallback")
        }
    }

    func testM1EPresetCannotOverrideExplicitUnsupportedPairingDeclaration() throws {
        for value in [0, 1, 3, 9] {
            var fields = m1eFields
            fields["pairCodeType"] = .number(Double(value))
            let metadata = try XCTUnwrap(VehicleBLEMetadata(row(fields), expectedVIN: vin))
            XCTAssertEqual(metadata.pairCodeType, value)
            XCTAssertNil(metadata.legacyCheryPreset, "An explicit unsupported type takes precedence over compatibility")
        }
    }

    func testM1EContractConflictsRejectTheWholeRecordInsteadOfChoosingASource() {
        let conflicts: [(String, JSON)] = [
            ("modelCode", .string("OTHER")), ("dkType", .number(2)),
            ("bleNamePrefix", .string("OTHER")), ("bleNameType", .number(2)),
            ("bleLocationType", .number(0)), ("bleAdvertisingType", .number(2))
        ]
        for (key, value) in conflicts {
            var fields = m1eFields
            fields["customerData"] = .object([key: value])
            XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: vin), "Conflict in \(key) must be rejected")
        }
        var pairConflict = m1eFields
        pairConflict["pairCodeType"] = .number(2)
        pairConflict["customerData"] = .object(["pairCodeType": .number(1)])
        XCTAssertNil(VehicleBLEMetadata(row(pairConflict), expectedVIN: vin))
    }

    func testM1EContractBooleanAndFractionalValuesCannotBecomeIntegerEnums() {
        for key in ["dkType", "bleNameType", "bleLocationType", "bleAdvertisingType", "pairCodeType"] {
            for value: JSON in [.bool(true), .bool(false), .number(1.5), .string("１")] {
                var fields = m1eFields
                fields[key] = value
                XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: vin), "Invalid \(key) must not be coerced")
            }
        }
        for key in ["modelCode", "bleNamePrefix"] {
            var fields = m1eFields
            fields[key] = .bool(true)
            XCTAssertNil(VehicleBLEMetadata(row(fields), expectedVIN: vin))
        }
    }

    func testM1EContractSurvivesObjectAndStringCustomerDataButKeepsVINIsolation() throws {
        var nested = m1eFields
        nested.removeValue(forKey: "platform")
        nested["vin"] = .string(vin)
        let customer = JSON.object(nested)
        let objectValue = try XCTUnwrap(VehicleBLEMetadata(row(["customerData": customer]), expectedVIN: vin))
        let stringValue = try XCTUnwrap(VehicleBLEMetadata(row(["customerData": .string(try customer.compact())]), expectedVIN: vin))
        XCTAssertEqual(objectValue, stringValue)
        XCTAssertEqual(objectValue.legacyCheryPreset, .m1eAndroid309)
        XCTAssertEqual(objectValue.bleNameType, 1)
        XCTAssertNil(objectValue.pairCodeType)
        XCTAssertNil(VehicleBLEMetadata(row(["customerData": customer]), expectedVIN: otherVIN))
        nested["vin"] = .string(otherVIN)
        XCTAssertNil(VehicleBLEMetadata(row(["customerData": .object(nested)]), expectedVIN: vin))
    }
}
