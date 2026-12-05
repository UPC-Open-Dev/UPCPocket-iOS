import SwiftUI
import WebKit

struct SchoolLoginView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let attempt: SchoolLogin
    let timetable: TimetableModel

    @State private var loadIssue: PocketIssue?
    @State private var pageID = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let loadIssue, timetable.session == .awaiting {
                    StatePanel(title: loadIssue.title, detail: loadIssue.detail,
                               icon: "exclamationmark.circle", actionLabel: "重新加载登录页") {
                        self.loadIssue = nil
                        pageID = UUID()
                    }
                    .padding()
                }
                SchoolWebView(attempt: attempt, onFailure: { loadIssue = $0 }) { landing, cookies in
                    await timetable.completeLogin(id: attempt.id, landing: landing, cookies: cookies)
                }
                .id(pageID)
                .overlay {
                    if timetable.session == .verifying {
                        ZStack {
                            if appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) {
                                Rectangle().fill(.regularMaterial)
                            } else {
                                Rectangle().fill(PocketStyle.card)
                            }
                            ProgressView("正在验证课表会话")
                        }
                    }
                }
            }
            .navigationTitle("校园登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { Task { await timetable.cancelLogin() } }
                        .disabled(timetable.session != .awaiting)
                }
            }
        }
    }
}

struct SchoolWebView: View {
    @Environment(SchoolAccountModel.self) private var account
    let attempt: SchoolLogin
    let onFailure: @MainActor (PocketIssue) -> Void
    let onLanding: @MainActor (String, [HTTPCookie]) async -> Void
    @State private var filler = SchoolCredentialFiller()
    @State private var message: String?
    @State private var filling = false
    @State private var requestID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            if account.hasSavedAccount {
                Button("填入已保存账号") { fill() }.disabled(filling)
                    .padding(.vertical, 6)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
            SchoolWebContainer(attempt: attempt, filler: filler, onFailure: onFailure, onLanding: onLanding)
        }
        .onDisappear { requestID = UUID(); filling = false }
    }

    private func fill() {
        guard !filling else { return }
        guard filler.canFill else { message = "当前页面无法安全填入，请手动输入。"; return }
        let id = UUID(), revision = filler.revision, accountRevision = account.revision
        requestID = id
        filling = true
        message = nil
        Task {
            defer { if requestID == id { filling = false } }
            @MainActor func isCurrent() -> Bool {
                requestID == id && revision == filler.revision && filler.canFill &&
                accountRevision == account.revision && !account.isChanging
            }
            guard isCurrent() else { return }
            do {
                guard let credential = try account.credentialForLogin() else {
                    if isCurrent() { message = "无法读取已保存账号，请手动输入。" }
                    return
                }
                guard isCurrent() else { return }
                let success = await filler.fill(username: credential.username, password: credential.password)
                guard isCurrent() else { return }
                message = success ? "已填入，请检查并在校方页面提交。" : "当前页面无法安全填入，请手动输入。"
            } catch {
                guard isCurrent() else { return }
                message = "无法读取已保存账号，请手动输入。"
            }
        }
    }
}

private struct SchoolWebContainer: UIViewRepresentable {
    let attempt: SchoolLogin
    let filler: SchoolCredentialFiller
    let onFailure: @MainActor (PocketIssue) -> Void
    let onLanding: @MainActor (String, [HTTPCookie]) async -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(attempt: attempt, filler: filler, onFailure: onFailure, onLanding: onLanding)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        filler.attach(webView, attempt: attempt)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: attempt.url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stop(webView)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let attempt: SchoolLogin
        private let filler: SchoolCredentialFiller
        private let onFailure: @MainActor (PocketIssue) -> Void
        private let onLanding: @MainActor (String, [HTTPCookie]) async -> Void
        private var cookieRead: Task<Void, Never>?
        private var handedOff = false

        init(
            attempt: SchoolLogin,
            filler: SchoolCredentialFiller,
            onFailure: @escaping @MainActor (PocketIssue) -> Void,
            onLanding: @escaping @MainActor (String, [HTTPCookie]) async -> Void
        ) {
            self.attempt = attempt
            self.filler = filler
            self.onFailure = onFailure
            self.onLanding = onLanding
        }

        func stop(_ webView: WKWebView) {
            cookieRead?.cancel()
            filler.detach(webView)
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let target = action.targetFrame, !handedOff else { return .cancel }
            let allowed = action.request.url.map { attempt.allowsNavigation($0.absoluteString) } == true
            if !allowed && target.isMainFrame { onFailure(.blockedPage) }
            return allowed ? .allow : .cancel
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            let allowed = response.response.url.map { attempt.allowsNavigation($0.absoluteString) } == true
            if !allowed && response.isForMainFrame { onFailure(.blockedPage) }
            return allowed ? .allow : .cancel
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            filler.invalidate(webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if filler.webView === webView { filler.completedURL = webView.url }
            guard !handedOff, cookieRead == nil,
                  let landing = webView.url?.absoluteString, attempt.isLandingPage(landing) else { return }
            cookieRead = Task { [weak self, weak webView] in
                guard let self, let webView else { return }
                defer { cookieRead = nil }
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !Task.isCancelled, webView.url?.absoluteString == landing else { return }
                handedOff = true
                await onLanding(landing, cookies)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            showWebError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            showWebError(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if !handedOff { onFailure(.webConnection) }
        }

        private func showWebError(_ error: Error) {
            let failure = error as NSError
            if !handedOff && !(failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled) {
                onFailure(.webConnection)
            }
        }
    }
}
