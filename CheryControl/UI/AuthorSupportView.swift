import SwiftUI
import UIKit

private enum AuthorDestinations {
    static let douyin = URL(string: "https://v.douyin.com/XNEqqYpVl88/")!
    static let sponsorSource = URL(string: "https://github.com/q10283245/door-companion#-请我喝杯咖啡")!
}

struct FollowAuthorButton: View {
    var title = "赏个关注"
    var icon = "person.crop.circle.badge.plus"
    @State private var opening = false
    @State private var failed = false
    var body: some View {
        Button {
            guard !opening else { return }
            opening = true
            // Let iOS open the verified universal link in Douyin when possible.
            // The original HTTPS share link remains the fallback for devices without the app.
            UIApplication.shared.open(AuthorDestinations.douyin, options: [.universalLinksOnly: true]) { opened in
                Task { @MainActor in
                    if opened { opening = false; return }
                    UIApplication.shared.open(AuthorDestinations.douyin) { accepted in
                        Task { @MainActor in opening = false; failed = !accepted }
                    }
                }
            }
        } label: { Label(title, systemImage: icon) }
        .disabled(opening)
        .contextMenu { ShareLink(item: AuthorDestinations.douyin) { Label("分享抖音主页", systemImage: "square.and.arrow.up") } }
        .alert("暂时无法打开主页", isPresented: $failed) {
            Button("复制链接") { UIPasteboard.general.string = AuthorDestinations.douyin.absoluteString }
            Button("取消", role: .cancel) {}
        } message: { Text("可以复制链接，在抖音或浏览器中打开。") }
    }
}

struct AuthorSponsorView: View {
    @Environment(\.appAccent) private var themeAccent
    private enum Method: String, CaseIterable {
        case wechat = "微信", alipay = "支付宝"
        var assetName: String { self == .wechat ? "SponsorWechat" : "SponsorAlipay" }
    }
    @State private var method = Method.wechat
    @State private var showingShare = false
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    Image(systemName: "cup.and.saucer.fill").font(.system(size: 36)).foregroundStyle(themeAccent)
                    Text("请我喝杯咖啡").font(.title2.bold())
                    Text("支持作者继续开发和维护").font(.subheadline).foregroundStyle(.secondary)
                }.padding(.top, 20)
                Picker("赞助方式", selection: $method) {
                    ForEach(Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Image(method.assetName)
                    .resizable().interpolation(.none).scaledToFit()
                    .frame(maxWidth: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .accessibilityLabel(method.rawValue + "赞助收款码，收款人晚风")
                    .contextMenu { Button("保存或分享收款码") { showingShare = true } }
                Text("收款人：晚风（*威）").font(.subheadline.weight(.medium))
                Button { showingShare = true } label: {
                    Label("保存或分享收款码", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(.vertical, 10)
                }.buttonStyle(.borderedProminent)
                Text("完全自愿，金额随心，不影响任何功能使用。")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Link("查看 GitHub 赞助说明", destination: AuthorDestinations.sponsorSource).font(.footnote)
            }.padding(24)
        }
        .navigationTitle("赞助我").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingShare) {
            if let image = UIImage(named: method.assetName) { SponsorImageShareSheet(image: image) }
        }
    }
}

private struct SponsorImageShareSheet: UIViewControllerRepresentable {
    let image: UIImage
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
