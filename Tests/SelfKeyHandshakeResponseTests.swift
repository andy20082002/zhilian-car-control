import Foundation
import XCTest
@testable import CheryCore

final class SelfKeyHandshakeResponseTests: XCTestCase {
    // Synthetic prefix shape only. These bytes contain no vehicle identity,
    // key, captured challenge or account material.
    private func reply(serial: UInt16 = 1, echo: UInt8 = 2,
                       stage: UInt8 = 0xfa, result: UInt8 = 1,
                       error: UInt8 = 0, cipherCount: Int = 32) -> Data {
        Data([UInt8(serial >> 8), UInt8(serial & 0xff), echo, stage, result, error])
            + Data(repeating: 0x55, count: cipherCount)
    }

    private func matches(_ payload: Data, type: UInt8 = 0x90, command: UInt8 = 0xa1,
                         serial: UInt16 = 1, request: UInt8 = 2) -> Bool {
        SelfKeyHandshakeResponse.matches(type: type, command: command, payload: payload,
                                         requestSerial: serial, requestType: request)
    }

    func testM1E90ReplyAndExistingTiggo64ReplyMatchTheBodyRequest() throws {
        let payload = reply()
        for type: UInt8 in [0x90, 0x64] {
            XCTAssertTrue(matches(payload, type: type))
            XCTAssertEqual(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 32),
                           Data(repeating: 0x55, count: 32))
        }
        let confirmation = reply(serial: 2, echo: 3, cipherCount: 80)
        XCTAssertTrue(matches(confirmation, serial: 2, request: 3))
        XCTAssertEqual(try SelfKeyHandshakeResponse.ciphertext(payload: confirmation, expectedCount: 80).count, 80)
    }

    func testCapabilityAndSessionRepliesCannotSatisfyPendingAuthentication() {
        XCTAssertFalse(matches(reply(echo: 0xff)))
        XCTAssertFalse(matches(reply(echo: 3)))
        XCTAssertFalse(matches(reply(serial: 2)))
        XCTAssertFalse(matches(reply(), type: 0x10))
        XCTAssertFalse(matches(reply(), type: 0x99))
        XCTAssertFalse(matches(reply(), command: 0xf2))
        XCTAssertFalse(matches(reply(), command: 1))
    }

    func testSerialIsBigEndianAndHasNoOuterVehicleCounterDependency() {
        let payload = reply(serial: 0x1234)
        XCTAssertTrue(matches(payload, serial: 0x1234))
        XCTAssertFalse(matches(payload, serial: 0x3412))
        // The function accepts no outer vehicle serial. Request correlation
        // stays in the body even when the outer counter is unrelated.
        let otherOuterCounter: UInt16 = 0xabcd
        XCTAssertNotEqual(otherOuterCounter, 0x1234)
        XCTAssertTrue(matches(payload, serial: 0x1234))
    }

    func testLegacy64KeepsSDKSerialAssociationWithoutNewEchoRestriction() throws {
        let payload = reply(echo: 0)
        XCTAssertTrue(matches(payload, type: 0x64))
        XCTAssertFalse(matches(payload, type: 0x90))
        XCTAssertFalse(matches(payload, type: 0x64, serial: 2))
        XCTAssertEqual(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 32).count, 32)
        XCTAssertThrowsError(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 80))
    }

    func testNegativeResponseMatchesAndReportsOriginalErrorBeforeLength() {
        let payload = reply(error: 0x1a, cipherCount: 0)
        XCTAssertTrue(matches(payload))
        XCTAssertThrowsError(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 32)) { error in
            XCTAssertEqual(error as? SelfKeyHandshakeResponse.Failure, .peerError(0x1a))
            XCTAssertTrue(error.localizedDescription.contains("0x1A"))
        }
    }

    func testStageAndResultDoNotCreateOrBlockCryptographicSuccess() throws {
        for (stage, result): (UInt8, UInt8) in [(0, 0), (0xfa, 1), (0xfb, 90), (6, 4)] {
            let payload = reply(stage: stage, result: result)
            XCTAssertTrue(matches(payload))
            XCTAssertEqual(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 32).count, 32)
        }
    }

    func testTruncatedPrefixCannotMatchOrYieldCiphertext() {
        for size in 0..<6 {
            let payload = Data(reply().prefix(size))
            XCTAssertFalse(matches(payload))
            XCTAssertThrowsError(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 32)) { error in
                XCTAssertEqual(error as? SelfKeyHandshakeResponse.Failure, .shortPrefix(actual: size))
            }
        }
    }

    func testExactCiphertextLengthAndInvalidExpectedLength() {
        for size in [0, 1, 16, 31, 33, 80] {
            let payload = reply(cipherCount: size)
            XCTAssertTrue(matches(payload), "Correlated malformed responses should reach explicit validation")
            XCTAssertThrowsError(try SelfKeyHandshakeResponse.ciphertext(payload: payload, expectedCount: 32)) { error in
                XCTAssertEqual(error as? SelfKeyHandshakeResponse.Failure,
                               .ciphertextLength(expected: 32, actual: size))
            }
        }
        for expected in [-1, 0] {
            XCTAssertThrowsError(try SelfKeyHandshakeResponse.ciphertext(payload: reply(), expectedCount: expected)) { error in
                XCTAssertEqual(error as? SelfKeyHandshakeResponse.Failure, .invalidExpectedCount)
            }
        }
    }

    func testSlicedDataUsesItsOwnStartIndex() throws {
        let payload = reply(serial: 0x1234)
        let slice = (Data([0xee, 0xdd]) + payload).dropFirst(2)
        XCTAssertTrue(matches(slice, serial: 0x1234))
        XCTAssertEqual(try SelfKeyHandshakeResponse.ciphertext(payload: slice, expectedCount: 32),
                       Data(repeating: 0x55, count: 32))
    }
}
