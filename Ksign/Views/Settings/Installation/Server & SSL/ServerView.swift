//
//  ServerView.swift
//  Feather
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleJSON
import NimbleViews

struct ServerView: View {
	// 默认：国内服务器 + 仅 localhost（首次无键时 AppStorage 默认值生效；已有用户见 FeatherApp 迁移）
	@AppStorage("Feather.ipFix") private var _ipFix: Bool = true
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 2
	@State private var _trustProfileURL: URL?
	
	/// 0 完全本地 / 1 国外服务器（原半本地）/ 2 国内服务器（i.kyzsalist.cn）
	private let _serverMethods: [String] = [
		.localized("Fully Local"),
		.localized("Overseas Server"),
		.localized("Domestic Server"),
	]
	
	private let _dataService = NBFetchService()
	private let _serverPackUrl = "https://backloop.dev/pack.json"
	
	var body: some View {
		Group {
			Section {
				Picker(.localized("Installation Type"), systemImage: "server.rack", selection: $_serverMethod) {
					ForEach(_serverMethods.indices, id: \.self) { index in
						Text(_serverMethods[index]).tag(index)
					}
				}
				Toggle(.localized("Only use localhost address"), systemImage: "network", isOn: $_ipFix)
					.disabled(_serverMethod != 1 && _serverMethod != 2)
			} footer: {
				Text(.localized("Changes apply to the next install. No app restart required."))
			}
			
			if _serverMethod == 0 {
				Section {
					Button(.localized("Install & Trust Local Certificate"), systemImage: "checkmark.shield") {
						_presentLocalTrustProfile()
					}
				} footer: {
					Text(.localized("Fully Local uses playablesign.localhost. Install the signed profile, then enable full trust in Settings → General → About → Certificate Trust Settings."))
				}
			} else {
				Section {
					Button(.localized("Update SSL Certificates"), systemImage: "arrow.down.doc") {
						FR.downloadSSLCertificates(from: _serverPackUrl) { success in
							if !success {
								DispatchQueue.main.async {
									UIAlertController.showAlertWithOk(
										title: .localized("SSL Certificates"),
										message: .localized("Failed to download, check your internet connection and try again.")
									)
								}
							}
						}
					}
				}
			}
		}
		// 应用内 Safari（与获取 UDID 相同），不跳出到外部浏览器
		.sheet(isPresented: Binding(
			get: { _trustProfileURL != nil },
			set: { if !$0 { _dismissTrustProfileSheet() } }
		)) {
			if let url = _trustProfileURL {
				UDIDSafariView(url: url) {
					_dismissTrustProfileSheet()
				}
				.ignoresSafeArea()
			}
		}
		// 安装类型切换即时生效：下次安装会按新配置起服务，无需重启 App
		.onAppear {
			if _serverMethod == 0 {
				_ = LocalInstallCertificateManager.ensureInstalled()
			}
		}
		.onChange(of: _serverMethod) { method in
			if method == 0 {
				_ = LocalInstallCertificateManager.ensureInstalled()
			}
		}
	}
	
	private func _presentLocalTrustProfile() {
		// 先清空再 present，避免同一会话里 sheet 不刷新
		_trustProfileURL = nil
		LocalInstallCertificateManager.prepareTrustProfileURL { url in
			guard let url else {
				UIAlertController.showAlertWithOk(
					title: .localized("SSL Certificates"),
					message: .localized("Failed to prepare local certificate.")
				)
				return
			}
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
				_trustProfileURL = url
			}
		}
	}
	
	private func _dismissTrustProfileSheet() {
		guard _trustProfileURL != nil else { return }
		_trustProfileURL = nil
		LocalInstallCertificateManager.stopTrustProfileServer()
		UIAlertController.showAlertWithOk(
			title: .localized("SSL Certificates"),
			message: .localized("After installing the profile, open Settings → General → About → Certificate Trust Settings and enable full trust for the local install certificate.")
		)
	}
}
