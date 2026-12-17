import XCTest
@testable import CheryVehicleSDK

final class SliderResourceTests: XCTestCase {
    func testDiscoversCurrentHashedAssetsButDoesNotFetchLegacyOrUnrelatedScripts() {
        let html = """
        <link href='/assets/main.123.css' rel='stylesheet'>
        <script type="module" crossorigin src="/assets/main.456.js"></script>
        <script src="https://turing.captcha.qcloud.com/TJCaptcha.js"></script>
        <script src="https://unpkg.com/vconsole/dist/vconsole.min.js"></script>
        <script src="https://img.chery.cn/fe-hybrid-h5/sdk/vue.global.js"></script>
        <script nomodule src="/assets/legacy.js"></script>
        <script src="https://tracker.example/script.js"></script>
        <script src="/assets/main.456.js"></script>
        """
        let resources = SliderResourcePolicy.resources(in: html)
        XCTAssertEqual(resources.count, 4)
        XCTAssertEqual(resources.map(\.kind), ["style", "module", "script", "script"])
        XCTAssertEqual(resources[1].url.absoluteString, "https://hybrid-sapp.chery.cn/assets/main.456.js")
        XCTAssertFalse(resources.contains { $0.url.path.contains("legacy") })
    }
    func testPrewarmCannotLoadChallengePagesCredentialsOrArbitraryOrigins() {
        for raw in ["https://hybrid-sapp.chery.cn/pages/switch/indexTX", "http://hybrid-sapp.chery.cn/assets/a.js", "https://hybrid-sapp.chery.cn.evil.example/assets/a.js", "https://user:password@hybrid-sapp.chery.cn/assets/a.js", "https://hybrid-sapp.chery.cn:444/assets/a.js", "https://hybrid-sapp.chery.cn/assets/a.js?ticket=synthetic", "https://img.chery.cn/other/a.js", "data:text/javascript,alert(1)", "file:///tmp/a.js"] {
            XCTAssertFalse(SliderResourcePolicy.accepts(URL(string: raw)!), raw)
        }
        let resources = SliderResourcePolicy.resources(in: "<script src='/assets/a.js'></script><link rel='stylesheet' href='/assets/a.css'>")
        let html = SliderResourcePolicy.preloadHTML(resources)
        XCTAssertTrue(html.contains("rel=\"preload\""))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("<iframe"))
        XCTAssertFalse(html.contains("spBridge"))
        XCTAssertFalse(html.contains("sliderCaptcha"))
        XCTAssertFalse(html.contains("pages/switch"))
        XCTAssertFalse(html.contains("mobile/sms"))
    }
    func testBoundedManifestAndGeneratedHints() {
        XCTAssertTrue(SliderResourcePolicy.resources(in: String(repeating: "x", count: 131_073)).isEmpty)
        let html = (0..<50).map { "<script src='/assets/\($0).js'></script>" }.joined()
        XCTAssertEqual(SliderResourcePolicy.resources(in: html).count, 16)
        let bad = SliderResourcePolicy.Resource(url: URL(string: "https://evil.example/a.js")!, kind: "script")
        XCTAssertFalse(SliderResourcePolicy.preloadHTML([bad]).contains("evil.example"))
    }
}

extension SliderResourceTests {
    func testRecycledWebViewRejectsPreviousDocumentMessages() {
        var first = SliderBridgeEpoch(), next = SliderBridgeEpoch()
        XCTAssertFalse(first.accepts(first.token))
        first.commit(); XCTAssertTrue(first.accepts(first.token))
        XCTAssertNotEqual(first.token, next.token)
        XCTAssertFalse(next.accepts(first.token))
        next.commit()
        XCTAssertFalse(next.accepts(first.token))
        XCTAssertTrue(next.accepts(next.token))
        first.invalidate(); next.invalidate()
        XCTAssertFalse(first.accepts(first.token))
        XCTAssertFalse(next.accepts(next.token))
    }
}
