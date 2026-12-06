import SwiftUI
import WebKit

enum ChaoxingLoginPolicy {
    static let allowedHosts: Set<String> = [
        "office.chaoxing.com",
        "passport2.chaoxing.com",
        "passport2-api.chaoxing.com",
        "captcha.chaoxing.com",
        "office-static.chaoxing.com",
        "passport2-static.chaoxing.com",
        "tyrzfw.chaoxing.com",
        "cas.upc.edu.cn",
        "app.upc.edu.cn",
        "i.chaoxing.com",
    ]

    static func isAllowedLoginURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased(),
              allowedHosts.contains(host) else {
            return false
        }
        let path = url.path
        switch host {
        case "office.chaoxing.com":
            return path.hasPrefix("/front/third/apps/seat/") ||
                path.hasPrefix("/front/third/apps/seatengine/")
        case "tyrzfw.chaoxing.com":
            return path.hasPrefix("/auth3/upc/")
        case "cas.upc.edu.cn":
            return path.hasPrefix("/cas/")
        case "app.upc.edu.cn":
            return path.hasPrefix("/uc/")
        case "i.chaoxing.com":
            return path.isEmpty || path == "/" || path == "/base" || path.hasPrefix("/base/")
        default:
            return true
        }
    }

    static func shouldReloadSeatAfterSSO(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host?.lowercased(), host == "i.chaoxing.com",
              url.port == nil || url.port == 443 else {
            return false
        }
        let path = url.path
        return path.isEmpty || path == "/" || path == "/base" || path == "/base/"
    }

    static func shouldKeepLoginLoading(_ url: URL?) -> Bool {
        guard let url else { return true }
        if url.absoluteString == "about:blank" { return true }
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host?.lowercased() else { return false }
        return host == "tyrzfw.chaoxing.com" || host == "app.upc.edu.cn"
    }

    static func cookieNames(from header: String) -> Set<String> {
        var names: Set<String> = []
        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let name = trimmed[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !value.isEmpty { names.insert(name) }
        }
        return names
    }

    static func hasSessionCookie(_ header: String) -> Bool {
        let names = cookieNames(from: header)
        return names.contains("oa_uid") && names.contains("oa_deptid")
    }

    static func buildCookieHeader(from cookies: [HTTPCookie], now: Date = .now) -> String {
        let matching = cookies.filter { cookie in
            if let expires = cookie.expiresDate, expires <= now { return false }
            let domain = cookie.domain.lowercased()
            let domainMatches = domain == "office.chaoxing.com" ||
                domain == ".office.chaoxing.com" ||
                domain == ".chaoxing.com" ||
                domain == "chaoxing.com"
            guard domainMatches else { return false }
            let path = cookie.path.isEmpty ? "/" : cookie.path
            return path == "/" ||
                "/front/third/apps/seat/index".hasPrefix(path) ||
                "/front/third/apps/seatengine/index".hasPrefix(path) ||
                "/data/apps/seat/".hasPrefix(path) ||
                "/data/apps/seatengine/".hasPrefix(path)
        }.sorted { lhs, rhs in
            if lhs.domain.count != rhs.domain.count { return lhs.domain.count > rhs.domain.count }
            return lhs.path.count > rhs.path.count
        }
        var pairs: [(String, String)] = []
        var seen: Set<String> = []
        for cookie in matching {
            let name = cookie.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            pairs.append((name, cookie.value))
        }
        return pairs.map { "\($0.0)=\($0.1)" }.joined(separator: "; ")
    }
}

struct ChaoxingLoginSheet: View {
    let entryURL: URL
    let initialIssue: String?
    let onComplete: @MainActor (String) async -> String?
    let onCancel: @MainActor () -> Void

    @State private var reloadGeneration = 0
    @State private var loading = true
    @State private var validating = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ChaoxingLoginWebView(
                    entryURL: entryURL,
                    reloadGeneration: reloadGeneration,
                    onLoadingChanged: { isLoading in loading = isLoading },
                    onError: { message in errorMessage = message },
                    onCookiesReady: { header in
                        guard !validating else { return }
                        validating = true
                        errorMessage = nil
                        Task { @MainActor in
                            if let issue = await onComplete(header) {
                                validating = false
                                errorMessage = issue
                            }
                        }
                    }
                )
                .ignoresSafeArea(.container, edges: .bottom)

