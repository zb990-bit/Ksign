//
//  WebViewContainer.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import WebKit

struct WebViewContainer: UIViewRepresentable {
    var url: URL
    var packageTaskID: String? = nil
    /// 已开始走 DownloadManager（下载页可显示进度）时回调，用于关闭浏览器
    var onDownloadStarted: (() -> Void)? = nil
    var onShareResolutionChanged: ((Bool) -> Void)? = nil

    func makeCoordinator() -> WebViewCoordinator {
        WebViewCoordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.processPool = WKProcessPool()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: WebViewCoordinator) {
        coordinator.invalidate()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.stopLoading()
    }

    /// 非 IPA 附件直接保存到 Downloads。
    func downloadDetectedFile(_ url: URL, suggestedFileName: String?) {
        var filename = suggestedFileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if filename.isEmpty {
            filename = url.lastPathComponent
        }
        if filename.isEmpty || filename == "/" {
            filename = "download.bin"
        }
        // 去掉 Content-Disposition 可能带的路径成分
        filename = (filename as NSString).lastPathComponent

        // 同步 WebView Cookie，网盘登录态才能带到 URLSession 下载
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            for cookie in cookies {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
            DispatchQueue.main.async {
                IPADownloadManager.shared.startDownload(url: url, filename: filename)
                self.onDownloadStarted?()
            }
        }
    }

    func beginLibraryDownload(from url: URL, shareRetry: ShareDownloadRetry?) {
        let id = packageTaskID ?? "FeatherManualDownload_\(UUID().uuidString)"
        _ = DownloadManager.shared.startDownload(from: url, id: id, shareRetry: shareRetry)
        onDownloadStarted?()
    }
}
