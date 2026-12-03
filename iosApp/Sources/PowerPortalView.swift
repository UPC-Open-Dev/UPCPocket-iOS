import SwiftUI
import WebKit

enum PowerPortal {
    static let entry = URL(string: "https://dfcz.upc.edu.cn/ShiYou/Default.aspx")!

    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443
        else { return false }
        switch url.host?.lowercased() {
        case "dfcz.upc.edu.cn", "open.weixin.qq.com": return true
        default: return false
        }
    }
}

struct PowerPortalView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var pageID = UUID()
    @State private var loading = true
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            PowerPortalWebView(loading: { loading = $0 }, failure: { failure = $0 })
                .id(pageID)
                .overlay {
                    if let failure {
                        StatePanel(title: "无法打开校方查询", detail: failure, icon: "exclamationmark.circle",
                                   actionLabel: "重试") {
                            self.failure = nil
                            loading = true
                            pageID = UUID()
                        }
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                    } else if loading {
                        ProgressView("正在连接校方服务")
                            .padding()
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)
                    }
                }
                .navigationTitle("校方电量查询")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
        }
        .overlay {
            if scenePhase != .active { Rectangle().fill(.background).ignoresSafeArea() }
        }
        .privacySensitive()
    }
}

private struct PowerPortalWebView: UIViewRepresentable {
    let loading: @MainActor (Bool) -> Void
    let failure: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(loading: loading, failure: failure)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: .zero, configuration: configuration)
        page.navigationDelegate = context.coordinator
        page.load(URLRequest(url: PowerPortal.entry, cachePolicy: .reloadIgnoringLocalCacheData))
        return page
    }

    func updateUIView(_ page: WKWebView, context: Context) {}

    static func dismantleUIView(_ page: WKWebView, coordinator: Coordinator) {
        page.navigationDelegate = nil
        page.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let loading: @MainActor (Bool) -> Void
        let failure: @MainActor (String) -> Void

        init(loading: @escaping @MainActor (Bool) -> Void, failure: @escaping @MainActor (String) -> Void) {
            self.loading = loading
            self.failure = failure
        }

        func webView(_ page: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, PowerPortal.allows(url) else {
                if action.targetFrame?.isMainFrame != false { blockedNavigation() }
                return .cancel
            }
            if action.targetFrame == nil {
                if action.request.httpMethod == "GET" {
                    page.load(action.request)
                } else {
                    blockedNavigation()
                }
                return .cancel
            }
            return .allow
        }

        func webView(_ page: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard let url = response.response.url, PowerPortal.allows(url), response.canShowMIMEType else {
                if response.isForMainFrame { blockedNavigation() }
                return .cancel
            }
            return .allow
        }

        func webView(_ page: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            loading(true)
        }

        func webView(_ page: WKWebView, didFinish navigation: WKNavigation!) {
            loading(false)
        }

        func webView(_ page: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            showFailure(error)
        }

        func webView(_ page: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            showFailure(error)
        }

        private func blockedNavigation() {
            loading(false)
            failure("校方页面跳转到了无法在 App 内打开的地址。可通过学校微信入口完成授权查询。")
        }

        private func showFailure(_ error: Error) {
            let issue = error as? URLError
            guard issue?.code != .cancelled else { return }
            loading(false)
            switch issue?.code {
            case .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
                 .serverCertificateUntrusted, .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection:
                failure("无法验证校方网页的安全连接。请使用学校微信入口，或等校方恢复 HTTPS 后重试。")
            default:
                failure("请检查网络连接。若校方仅支持在微信内授权，请通过学校微信入口查询。")
            }
        }
    }
}
