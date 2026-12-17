import SwiftUI
import WebKit

struct VehicleReportsView: View {
    static let page = URL(string: "https://car.wfsever.cn/ble-reports/")!
    @State private var failed = false
    @State private var reloadID = UUID()
    var body: some View {
        Group {
            if failed {
                ContentUnavailableView {
                    Label("实测库暂时无法打开", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("重新加载") { failed = false; reloadID = UUID() }
                }
            } else {
                VehicleReportsBrowser(failed: $failed).id(reloadID)
            }
        }
        .navigationTitle("蓝牙钥匙实测库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: Self.page, subject: Text("智联车控 · 蓝牙钥匙实测库"))
        }
    }
}

private struct VehicleReportsBrowser: UIViewRepresentable {
    @Binding var failed: Bool
    func makeCoordinator() -> Coordinator { Coordinator(failed: $failed) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // Public community page only: no native bridge, vehicle session or credentials.
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: VehicleReportsView.page))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let failed: Binding<Bool>
        init(failed: Binding<Bool>) { self.failed = failed }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url == VehicleReportsView.page ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed.wrappedValue = true }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed.wrappedValue = true }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let response = navigationResponse.response as? HTTPURLResponse, response.statusCode >= 400 {
                failed.wrappedValue = true; decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
    }
}
