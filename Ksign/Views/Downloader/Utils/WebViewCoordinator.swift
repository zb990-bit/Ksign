//
//  WebViewCoordinator.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import WebKit

class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    var parent: WebViewContainer
    private let shareRetry: ShareDownloadRetry?
    private var isActive = true
    private var handedOffPackage = false
    private var isResolvingShare = false
    private var isPreparingPackage = false

    init(_ parent: WebViewContainer) {
        self.parent = parent
        shareRetry = ShareDownloadRetry(shareURL: parent.url, resolve: SharePagePackageResolver.resolve)
        super.init()
    }

    func invalidate() {
        isActive = false
        if !handedOffPackage { shareRetry?.cancel() }
    }

    private var canHandleNavigation: Bool {
        isActive && !handedOffPackage && !isResolvingShare && !isPreparingPackage
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard canHandleNavigation else {
            decisionHandler(.cancel)
            return
        }
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        if (shareRetry == nil || navigationAction.targetFrame?.isMainFrame != false),
           handleSpecialURL(url, in: webView) {
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        guard canHandleNavigation else {
            decisionHandler(.cancel)
            return
        }
        let response = navigationResponse.response
        let mime = (response.mimeType ?? "").lowercased()
        if shareRetry != nil, let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            decisionHandler(.allow)
            return
        }
        // 页面本身始终放行；不可展示的 MIME（zip 等）若 .allow 会触发「帧框加载已中断」
        if mime.hasPrefix("text/html") || mime.hasPrefix("application/xhtml") {
            decisionHandler(.allow)
            return
        }

        let isSharePackage = shareRetry != nil && navigationResponse.isForMainFrame
            && SharePagePackageResolver.packageURL(from: response) != nil
        let shouldDownload = isSharePackage || !navigationResponse.canShowMIMEType
            || IPADownloadManager.shouldDownloadHTTPResponse(response)

        guard shouldDownload, let url = response.url else {
            decisionHandler(.allow)
            return
        }

        if isSharePackage || (shareRetry == nil && IPADownloadManager.isIPAFile(url)) {
            beginPackageDownload(from: url, in: webView)
        } else if shareRetry == nil || navigationResponse.isForMainFrame {
            if shareRetry != nil, !ShareDownloadRetry.isSecure(url) {
                DownloadManager.showInsecureShareDownload()
            } else {
                parent.downloadDetectedFile(url, suggestedFileName: response.suggestedFilename)
            }
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error, in: webView)
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if canHandleNavigation, let url = navigationAction.request.url {
            if handleSpecialURL(url, in: webView) {
                return nil
            }
            webView.load(navigationAction.request)
        }
        return nil
    }

    private func handleSpecialURL(_ url: URL, in webView: WKWebView) -> Bool {
        if url.scheme?.lowercased() == "itms-services" {
            isPreparingPackage = true
            IPADownloadManager.resolveITMSIPAURL(url) { [weak self, weak webView] result in
                DispatchQueue.main.async {
                    guard let self, let webView, self.isActive else { return }
                    self.isPreparingPackage = false
                    switch result {
                    case .success(let ipaURL):
                        self.beginPackageDownload(from: ipaURL, in: webView)
                    case .failure(let error):
                        self.handleNavigationError(error, in: webView)
                    }
                }
            }
            return true
        }

        // 仅拦截 IPA 直链；zip 等可能是网盘预览页（同扩展名返回 HTML），
        // 真正文件下载改由 decidePolicyFor navigationResponse 按 MIME 判断。
        if url != shareRetry?.shareURL, IPADownloadManager.isIPAFile(url) {
            beginPackageDownload(from: url, in: webView)
            return true
        }
        if shareRetry != nil, url.scheme?.lowercased() == "http" {
            DownloadManager.showInsecureShareDownload()
            return true
        }

        return false
    }

    private func beginPackageDownload(from url: URL, in webView: WKWebView, cookiesSynced: Bool = false) {
        guard canHandleNavigation else { return }
        if shareRetry != nil, !ShareDownloadRetry.isSecure(url) {
            DownloadManager.showInsecureShareDownload()
            return
        }
        if shareRetry != nil, !cookiesSynced {
            isPreparingPackage = true
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
                guard let self, let webView, self.isActive else { return }
                self.isPreparingPackage = false
                cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
                self.beginPackageDownload(from: url, in: webView, cookiesSynced: true)
            }
            return
        }
        handedOffPackage = true
        parent.beginLibraryDownload(from: url, shareRetry: shareRetry)
    }

    private func handleNavigationError(_ error: Error, in webView: WKWebView) {
        guard canHandleNavigation else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKitErrorDomain 102: Frame load interrupted（主动 cancel 下载时常伴随）
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }

        if let shareRetry, ShareDownloadRetry.isCertificateFailure(nsError) {
            let started = shareRetry.retry(error: nsError, failedURL: webView.url) { [weak self, weak webView] candidate in
                guard let self, let webView, self.isActive else { return }
                self.isResolvingShare = false
                self.parent.onShareResolutionChanged?(false)
                if let candidate {
                    self.beginPackageDownload(from: candidate, in: webView, cookiesSynced: true)
                } else {
                    DownloadManager.showShareRetryFailure()
                }
            }
            if started {
                isResolvingShare = true
                parent.onShareResolutionChanged?(true)
                return
            }
            if shareRetry.hasRetried {
                DownloadManager.showShareRetryFailure()
                return
            }
        }
        UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
    }
}
