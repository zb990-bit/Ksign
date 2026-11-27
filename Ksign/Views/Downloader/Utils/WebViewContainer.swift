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
    /// 已开始走 DownloadManager（下载页可显示进度）时回调，用于关闭浏览器
    var onDownloadStarted: (() -> Void)? = nil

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

    func handleITMSURL(_ url: URL) {
        IPADownloadManager.resolveITMSIPAURL(url) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let ipaURL):
                    self.beginLibraryDownload(from: ipaURL)
                case .failure(let error):
                    UIAlertController.showAlertWithOk(
                        title: .localized("Error"),
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    /// 兼容旧调用：IPA 直链 → 资料库下载管线
    func downloadDirectFile(_ url: URL) {
        downloadDetectedFile(url, suggestedFileName: nil)
    }

    /// 页内检测到的可下载文件：IPA/TIPA 进资料库管线；其它进 Downloads 目录。
    func downloadDetectedFile(_ url: URL, suggestedFileName: String?) {
        if IPADownloadManager.isIPAFile(url) {
            beginLibraryDownload(from: url)
            return
        }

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

    private func beginLibraryDownload(from url: URL) {
        let id = "FeatherManualDownload_\(UUID().uuidString)"
        _ = DownloadManager.shared.startDownload(from: url, id: id)
        onDownloadStarted?()
    }
}
