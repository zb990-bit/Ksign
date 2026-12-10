//
//  ServerView.swift
//  Feather
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleViews

struct ServerView: View {
	@Environment(\.scenePhase) private var _scenePhase
	// 默认：国内服务器 + 仅 localhost（首次无键时 AppStorage 默认值生效；已有用户见 FeatherApp 迁移）
	@AppStorage("Feather.ipFix") private var _ipFix: Bool = true
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 2
	@State private var _trustProfile: TrustProfile?
	@State private var _preparingTrustProfile = false
	@State private var _trustStatus: LocalInstallCertificateManager.TrustStatus?
	@State private var _trustCheckRevision = 0
	@State private var _overseasMs: Int?
	@State private var _domesticMs: Int?
	@State private var _probing = false
	
	/// 0 完全本地 / 1 国外服务器（原半本地）/ 2 国内服务器（i.kyzsalist.cn）
	private let _serverMethods: [String] = [
		.localized("Fully Local"),
		.localized("Overseas Server"),
		.localized("Domestic Server"),
	]
	
	private struct TrustProfile: Identifiable {
		let url: URL
		var id: URL { url }
	}

	private struct TrustCheckRequest: Equatable {
		let shouldCheck: Bool
		let revision: Int
	}
	
	var body: some View {
		NBList(.localized("Installation")) {
			Section {
				// 单行：左标题 | 右「服务器名 + 延迟」不换行；延迟 fixedSize，名称可缩放，避免低系统裁成「国...349...」
				HStack(spacing: 8) {
					Label(.localized("Installation Type"), systemImage: "server.rack")
						.lineLimit(1)
						.minimumScaleFactor(0.65)
						.layoutPriority(0)
					Spacer(minLength: 6)
					Menu {
						Picker("", selection: $_serverMethod) {
							ForEach(_serverMethods.indices, id: \.self) { index in
								Text(_menuOptionText(for: index)).tag(index)
							}
						}
					} label: {
						HStack(spacing: 5) {
							_serverSummaryText(
								title: _serverMethods[_serverMethod],
								ms: _serverMethod == 0 ? nil : _latency(for: _serverMethod)
							)
							// 右侧文案整体略向左收，避免贴边（高低系统一致）
							.padding(.trailing, 6)
							if _serverMethod != 0 {
								if _latency(for: _serverMethod) == nil, _probing {
									ProgressView()
										.scaleEffect(0.7)
								}
							}
							Image(systemName: "arrowtriangle.up.arrowtriangle.down")
								.font(.caption2.weight(.semibold))
								.foregroundStyle(.secondary)
						}
					}
					.layoutPriority(3)
				}
				
				Toggle(.localized("Only use localhost address"), systemImage: "network", isOn: $_ipFix)
					.disabled(_serverMethod != 1 && _serverMethod != 2)
			} footer: {
				Text(.localized("Changes apply to the next install. No app restart required."))
			}
			
			if _serverMethod == 0 {
				_localTrustSection
			}
		}
		.sheet(item: $_trustProfile, onDismiss: _dismissTrustProfileSheet) { profile in
			UDIDSafariView(url: profile.url) {
				_trustProfile = nil
			}
			.ignoresSafeArea()
		}
		.onAppear(perform: _refreshLatencies)
		.task(id: TrustCheckRequest(shouldCheck: _serverMethod == 0 && _scenePhase == .active, revision: _trustCheckRevision)) {
			await _refreshTrustStatus()
		}
	}

	private var _localTrustSection: some View {
		Section {
			switch _trustStatus {
			case .trusted:
				Label(.localized("Local Certificate Trusted"), systemImage: "checkmark.shield.fill")
					.foregroundStyle(.green)
			case .untrusted:
				Button(.localized("Install & Trust Local Certificate"), systemImage: "checkmark.shield") {
					_presentLocalTrustProfile()
				}
				.disabled(_preparingTrustProfile)
			case .unavailable:
				Label(.localized("Unable to Verify Local Certificate"), systemImage: "exclamationmark.shield")
				Button(.localized("Check Certificate Again"), systemImage: "arrow.clockwise") {
					_trustCheckRevision += 1
				}
			case nil:
				HStack {
					Text(.localized("Checking Local Certificate…"))
					Spacer()
					ProgressView()
						.accessibilityHidden(true)
				}
			}
		} footer: {
			if _trustStatus == .untrusted {
				Text(.localized("Fully Local uses playablesign.localhost. Install the signed profile, then enable full trust in Settings → General → About → Certificate Trust Settings."))
			}
		}
	}

	@MainActor
	private func _refreshTrustStatus() async {
		guard !Task.isCancelled else { return }
		_trustStatus = nil
		guard _serverMethod == 0, _scenePhase == .active else { return }

		let status = await LocalInstallCertificateManager.checkSystemTrust()
		guard !Task.isCancelled, _serverMethod == 0, _scenePhase == .active else { return }
		_trustStatus = status
	}
	
	private func _menuOptionText(for index: Int) -> String {
		let title = _serverMethods[index]
		let ms: Int? = index == 0 ? nil : (index == 1 ? _overseasMs : _domesticMs)
		if let ms {
			return "\(title) \(_formatMs(ms))"
		}
		return title
	}
	
	@ViewBuilder
	private func _serverSummaryText(title: String, ms: Int?) -> some View {
		if let ms {
			(
				Text(title)
					.foregroundColor(.secondary)
				+ Text(" \(_formatMs(ms))")
					.foregroundColor(_latencyColor(ms))
			)
			.font(.subheadline.monospacedDigit().weight(.semibold))
			.lineLimit(1)
			.minimumScaleFactor(0.92)
			.fixedSize(horizontal: true, vertical: false)
		} else {
			Text(title)
				.foregroundStyle(.secondary)
				.font(.subheadline.weight(.semibold))
				.lineLimit(1)
				.minimumScaleFactor(0.92)
				.fixedSize(horizontal: true, vertical: false)
		}
	}
	
	private func _formatMs(_ ms: Int) -> String {
		let n = ms as NSNumber
		let s = NumberFormatter.localizedString(from: n, number: .decimal)
		return "\(s)ms"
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
		guard !_preparingTrustProfile else { return }
		_preparingTrustProfile = true
		LocalInstallCertificateManager.prepareTrustProfileURL { url in
			_preparingTrustProfile = false
			guard _serverMethod == 0 else {
				LocalInstallCertificateManager.stopTrustProfileServer()
				return
			}
			guard let url else {
				UIAlertController.showAlertWithOk(
					title: .localized("SSL Certificates"),
					message: .localized("Failed to prepare local certificate.")
				)
				return
			}
			_trustProfile = TrustProfile(url: url)
		}
	}
	
	private func _dismissTrustProfileSheet() {
		LocalInstallCertificateManager.stopTrustProfileServer()
		_trustCheckRevision += 1
	}
}