                if loading || validating {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(validating ? "正在核验座位登录状态…" : "请在学校页面完成登录")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if let errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        Text("网页登录未完成").font(.headline)
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重新加载") {
                            self.errorMessage = nil
                            validating = false
                            reloadGeneration += 1
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .frame(maxWidth: 340)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding()
                }
            }
            .navigationTitle("超星座位网页登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        errorMessage = nil
                        validating = false
                        reloadGeneration += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新加载")
                }
            }
            .onAppear {
                errorMessage = initialIssue
            }
        }
        .interactiveDismissDisabled()
    }
}

private struct ChaoxingLoginWebView: UIViewRepresentable {
    let entryURL: URL
    let reloadGeneration: Int
    let onLoadingChanged: @MainActor (Bool) -> Void
    let onError: @MainActor (String) -> Void
    let onCookiesReady: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            entryURL: entryURL,
            onLoadingChanged: onLoadingChanged,
            onError: onError,
            onCookiesReady: onCookiesReady
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        context.coordinator.loadInitial(in: web, generation: reloadGeneration)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if context.coordinator.lastReloadGeneration != reloadGeneration {
            context.coordinator.resetAndReload(in: web, generation: reloadGeneration)
        }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.active = false
        web.navigationDelegate = nil
        web.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let entryURL: URL
        let onLoadingChanged: @MainActor (Bool) -> Void
        let onError: @MainActor (String) -> Void
        let onCookiesReady: @MainActor (String) -> Void

        var active = true
        var lastReloadGeneration = -1
        private var attemptedHeaders: Set<String> = []
        private var reloadedSeatAfterSso = false

        init(
            entryURL: URL,
            onLoadingChanged: @escaping @MainActor (Bool) -> Void,
            onError: @escaping @MainActor (String) -> Void,
            onCookiesReady: @escaping @MainActor (String) -> Void
        ) {
            self.entryURL = entryURL
            self.onLoadingChanged = onLoadingChanged
            self.onError = onError
            self.onCookiesReady = onCookiesReady
        }

        func loadInitial(in web: WKWebView, generation: Int) {
            lastReloadGeneration = generation
            reloadedSeatAfterSso = false
            attemptedHeaders.removeAll()
            onLoadingChanged(true)
            web.load(URLRequest(url: entryURL))
        }

        func resetAndReload(in web: WKWebView, generation: Int) {
            lastReloadGeneration = generation
            reloadedSeatAfterSso = false
            attemptedHeaders.removeAll()
            onLoadingChanged(true)
            let store = web.configuration.websiteDataStore
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self, weak web] in
                Task { @MainActor in
                    guard let self, let web, self.active else { return }
                    web.load(URLRequest(url: self.entryURL))
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard active, let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if url.absoluteString == "about:blank" {
                decisionHandler(.allow)
                return
            }
            guard ChaoxingLoginPolicy.isAllowedLoginURL(url) else {
                decisionHandler(.cancel)
                if navigationAction.targetFrame?.isMainFrame ?? true {
                    onLoadingChanged(false)
                    onError("已阻止跳转到未认证的外部页面。")
                }
                return
            }
            if navigationAction.targetFrame?.isMainFrame ?? true,
               ChaoxingLoginPolicy.shouldReloadSeatAfterSSO(url),
               !reloadedSeatAfterSso {
                reloadedSeatAfterSso = true
                decisionHandler(.cancel)
                webView.load(URLRequest(url: entryURL))
                return
            }
            decisionHandler(.allow)
        }

        func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation!) {
            guard active else { return }
            onLoadingChanged(true)
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
            guard active else { return }
            let keepLoading = ChaoxingLoginPolicy.shouldKeepLoginLoading(webView.url)
            onLoadingChanged(keepLoading)
            if let url = webView.url,
               ChaoxingLoginPolicy.shouldReloadSeatAfterSSO(url),
               !reloadedSeatAfterSso {
                reloadedSeatAfterSso = true
                webView.load(URLRequest(url: entryURL))
                return
            }
            inspectCookies(in: webView)
        }

        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
            handleLoadError(error)
        }

        func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
            handleLoadError(error)
        }

        private func handleLoadError(_ error: Error) {
            guard active else { return }
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            onLoadingChanged(false)
            onError("学校登录页加载失败，请检查网络或重新加载。")
        }

        private func inspectCookies(in webView: WKWebView) {
            let store = webView.configuration.websiteDataStore.httpCookieStore
            store.getAllCookies { [weak self, weak webView] cookies in
                Task { @MainActor in
                    guard let self, self.active else { return }
                    let header = ChaoxingLoginPolicy.buildCookieHeader(from: cookies)
                    guard ChaoxingLoginPolicy.hasSessionCookie(header),
                          self.attemptedHeaders.insert(header).inserted else {
                        return
                    }
                    webView?.stopLoading()
                    self.onCookiesReady(header)
                }
            }
        }
    }
}
