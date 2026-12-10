import Foundation
import WebKit

/// Resolve redirects and JavaScript in a WebView that is never added to the view hierarchy.
/// The new IPA is handed back to URLSession, which still performs standard TLS validation.
final class SharePagePackageResolver: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let shareURL: URL
    private let webView: WKWebView
    private var completion: ((Result<URL, Error>) -> Void)?
    private var timeoutWork: DispatchWorkItem?
    private var isCapturing = false
    private var latestMainFrameURL: URL?
    private var manifestSession: URLSession?

    static func resolve(_ url: URL, timeout: TimeInterval, completion: @escaping (Result<URL, Error>) -> Void) -> (() -> Void) {
        let resolver = SharePagePackageResolver(url: url, timeout: timeout, completion: completion)
        return { resolver.finish(.failure(URLError(.cancelled)), notify: false) }
    }

    private init(url: URL, timeout: TimeInterval, completion: @escaping (Result<URL, Error>) -> Void) {
        shareURL = url
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.completion = completion
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure(URLError(.timedOut))) }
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
        guard completion != nil, !isCapturing, let url = navigationAction.request.url,
              (navigationAction.request.httpMethod ?? "GET") == "GET" else {
            decisionHandler(.cancel)
            return
        }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame != false
        if isMainFrame, interceptPackage(url) {
            decisionHandler(.cancel)
            return
        }
        guard ShareDownloadRetry.isSecure(url) else {
            decisionHandler(.cancel)
            if isMainFrame, url.scheme?.lowercased() == "http" {
                finish(.failure(URLError(.secureConnectionFailed)))
            }
            return
        }
        if isMainFrame { latestMainFrameURL = url }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let response = navigationResponse.response
        guard completion != nil, !isCapturing, let url = response.url, ShareDownloadRetry.isSecure(url) else {
            decisionHandler(.cancel)
            return
        }
        if navigationResponse.isForMainFrame, let packageURL = Self.packageURL(from: response) {
            capture { [weak self] in self?.finish(.success(packageURL)) }
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard completion != nil, !isCapturing, let url = navigationAction.request.url,
              (navigationAction.request.httpMethod ?? "GET") == "GET",
              !interceptPackage(url), ShareDownloadRetry.isSecure(url) else { return nil }
        webView.load(navigationAction.request)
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
        guard !isCapturing, !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) else { return }
        var metadata = error.userInfo
        if metadata[NSURLErrorFailingURLErrorKey] == nil,
           metadata[NSURLErrorFailingURLStringErrorKey] == nil {
            metadata[NSURLErrorFailingURLErrorKey] = latestMainFrameURL
        }
        finish(.failure(NSError(domain: error.domain, code: error.code, userInfo: metadata)))
    }

    private func interceptPackage(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "itms-services" {
            capture { [weak self] in self?.resolveManifest(url) }
            return true
        }
        if url != shareURL, ShareDownloadRetry.isSecure(url), IPADownloadManager.isIPAFile(url) {
            capture { [weak self] in self?.finish(.success(url)) }
            return true
        }
        return false
    }

    private func capture(_ next: @escaping () -> Void) {
        guard completion != nil, !isCapturing else { return }
        isCapturing = true
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, self.completion != nil else { return }
            cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
            next()
        }
    }

    private func resolveManifest(_ url: URL) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = .shared
        let session = URLSession(configuration: config, delegate: HTTPSManifestRedirects(), delegateQueue: nil)
        manifestSession = session
        IPADownloadManager.resolveITMSIPAURL(url, session: session, requireHTTPS: true) { [weak self] result in
            DispatchQueue.main.async { [weak self] in self?.finish(result) }
        }
    }

    private func finish(_ result: Result<URL, Error>, notify: Bool = true) {
        guard let completion else { return }
        self.completion = nil
        timeoutWork?.cancel()
        timeoutWork = nil
        manifestSession?.invalidateAndCancel()
        manifestSession = nil
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        if notify { completion(result) }
    }
}

private final class HTTPSManifestRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(ShareDownloadRetry.isSecure) == true ? request : nil)
    }
}
