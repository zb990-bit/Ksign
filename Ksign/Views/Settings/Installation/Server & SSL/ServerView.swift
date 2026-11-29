//
//  ServerView.swift
//  Feather
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleViews

struct ServerView: View {
	// 默认：国内服务器 + 仅 localhost（首次无键时 AppStorage 默认值生效；已有用户见 FeatherApp 迁移）
	@AppStorage("Feather.ipFix") private var _ipFix: Bool = true
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 2
	@State private var _trustProfileURL: URL?
	@State private var _overseasMs: Int?
	@State private var _domesticMs: Int?
	@State private var _probing = false
	
	/// 0 完全本地 / 1 国外服务器（原半本地）/ 2 国内服务器（i.kyzsalist.cn）
	private let _serverMethods: [String] = [
		.localized("Fully Local"),
		.localized("Overseas Server"),
		.localized("Domestic Server"),
	]
	
	private let _serverPackUrl = "https://backloop.dev/pack.json"
	
	var body: some View {
		Group {
			Section {
				HStack {
					Label(.localized("Installation Type"), systemImage: "server.rack")
					Spacer(minLength: 8)
					Menu {
						ForEach(_serverMethods.indices, id: \.self) { index in
							Button {
								_serverMethod = index
							} label: {
								if index == 0 {
									_menuLabel(title: _serverMethods[index], ms: nil, selected: _serverMethod == index)
								} else {
									_menuLabel(
										title: _serverMethods[index],
										ms: index == 1 ? _overseasMs : _domesticMs,
										selected: _serverMethod == index
									)
								}
							}
						}
					} label: {
						HStack(spacing: 6) {
							Text(_serverMethods[_serverMethod])
							if _serverMethod != 0, let ms = _latency(for: _serverMethod) {
								Text("\(ms)ms")
									.font(.subheadline.monospacedDigit())
									.foregroundStyle(_latencyColor(ms))
							} else if _serverMethod != 0 && _probing {
								ProgressView()
									.controlSize(.mini)
							}
							// iOS 16 可用；勿用仅高版本才有的符号
							Image(systemName: "arrowtriangle.up.arrowtriangle.down")
								.font(.caption2.weight(.semibold))
						}
						.foregroundStyle(.secondary)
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
		.onAppear {
			if _serverMethod == 0 {
				_ = LocalInstallCertificateManager.ensureInstalled()
			}
			_refreshLatencies()
		}
		.onChange(of: _serverMethod) { method in
			if method == 0 {
				_ = LocalInstallCertificateManager.ensureInstalled()
			}
		}
	}
	
	@ViewBuilder
	private func _menuLabel(title: String, ms: Int?, selected: Bool) -> some View {
		if let ms {
			Text("\(selected ? "✓ " : "")\(title)  \(ms)ms")
		} else if selected {
			Label(title, systemImage: "checkmark")
		} else {
			Text(title)
		}
	}
	
	private func _latency(for method: Int) -> Int? {
		switch method {
		case 1: return _overseasMs
		case 2: return _domesticMs
		default: return nil
		}
	}
	
	private func _latencyColor(_ ms: Int) -> Color {
		switch ServerLatencyProbe.color(forMs: ms) {
		case .good: return .green
		case .ok: return .orange
		case .bad: return .red
		}
	}
	
	private func _refreshLatencies() {
		guard !_probing else { return }
		_probing = true
		Task {
			async let overseas = ServerLatencyProbe.measure(host: ServerLatencyProbe.overseasHost)
			async let domestic = ServerLatencyProbe.measure(host: ServerLatencyProbe.domesticHost)
			let (o, d) = await (overseas, domestic)
			await MainActor.run {
				_overseasMs = o
				_domesticMs = d
				_probing = false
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
