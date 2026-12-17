import XCTest
@testable import CheryCore

final class DigitalKeyConnectionIssueTests: XCTestCase {
    func testEveryClassificationCanBeDisplayedWithoutTechnicalOrSensitiveDetail() {
        let issues = DigitalKeyConnectionIssue.allCases
        XCTAssertEqual(Set(issues.map(\.rawValue)).count, issues.count)
        XCTAssertEqual(Set(issues.map(\.title)).count, issues.count)
        for issue in issues {
            XCTAssertFalse(issue.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(issue.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            // Display copy is fixed; lower-level identifiers, raw payloads and
            // material formats must not accidentally become user instructions.
            for internalTerm in ["rawBLEIdentifier", "pairCodeType", "bleNameType", "UUID", "http://", "https://", "私钥", "密钥", "十六进制"] {
                XCTAssertFalse((issue.title + issue.message).contains(internalTerm), "\(issue.rawValue) exposes \(internalTerm)")
            }
        }
    }

    func testMissingMetadataGivesRefreshAndProviderRepairInsteadOfVehicleVisitOrManualParameters() {
        let missing: [DigitalKeyConnectionIssue] = [.missingIdentifier, .missingPairingType, .missingNameType, .missingTarget]
        for issue in missing {
            XCTAssertTrue(issue.message.contains("更新车辆资料"))
            XCTAssertTrue(issue.message.contains("联系提供方"))
            XCTAssertTrue(issue.message.contains("补齐本车"))
            for unsafeAction in ["输入", "猜", "重建", "删除", "车旁", "重新配对"] {
                XCTAssertFalse(issue.message.contains(unsafeAction), "Missing metadata should be repaired before another vehicle test")
            }
        }
    }

    func testExpiryRecoveryDoesNotAskForRepairing() {
        XCTAssertTrue(DigitalKeyConnectionIssue.expiredProfile.message.contains("联网更新车辆资料"))
        XCTAssertFalse(DigitalKeyConnectionIssue.expiredProfile.message.contains("重新配对"))
        // 授权码已取消（2026-12-07）：错误分类里不应再出现「授权/授权码」这类引导。
        for issue in DigitalKeyConnectionIssue.allCases {
            XCTAssertFalse((issue.title + issue.message).contains("授权码"), "\(issue.rawValue) still references the removed access code")
        }
    }

    func testMismatchRequiresCorrectVehicleAndConfigurationReview() {
        let issue = DigitalKeyConnectionIssue.targetMismatch
        XCTAssertTrue(issue.message.contains("已暂停连接"))
        XCTAssertTrue(issue.message.contains("重新选择当前车辆"))
        XCTAssertTrue(issue.message.contains("联系提供方核对本车配置"))
        XCTAssertFalse(issue.message.contains("最近"))
        XCTAssertFalse(issue.message.contains("最强"))
    }

    func testUnsupportedAlgorithmsRequireClientUpdateAndFollowUpEvidence() {
        for issue in [DigitalKeyConnectionIssue.unsupportedPairingType, .unsupportedNameType] {
            XCTAssertTrue(issue.message.contains("更新到最新版本"))
            XCTAssertTrue(issue.message.contains("连接记录"))
            XCTAssertTrue(issue.message.contains("提供方进行适配"))
            XCTAssertFalse(issue.message.contains("默认"))
            XCTAssertFalse(issue.message.contains("重试即可"))
        }
    }

    func testInvalidDataAndUnknownErrorsOfferAnActionableEscalation() {
        for issue in [DigitalKeyConnectionIssue.invalidTarget, .invalidCache, .unknown] {
            XCTAssertTrue(issue.message.contains("更新车辆资料"))
            XCTAssertTrue(issue.message.contains("提供方"))
        }
        XCTAssertTrue(DigitalKeyConnectionIssue.invalidCache.message.contains("连接记录"))
        XCTAssertTrue(DigitalKeyConnectionIssue.unknown.message.contains("连接记录与反馈"))
    }
}
