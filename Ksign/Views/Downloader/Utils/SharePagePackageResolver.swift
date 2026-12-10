import Foundation
import WebKit

/// Reopen the original share page so HTTP redirects and JavaScript use the normal WebKit path.
/// The new IPA is handed back to URLSession, which still performs standard TLS validation.
final class SharePagePackageResolver: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let shareURL: URL
    private let webView: WKWebView
    private var completion: ((URL?) -> Void)?
    private var timeoutWork: DispatchWorkItem?
    private var isCapturing = false

    static func resolve(_ url: URL, timeout: TimeInterval, completion: @escaping (URL?) -> Void) -> (() -> Void) {
        let resolver = SharePagePackageResolver(url: url, timeout: timeout, completion: completion)
        return { resolver.finish(nil, notify: false) }
    }

    private init(url: URL, timeout: TimeInterval, completion: @escaping (URL?) -> Void) {
        shareURL = url
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.completion = completion
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        let work = DispatchWorkItem { [weak self] in self?.finish(nil) }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout))
    }

    static func packageURL(from response: URLResponse) -> URL? {
        guard let url = response.url, let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        let mime = (response.mimeType ?? "").lowercased()
        guard !mime.hasPrefix("text/"), !mime.hasPrefix("application/xhtml"),
              !mime.hasPrefix("application/json") else { return nil }
        let extensionFromName = response.suggestedFilename.map { ($0 as NSString).pathExtension.lowercased() }
        if IPADownloadManager.isIPAFile(url)
            || extensionFromName == "ipa" || extensionFromName == "tipa"
            || mime == "application/x-ios-app" || mime == "application/vnd.iphone" {
            return url
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, ShareDownloadRetry.isSecure(url),
              navigationAction.request.httpMethod == "GET" else {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.targetFrame?.isMainFrame != false, url != shareURL,
           IPADownloadManager.isIPAFile(url) {
            decisionHandler(.cancel)
            capture(url)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let response = navigationResponse.response
        guard let url = response.url, ShareDownloadRetry.isSecure(url) else {
            decisionHandler(.cancel)
            return
        }
        if navigationResponse.isForMainFrame, Self.packageURL(from: response) != nil {
            decisionHandler(.cancel)
            capture(url)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, ShareDownloadRetry.isSecure(url),
           navigationAction.request.httpMethod == "GET" {
            if url != shareURL, IPADownloadManager.isIPAFile(url) {
                capture(url)
            } else {
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    private func handleNavigationFailure(_ error: Error) {
        let error = error as NSError
        if !isCapturing, !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) {
            finish(nil)
        }
    }

    private func capture(_ url: URL) {
        guard completion != nil, !isCapturing else { return }
        isCapturing = true
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, self.completion != nil else { return }
            cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
            self.finish(url)
        }
    }

    private func finish(_ url: URL?, notify: Bool = true) {
        guard let completion else { return }
        self.completion = nil
        timeoutWork?.cancel()
        timeoutWork = nil
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        if notify { completion(url) }
    }
}
