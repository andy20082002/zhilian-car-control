import XCTest
@testable import CheryCore

final class SelfKeyFlowPolicyTests: XCTestCase {
    func testNewModelMaterialMustBelongToTheSelectedVehicle() {
        let vin = "LVVTEST0000000001"
        XCTAssertTrue(SelfKeyFlowPolicy.materialMatchesVehicle(materialVIN: " lvvtest0000000001 ", selectedVIN: vin))
        for other in [nil, "", "LVVTEST0000000002", "0000000001", "LVVTEST000000000I"] {
            XCTAssertFalse(SelfKeyFlowPolicy.materialMatchesVehicle(materialVIN: other, selectedVIN: vin))
        }
        XCTAssertFalse(SelfKeyFlowPolicy.materialMatchesVehicle(materialVIN: "", selectedVIN: ""))
        XCTAssertFalse(SelfKeyFlowPolicy.materialMatchesVehicle(materialVIN: "INVALID", selectedVIN: "INVALID"))
    }

    func testAdvertisementUsesLiveNameAndIsolatesTargetAndPeripheral() {
        let first = UUID(), second = UUID()
        XCTAssertEqual(SelfKeyFlowPolicy.advertisedName(local: " chra ", cached: "CHRB"), "CHRA")
        XCTAssertEqual(SelfKeyFlowPolicy.advertisedName(local: "", cached: "chra"), "CHRA")
        XCTAssertTrue(SelfKeyFlowPolicy.acceptsAdvertisement(name: "CHRA", expectedName: "CHRA", identifier: first, selectedIdentifier: first))
        XCTAssertFalse(SelfKeyFlowPolicy.acceptsAdvertisement(name: "CHRB", expectedName: "CHRA", identifier: second, selectedIdentifier: nil))
        XCTAssertFalse(SelfKeyFlowPolicy.acceptsAdvertisement(name: "CHRA", expectedName: "CHRA", identifier: second, selectedIdentifier: first))
        XCTAssertFalse(SelfKeyFlowPolicy.acceptsAdvertisement(name: "OTHER", expectedName: "", identifier: first, selectedIdentifier: nil))
    }

    func testOldAttemptCannotCoverAnActiveChannelOrAppearAfterDisconnect() {
        XCTAssertEqual(SelfKeyFlowPolicy.visibleCode(channelCode: "000123", channelActive: true, attemptCode: "987654", attemptActive: true), "000123")
        XCTAssertNil(SelfKeyFlowPolicy.visibleCode(channelCode: nil, channelActive: true, attemptCode: "987654", attemptActive: true))
        XCTAssertNil(SelfKeyFlowPolicy.visibleCode(channelCode: "000123", channelActive: false, attemptCode: "987654", attemptActive: false))
        XCTAssertEqual(SelfKeyFlowPolicy.visibleCode(channelCode: nil, channelActive: false, attemptCode: "000123", attemptActive: true), "000123")
    }

    func testOnlyACompletePairingStatusCanReportSuccess() {
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x81])), .paired)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x20])), .failed)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x2f])), .failed)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x4f])), .unknown)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x40])), .requestsCode)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x41])), .unknown)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x10])), .reset)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data([0x90, 0xa1, 0x81])), .unknown)
        XCTAssertEqual(SelfKeyFlowPolicy.pairingStatus(Data()), .unknown)
    }

    func testConfirmedPairingOrVerifiedVehicleStateEndsPairingObservation() {
        // Initial silence remains an observation state, never proof of failure.
        XCTAssertTrue(SelfKeyFlowPolicy.shouldObservePairing(pairedStatusReceived: false, verifiedFrameCount: 0))
        // These represent the actual 0x81 and authenticated-status events in the
        // field log: neither may fall through to add/reset-key suggestions.
        XCTAssertFalse(SelfKeyFlowPolicy.shouldObservePairing(pairedStatusReceived: true, verifiedFrameCount: 0))
        // A verified state frame also hides the pairing code without a preceding 0x81.
        XCTAssertFalse(SelfKeyFlowPolicy.shouldObservePairing(pairedStatusReceived: false, verifiedFrameCount: 1))
        XCTAssertFalse(SelfKeyFlowPolicy.shouldObservePairing(pairedStatusReceived: true, verifiedFrameCount: 5))
    }

    func testPairingWriteWaitsForFrameReceiptAndHasItsOwnTicket() throws {
        var tracker = SelfKeyWriteReceiptTracker()
        let frame = try XCTUnwrap(tracker.begin(.frame))
        XCTAssertNil(tracker.begin(.pairing))
        XCTAssertEqual(tracker.receive(), frame)
        let pairing = try XCTUnwrap(tracker.begin(.pairing))
        XCTAssertNotEqual(pairing.id, frame.id)
        XCTAssertFalse(tracker.expire(frame)) // old timer cannot expire the pairing write
        XCTAssertEqual(tracker.receive(), pairing)
        XCTAssertNil(tracker.receive())
    }

    func testTimeoutBlocksLateReceiptAndFurtherWritesUntilNewConnection() throws {
        var tracker = SelfKeyWriteReceiptTracker()
        let frame = try XCTUnwrap(tracker.begin(.frame))
        XCTAssertTrue(tracker.expire(frame))
        XCTAssertTrue(tracker.blocked)
        XCTAssertNil(tracker.receive())
        XCTAssertNil(tracker.begin(.frame))
        XCTAssertNil(tracker.begin(.pairing))
        tracker.reset()
        let next = try XCTUnwrap(tracker.begin(.frame))
        XCTAssertFalse(tracker.expire(frame))
        XCTAssertEqual(tracker.receive(), next)
    }
}
