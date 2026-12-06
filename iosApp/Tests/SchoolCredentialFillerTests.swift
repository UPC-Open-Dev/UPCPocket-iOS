import XCTest
import WebKit
@testable import UPCPocket

@MainActor
final class SchoolCredentialFillerTests: XCTestCase {
    private let url = URL(string: "https://cas.upc.edu.cn/cas/login?service=https%3A%2F%2Ffixture.invalid%2Fcallback")!
    private let service = "https://fixture.invalid/callback"
    private let validForm = "<form method='post'><input name='type' value='username_password'><input name='_eventId' value='submit'><input name='execution' value='fixture'><input name='username'><input name='password' type='password'></form>"

    func testURLPolicyRejectsUnexpectedAndAmbiguousSources() {
        XCTAssertEqual(SchoolCredentialFiller.service(in: url), service)
        for text in ["http://cas.upc.edu.cn/cas/login?service=x", "https://cas.upc.edu.cn.evil.invalid/cas/login?service=x", "https://cas.upc.edu.cn/cas/login?service=x&service=y", "https://cas.upc.edu.cn/cas/login-mobile.html?service=x", "https://cas.upc.edu.cn:444/cas/login?service=x"] {
            XCTAssertNil(SchoolCredentialFiller.service(in: URL(string: text)!))
        }
    }

    func testOnlyKnownTimetableServicesAreEquivalent() {
        let plain = "https://app.upc.edu.cn/a_upc/api/cas/login?redirect=https://app.upc.edu.cn/site/weekschedule/index"
        let encoded = "https://app.upc.edu.cn/a_upc/api/cas/login?redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fweekschedule%2Findex"
        XCTAssertTrue(SchoolCredentialFiller.servicesMatch(plain, encoded))
        XCTAssertFalse(SchoolCredentialFiller.servicesMatch(plain, encoded + "&other=1"))
        XCTAssertFalse(SchoolCredentialFiller.servicesMatch(plain, service))
        XCTAssertTrue(SchoolCredentialFiller.servicesMatch(service, service))
    }

    func testTimetableServiceSerializationsFillWithMatchingAction() async throws {
        let plain = "https://app.upc.edu.cn/a_upc/api/cas/login?redirect=https://app.upc.edu.cn/site/weekschedule/index"
        let encoded = "https://app.upc.edu.cn/a_upc/api/cas/login?redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fweekschedule%2Findex"
        for (current, expected) in [(plain, encoded), (encoded, plain)] {
            var parts = URLComponents(string: "https://cas.upc.edu.cn/cas/login")!
            parts.queryItems = [URLQueryItem(name: "service", value: current)]
            let currentURL = try XCTUnwrap(parts.url)
            let web = try await page(validForm, url: currentURL)
            let filled = try await run(web, expectedService: expected, currentURL: currentURL)
            XCTAssertTrue(filled)
        }
    }

    func testInputHandlerResetOrReplacementCannotReportSuccess() async throws {
        for script in [
            "document.querySelector('[name=password]').addEventListener('input', e => { e.target.value = ''; });",
            "document.querySelector('[name=password]').addEventListener('input', e => { e.target.replaceWith(e.target.cloneNode()); });"
        ] {
            let web = try await page(validForm)
            _ = try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
            let filled = try await run(web)
            XCTAssertFalse(filled)
        }
    }

    func testDelayedInputChangesCannotReportSuccess() async throws {
        for script in [
            "document.querySelector('[name=password]').addEventListener('input', e => { setTimeout(() => { e.target.value = ''; }, 0); });",
            "document.querySelector('[name=password]').addEventListener('input', e => { setTimeout(() => { e.target.replaceWith(e.target.cloneNode()); }, 0); });",
            "document.querySelector('[name=password]').addEventListener('input', e => { setTimeout(() => { const p = e.target, form = p.parentNode; form.removeChild(p); form.appendChild(p); }, 0); });",
            "document.querySelector('[name=password]').addEventListener('input', () => { setTimeout(() => { document.forms[0].action = 'https://evil.invalid/'; }, 0); });"
        ] {
            let web = try await page(validForm)
            _ = try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
            let filled = try await run(web)
            XCTAssertFalse(filled)
        }
    }

    func testValidFormAndSpecialCharactersWithoutSubmit() async throws {
        let web = try await page(validForm)
        _ = try await web.callAsyncJavaScript("document.querySelector('[name=execution]').value = 'x'.repeat(4097)", arguments: [:], in: nil, contentWorld: .page)
        let result = try await run(web, username: "合成'\"<>&", password: "p'\"\\<&")
        XCTAssertTrue(result)
        let values = try await web.callAsyncJavaScript("return [document.querySelector('[name=username]').value, document.querySelector('[name=password]').value, location.href]", arguments: [:], in: nil, contentWorld: .page) as? [String]
        XCTAssertEqual(values, ["合成'\"<>&", "p'\"\\<&", url.absoluteString])
        _ = try await web.callAsyncJavaScript("document.querySelector('[name=execution]').value = 'x'.repeat(65537)", arguments: [:], in: nil, contentWorld: .page)
        let tooLong = try await run(web, username: "changed", password: "changed")
        XCTAssertFalse(tooLong)
        let unchanged = try await web.callAsyncJavaScript("return [document.querySelector('[name=username]').value, document.querySelector('[name=password]').value]", arguments: [:], in: nil, contentWorld: .page) as? [String]
        XCTAssertEqual(unchanged, ["合成'\"<>&", "p'\"\\<&"])
    }

