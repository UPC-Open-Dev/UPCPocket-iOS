import Foundation
import UIKit
import WebKit

/// Holds no credential; each fill is explicitly requested by the user.
@MainActor
final class SchoolCredentialFiller {
    weak var webView: WKWebView?
    var completedURL: URL?
    var allowsNavigation: ((String) -> Bool)?
    var expectedURL: URL?
    private(set) var revision = 0

    func attach(_ webView: WKWebView, attempt: SchoolLogin) {
        revision += 1
        self.webView = webView
        completedURL = nil
        expectedURL = attempt.url
        allowsNavigation = attempt.allowsNavigation
    }

    func invalidate(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        revision += 1
        completedURL = nil
    }

    func detach(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        invalidate(webView)
        self.webView = nil
    }

    static func service(in url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "cas.upc.edu.cn",
              parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil,
              parts.path == "/cas/login", parts.fragment == nil else { return nil }
        let matches = (parts.queryItems ?? []).filter { $0.name == "service" }
        guard matches.count == 1, let service = matches[0].value, !service.isEmpty else { return nil }
        return service
    }

    var canFill: Bool {
        guard UIApplication.shared.applicationState == .active, let webView,
              !webView.isLoading, let current = webView.url, current == completedURL,
              let expectedURL, let expected = Self.service(in: expectedURL),
              Self.service(in: current) == expected,
              allowsNavigation?(current.absoluteString) == true else { return false }
        return true
    }

    func fill(username: String, password: String) async -> Bool {
        guard canFill, let webView, let current = webView.url,
              let expectedURL, let expected = Self.service(in: expectedURL) else { return false }
        do {
            let value = try await webView.callAsyncJavaScript(Self.script,
                arguments: ["expectedURL": current.absoluteString, "expectedService": expected,
                            "username": username, "password": password],
                in: nil, contentWorld: .world(name: "SchoolCredentialFill"))
            return value as? Bool == true
        } catch { return false }
    }

    // The URL and all form checks precede any write. No submission or challenge handling.
    static let script = """
    if (window !== window.top || document.readyState !== 'complete' || location.href !== expectedURL) return false;
    const current = new URL(location.href);
    if (current.protocol !== 'https:' || current.hostname !== 'cas.upc.edu.cn' ||
        (current.port && current.port !== '443') || current.pathname !== '/cas/login' ||
        current.searchParams.getAll('service').length !== 1 || current.searchParams.get('service') !== expectedService) return false;
    const forms = Array.from(document.forms);
    const users = Array.from(document.querySelectorAll('input[name="username"]'));
    const passwords = Array.from(document.querySelectorAll('input[name="password"]'));
    if (users.length !== 1 || passwords.length !== 1 || forms.length !== 1 ||
        document.querySelectorAll('input[type="password"]').length !== 1) return false;
    const user = users[0], pass = passwords[0], form = forms[0];
    if (user.form !== form || pass.form !== form || user.disabled || pass.disabled || user.readOnly || pass.readOnly ||
        !['text', 'email'].includes(user.type) || pass.type !== 'password' || form.method.toLowerCase() !== 'post') return false;
    const visible = e => {
        const style = getComputedStyle(e), rect = e.getBoundingClientRect();
        return !e.matches(':disabled') && !e.closest('[hidden], [inert]') &&
            style.display !== 'none' && style.visibility === 'visible' && style.opacity !== '0' && rect.width > 0 && rect.height > 0;
    };
    if (!visible(user) || !visible(pass)) return false;
    const associated = Array.from(document.querySelectorAll('[formaction], [formmethod], [formtarget]'));
    const baseTarget = document.querySelector('base[target]');
    if (associated.some(e => e.form === form) || form.target || (baseTarget && baseTarget.getAttribute('target'))) return false;
    const controls = (name) => Array.from(form.elements).filter(e => e.name === name);
    const type = controls('type'), event = controls('_eventId'), execution = controls('execution');
    if (type.length !== 1 || type[0].value !== 'username_password' || event.length !== 1 ||
        event[0].value !== 'submit' || execution.length !== 1 ||
        !/^[^\\s\\x00-\\x1f\\x7f]{1,65536}$/.test(execution[0].value)) return false;
    const action = new URL(form.getAttribute('action') || location.href, document.baseURI);
    const actionServices = action.searchParams.getAll('service');
    if (action.protocol !== 'https:' || action.hostname !== 'cas.upc.edu.cn' ||
        (action.port && action.port !== '443') || action.username || action.password || action.hash ||
        action.pathname !== '/cas/login' || Array.from(action.searchParams.keys()).some(k => !['service', 'from', 'noAutoRedirect'].includes(k)) ||
        actionServices.length !== 1 || actionServices[0] !== expectedService ||
        ['from', 'noAutoRedirect'].some(k => action.searchParams.getAll(k).length > 1) ||
        (action.searchParams.has('from') && action.searchParams.get('from') !== 'wap') ||
        (action.searchParams.has('noAutoRedirect') && action.searchParams.get('noAutoRedirect') !== '1')) return false;
    // Text and password inputs strip CR/LF; refuse before changing either control.
    if (/[\\r\\n]/.test(username) || /[\\r\\n]/.test(password)) return false;
    const previousUser = user.value, previousPass = pass.value;
    user.value = username; pass.value = password;
    if (user.value !== username || pass.value !== password) {
        user.value = previousUser; pass.value = previousPass;
        return false;
    }
    user.dispatchEvent(new Event('input', {bubbles: true}));
    pass.dispatchEvent(new Event('input', {bubbles: true}));
    return true;
    """
}
