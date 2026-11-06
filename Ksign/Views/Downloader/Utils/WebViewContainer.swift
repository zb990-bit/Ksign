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

    func downloadDirectFile(_ url: URL) {
        beginLibraryDownload(from: url)
    }

    private func beginLibraryDownload(from url: URL) {
        let id = "FeatherManualDownload_\(UUID().uuidString)"
        _ = DownloadManager.shared.startDownload(from: url, id: id)
        onDownloadStarted?()
    }
}