    func testRejectsDifferentServiceAndUnknownFormsWithoutWrites() async throws {
        let forms = [
            validForm.replacingOccurrences(of: "<form method='post'>", with: "<form method='post' action='https://evil.invalid/cas/login'>"),
            validForm.replacingOccurrences(of: "<form method='post'>", with: "<form method='post' action='/cas/login?service=other'>"),
            validForm.replacingOccurrences(of: "<input name='username'>", with: "<input name='username'><input name='username'>"),
            validForm.replacingOccurrences(of: "method='post'", with: "method='get'"),
            validForm.replacingOccurrences(of: "type='password'", with: "type='password' disabled"),
            validForm.replacingOccurrences(of: "</form>", with: "<input type='password' name='other'></form>"),
            validForm.replacingOccurrences(of: "value='username_password'", with: "value='unknown'"),
            validForm.replacingOccurrences(of: "<input name='execution' value='fixture'>", with: ""),
            validForm.replacingOccurrences(of: "<input name='username'>", with: "<input name='username' style='display:none'>"),
            validForm.replacingOccurrences(of: "type='password'", with: "type='password' style='visibility:hidden'"),
            validForm.replacingOccurrences(of: "<form method='post'>", with: "<form id='auth' method='post'>") + "<button form='auth' formaction='https://evil.invalid/'>提交</button>",
            validForm.replacingOccurrences(of: "<form method='post'>", with: "<form id='auth' method='post'>") + "<input type='image' form='auth' formaction='https://evil.invalid/'>",
            "<base target='_blank'>" + validForm,
            "<base href='https://evil.invalid/'>" + validForm.replacingOccurrences(of: "<form method='post'>", with: "<form method='post' action='/cas/login?service=https%3A%2F%2Ffixture.invalid%2Fcallback'>")
        ]
        for form in forms {
            let web = try await page(form)
            let filled = try await run(web)
            XCTAssertFalse(filled)
            let value = try await web.callAsyncJavaScript("return document.querySelector('[name=username]').value", arguments: [:], in: nil, contentWorld: .page) as? String
            XCTAssertEqual(value, "")
        }
        let web = try await page(validForm)
        let mismatched = try await run(web, expectedService: "https://other.invalid/")
        XCTAssertFalse(mismatched)
        // A rejected fill leaves the controls editable for manual login.
        let manual = try await web.callAsyncJavaScript("document.querySelector('[name=username]').value = 'manual'; return document.querySelector('[name=username]').value", arguments: [:], in: nil, contentWorld: .page) as? String
        XCTAssertEqual(manual, "manual")
    }

    func testNewlinesAreRejectedWithoutChangesOrEvents() async throws {
        for (username, password) in [("new\nname", "valid"), ("valid", "new\rpassword"), ("valid", "new\npassword")] {
            let web = try await page(validForm)
            _ = try await web.callAsyncJavaScript("""
                const u = document.querySelector('[name=username]'), p = document.querySelector('[name=password]');
                u.value = 'oldUser'; p.value = 'oldPass'; document.body.dataset.events = '0';
                for (const e of [u, p]) e.addEventListener('input', () => { document.body.dataset.events = String(Number(document.body.dataset.events) + 1); });
                """, arguments: [:], in: nil, contentWorld: .page)
            let filled = try await run(web, username: username, password: password)
            XCTAssertFalse(filled)
            let state = try await web.callAsyncJavaScript("return [document.querySelector('[name=username]').value, document.querySelector('[name=password]').value, document.body.dataset.events]", arguments: [:], in: nil, contentWorld: .page) as? [String]
            XCTAssertEqual(state, ["oldUser", "oldPass", "0"])
        }
    }

    private func page(_ html: String, url: URL? = nil) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 600), configuration: configuration)
        let observer = NavigationObserver()
        web.navigationDelegate = observer
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            observer.continuation = continuation
            web.loadSimulatedRequest(URLRequest(url: url ?? self.url), responseHTML: "<html><body>\(html)</body></html>")
        }
        web.navigationDelegate = nil
        return web
    }

    private func run(_ web: WKWebView, username: String = "fixture", password: String = "fixture", expectedService: String? = nil, currentURL: URL? = nil) async throws -> Bool {
        let result = try await web.callAsyncJavaScript(SchoolCredentialFiller.script,
            arguments: ["expectedURL": (currentURL ?? url).absoluteString, "expectedService": expectedService ?? service,
                        "username": username, "password": password], in: nil,
            contentWorld: .world(name: "SchoolCredentialFill"))
        return result as? Bool == true
    }
}

@MainActor
private final class NavigationObserver: NSObject, WKNavigationDelegate {
    var continuation: CheckedContinuation<Void, Error>?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { continuation?.resume(); continuation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { continuation?.resume(throwing: error); continuation = nil }
}
