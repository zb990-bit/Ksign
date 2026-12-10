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
    /// 主动拦截下载后，忽略随后可能出现的「帧框加载已中断」
    private var suppressNextFrameInterrupted = false

    init(_ parent: WebViewContainer) {
        self.parent = parent
        super.init()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        if handleSpecialURL(url) {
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
        let response = navigationResponse.response
        let mime = (response.mimeType ?? "").lowercased()
        // 页面本身始终放行；不可展示的 MIME（zip 等）若 .allow 会触发「帧框加载已中断」
        if mime.hasPrefix("text/html") || mime.hasPrefix("application/xhtml") {
            decisionHandler(.allow)
            return
        }

        let shouldDownload = !navigationResponse.canShowMIMEType
            || IPADownloadManager.shouldDownloadHTTPResponse(response)

        guard shouldDownload, let url = response.url else {
            decisionHandler(.allow)
            return
        }

        suppressNextFrameInterrupted = true
        parent.downloadDetectedFile(url, suggestedFileName: response.suggestedFilename)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if handleSpecialURL(url) {
                return nil
            }
            webView.load(navigationAction.request)
        }
        return nil
    }

    private func handleSpecialURL(_ url: URL) -> Bool {
        if url.scheme == "itms-services" {
            parent.handleITMSURL(url)
            return true
        }

        // 仅拦截 IPA 直链；zip 等可能是网盘预览页（同扩展名返回 HTML），
        // 真正文件下载改由 decidePolicyFor navigationResponse 按 MIME 判断。
        if IPADownloadManager.isIPAFile(url) {
            suppressNextFrameInterrupted = true
            parent.downloadDetectedFile(url, suggestedFileName: nil)
            return true
        }

        return false
    }

    private func handleNavigationError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKitErrorDomain 102: Frame load interrupted（主动 cancel 下载时常伴随）
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            if suppressNextFrameInterrupted {
                suppressNextFrameInterrupted = false
                return
            }
            return
        }

        UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
    }
}
