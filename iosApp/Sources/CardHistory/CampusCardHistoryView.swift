import SwiftUI
import WebKit

struct CampusCardHistoryView: View {
    @Environment(SchoolAccountModel.self) private var account
    let openOfficial: () -> Void
    @State private var model = CardHistoryModel()
    @State private var webError: String?

    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("校园卡流水").font(.headline)
                        Text("仅显示全部日期的第一页，本页不提供余额、充值或支付。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("同步流水") { webError = nil; Task { await model.sync(account: account) } }
                            .buttonStyle(.borderedProminent).disabled(model.busy || account.isChanging)
                        Button("清除") { model.clear() }
                        Button("打开校园卡官网", action: openOfficial)
                    }
                }
                if model.busy { BusyPanel(title: "正在读取校园卡流水") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: issue == .authRequired && !account.hasSavedAccount ? "请先在设置中保存学校账号。" : (issue == .authRequired ? "本次认证无法继续校方验证。" : issue.detail) + " 请重试或打开校园卡官网。", icon: "exclamationmark.circle", actionLabel: "重试") {
                        webError = nil; Task { await model.sync(account: account) }
                    }
                }
                if let rows = model.visibleItems {
                    if rows.isEmpty { StatePanel(title: "暂无流水", detail: "全部日期第一页没有交易记录。", icon: "tray") }
                    ForEach(rows) { row in
                        PocketCard {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { Text(row.merchant).font(.headline); Spacer(); Text(row.amount).monospacedDigit() }
                                Text(row.time).font(.subheadline)
                                Text(row.category).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("校园卡流水")
        .sheet(item: Binding(get: { model.visibleWeb }, set: { _ in })) { attempt in
            NavigationStack {
                if let url = model.webURL(attempt) {
                    VStack {
                        if let webError { Text(webError).font(.footnote).foregroundStyle(.secondary).padding() }
                        CardHistoryWebView(url: url,
                            allows: { model.allows($0, method: $1, main: $2, attempt: attempt) },
                            isResult: { model.isResult($0, method: $1, main: $2, attempt: attempt) },
                            upgrade: { model.upgrade($0, method: $1, main: $2, attempt: attempt) },
                            failed: { if model.webURL(attempt) != nil { webError = "校方页面加载失败，请关闭后重新同步。" } }) { result in
                                Task { await model.officialResult(result, webAttempt: attempt) }
                            }
                    }
                    .navigationTitle("校园卡校方验证")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.clear() } } }
                }
            }.interactiveDismissDisabled()
        }
        .onChange(of: account.revision) { _, _ in webError = nil; model.clear() }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear() }
    }
}

struct CardHistoryWebPolicy {
    static func isMainFrameGET(method: String, sourceMain: Bool, targetMain: Bool) -> Bool {
        sourceMain && targetMain && method.uppercased() == "GET"
    }
}

private struct CardHistoryWebView: UIViewRepresentable {
    let url: URL
    let allows: @MainActor (String, String, Bool) -> Bool
    let isResult: @MainActor (String, String, Bool) -> Bool
    let upgrade: @MainActor (String, String, Bool) -> URL?
    let failed: @MainActor () -> Void
    let callback: @MainActor (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(allows: allows, isResult: isResult, upgrade: upgrade, failed: failed, callback: callback) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config); web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url)); return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.active = false; web.navigationDelegate = nil; web.stopLoading()
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let allows: @MainActor (String, String, Bool) -> Bool
        let isResult: @MainActor (String, String, Bool) -> Bool
        let upgrade: @MainActor (String, String, Bool) -> URL?
        let failed: @MainActor () -> Void
        let callback: @MainActor (String) -> Void
        var active = true, consumed = false
        init(allows: @escaping @MainActor (String, String, Bool) -> Bool,
             isResult: @escaping @MainActor (String, String, Bool) -> Bool,
             upgrade: @escaping @MainActor (String, String, Bool) -> URL?,
             failed: @escaping @MainActor () -> Void, callback: @escaping @MainActor (String) -> Void) {
            self.allows = allows; self.isResult = isResult; self.upgrade = upgrade; self.failed = failed; self.callback = callback
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard active, !consumed, let frame = action.targetFrame, let url = action.request.url else { return .cancel }
            let raw = url.absoluteString, method = action.request.httpMethod ?? "GET", main = frame.isMainFrame
            if CardHistoryWebPolicy.isMainFrameGET(method: method, sourceMain: action.sourceFrame.isMainFrame, targetMain: main), isResult(raw, method, main) {
                consumed = true; callback(raw); return .cancel
            }
            if CardHistoryWebPolicy.isMainFrameGET(method: method, sourceMain: action.sourceFrame.isMainFrame, targetMain: main), let secure = upgrade(raw, method, main),
               secure.scheme?.lowercased() == "https" {
                Task { @MainActor [weak self, weak webView] in
                    guard let self, self.active, !self.consumed, let webView,
                          self.allows(secure.absoluteString, "GET", true) else { return }
                    webView.load(URLRequest(url: secure))
                }
                return .cancel
            }
            return allows(raw, method, main) ? .allow : .cancel
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let issue = error as NSError
            if active && !consumed && !(issue.domain == NSURLErrorDomain && issue.code == NSURLErrorCancelled) { failed() }
        }
    }
}
