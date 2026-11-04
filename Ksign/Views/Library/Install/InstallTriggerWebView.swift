//
//  InstallTriggerWebView.swift
//  Ksign
//
//  Hidden in-app WKWebView that loads install HTML and triggers
//  itms-services — aligned with LCSign / 全能签 (no Safari, no openSensitiveURL).
//

import SwiftUI
import WebKit

struct InstallTriggerWebView: UIViewRepresentable {
	let html: String
	let baseURL: URL
	let isActive: Bool

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeUIView(context: Context) -> WKWebView {
		let config = WKWebViewConfiguration()
		config.preferences.javaScriptEnabled = true

		let webView = WKWebView(frame: .zero, configuration: config)
		webView.isOpaque = false
		webView.backgroundColor = .clear
		webView.isHidden = true
		webView.navigationDelegate = context.coordinator
		return webView
	}

	func updateUIView(_ webView: WKWebView, context: Context) {
		guard isActive else { return }
		guard !context.coordinator.didLoad else { return }
		context.coordinator.didLoad = true
		webView.loadHTMLString(html, baseURL: baseURL)
	}

	final class Coordinator: NSObject, WKNavigationDelegate {
		var didLoad = false

		func webView(
			_ webView: WKWebView,
			decidePolicyFor navigationAction: WKNavigationAction,
			decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
		) {
			guard let url = navigationAction.request.url else {
				decisionHandler(.allow)
				return
			}

			if url.scheme?.lowercased() == "itms-services" {
				// Do not present Safari. Hand the install URL to the system
				// the same way LCSign / 全能签 leave the webview path
				// (no LSApplicationWorkspace.openSensitiveURL).
				decisionHandler(.cancel)
				UIApplication.shared.open(url, options: [:], completionHandler: nil)
				return
			}

			decisionHandler(.allow)
		}

		func webView(
			_ webView: WKWebView,
			didReceive challenge: URLAuthenticationChallenge,
			completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
		) {
			if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
			   let trust = challenge.protectionSpace.serverTrust {
				completionHandler(.useCredential, URLCredential(trust: trust))
				return
			}
			completionHandler(.performDefaultHandling, nil)
		}
	}
}
