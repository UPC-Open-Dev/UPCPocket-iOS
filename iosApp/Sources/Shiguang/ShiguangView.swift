import SwiftUI
import WebKit

struct ShiguangView: View {
    let openOfficial: () -> Void
    @Environment(SchoolAccountModel.self) private var account
    @State private var model = ShiguangModel()
    @State private var webIssue: String?
    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("石光活动").font(.headline)
                        Text("只读浏览学校活动，不提供报名或个人记录。") .font(.footnote).foregroundStyle(.secondary)
                        Button("同步活动") { webIssue = nil; Task { await model.sync(account: account) } }.disabled(model.busy || account.isChanging)
                        Button("打开石光官网", action: openOfficial)
                    }
                }
                if model.busy { BusyPanel(title: "正在读取石光活动") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: issue == .authRequired && !account.hasSavedAccount ? "请先在设置中保存学校账号。" : (issue == .authRequired ? "本次认证无法继续校方验证。" : issue.detail) + " 请重新同步或使用原石光官方入口。", icon: "exclamationmark.circle", actionLabel: "重新同步") {
                        webIssue = nil; Task { await model.sync(account: account) }
                    }
                }
                if let items = model.visibleItems {
                    HStack {
                        TextField("搜索活动", text: Binding(get: { model.keyword }, set: { model.keyword = $0 })).textFieldStyle(.roundedBorder).disabled(model.busy)
                        Button("搜索") { Task { await model.load(page: 1, keyword: model.keyword) } }.disabled(model.busy)
                    }
                    Text(model.selectedKeyword.isEmpty ? "当前结果：全部活动" : "当前结果：\(model.selectedKeyword)")
                        .font(.footnote).foregroundStyle(.secondary)
                    if items.isEmpty { StatePanel(title: "暂无活动", detail: "当前筛选没有活动。", icon: "calendar") }
                    ForEach(items) { item in
                        Button { Task { await model.open(item) } } label: {
                            PocketCard {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.title).font(.headline)
                                    ForEach(item.fields) { field in LabeledContent(field.label, value: field.value) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.buttonStyle(.plain).disabled(model.busy)
                    }
                    if let next = model.next { Button("下一页") { Task { await model.load(page: next, keyword: model.selectedKeyword) } }.disabled(model.busy) }
                }
                if let detail = model.visibleDetail {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(detail.title).font(.headline)
                            if !detail.text.isEmpty { Text(detail.text) }
                            ForEach(detail.fields) { field in LabeledContent(field.label, value: field.value) }
                        }
                    }
                }
            }
        }
        .navigationTitle("石光活动")
        .sheet(item: Binding(get: { model.web }, set: { _ in })) { attempt in
            NavigationStack {
                if let url = model.webURL(for: attempt) {
                  if let webIssue { Text(webIssue).font(.footnote).foregroundStyle(.secondary).padding() }
                  ShiguangWebView(url: url, allows: { model.allowsWeb($0, attempt: attempt) },
                                  isCallback: { model.isWebCallback($0, attempt: attempt) },
                                  failed: { if model.webURL(for: attempt) != nil { webIssue = "校方页面加载失败，请关闭后重新同步。" } }) { raw in
                      Task { await model.callback(raw, webAttempt: attempt) }
                  }
                    .navigationTitle("石光校方验证")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.clear() } } }
                }
            }.interactiveDismissDisabled()
        }
        .onChange(of: account.revision) { _, _ in webIssue = nil; model.clear() }
        .onChange(of: account.isChanging) { _, value in if value { model.clear() } }
        .onDisappear { model.clear() }
    }
}

struct ShiguangWebPolicy {
    static let entry = URL(string: "https://cas.upc.edu.cn/cas/login?service=http%3A%2F%2Fdekt.upc.edu.cn%2Fcaslogin.jsp&from=wap&noAutoRedirect=1")!
    static func callback(_ url: URL, method: String, mainFrame: Bool) -> Bool {
        guard mainFrame, method.uppercased() == "GET", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host?.lowercased() == "dekt.upc.edu.cn",
              parts.port == nil, parts.user == nil, parts.password == nil, parts.path == "/caslogin.jsp", parts.fragment == nil else { return false }
        return true // KMP validates the original URL and consumes it once.
    }
    static func allowsCAS(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "cas.upc.edu.cn", parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil, parts.path.hasPrefix("/cas/"), parts.fragment == nil else { return false }
        let services = (parts.queryItems ?? []).filter { $0.name == "service" }
        return services.count <= 1 && services.allSatisfy { $0.value == "http://dekt.upc.edu.cn/caslogin.jsp" }
    }
}

private struct ShiguangWebView: UIViewRepresentable {
    let url: URL
    let allows: @MainActor (String) -> Bool
    let isCallback: @MainActor (String) -> Bool
    let failed: @MainActor () -> Void
    let callback: @MainActor (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(allows: allows, isCallback: isCallback, failed: failed, callback: callback) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config); web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url)); return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) { coordinator.active = false; web.navigationDelegate = nil; web.stopLoading() }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let callback: @MainActor (String) -> Void
        let allows: @MainActor (String) -> Bool
        let isCallback: @MainActor (String) -> Bool
        let failed: @MainActor () -> Void
        var active = true, consumed = false
        init(allows: @escaping @MainActor (String) -> Bool, isCallback: @escaping @MainActor (String) -> Bool, failed: @escaping @MainActor () -> Void,
             callback: @escaping @MainActor (String) -> Void) { self.allows = allows; self.isCallback = isCallback; self.failed = failed; self.callback = callback }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard active, !consumed, let frame = action.targetFrame, let url = action.request.url else { return .cancel }
            let method = action.request.httpMethod ?? "GET"
            if ShiguangWebPolicy.callback(url, method: method, mainFrame: frame.isMainFrame), isCallback(url.absoluteString) {
                consumed = true; callback(url.absoluteString); return .cancel
            }
            return allows(url.absoluteString) ? .allow : .cancel
        }
        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard active, !consumed, let url = response.response.url, allows(url.absoluteString) else { return .cancel }
            return .allow
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let issue = error as NSError
            if active && !consumed && !(issue.domain == NSURLErrorDomain && issue.code == NSURLErrorCancelled) { failed() }
        }
    }
}
