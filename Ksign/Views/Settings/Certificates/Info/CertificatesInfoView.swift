//
//  CertificatesInfoView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews
import UIKit

// MARK: - View
struct CertificatesInfoView: View {
	@Environment(\.dismiss) var dismiss
	@State private var data: Certificate?
	@State private var p12Info: P12CertificateInfo?

	var cert: CertificatePair

	// MARK: Body
	var body: some View {
		NBNavigationView("证书详情", displayMode: .inline) {
			ScrollView {
				VStack(alignment: .leading, spacing: 14) {
					if let data {
						_headerCard(data: data)
						if let p12Info {
							_p12Section(p12Info)
						}
						_provisionSection(data: data)
						_entitlementsLink(data: data)
						_devicesSection(data: data)
					}
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
			}
			.background(Color(.systemGroupedBackground))
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
		.onAppear {
			let provision = Storage.shared.getProvisionFileDecoded(for: cert)
			data = provision
			p12Info = P12CertificateInfo.load(for: cert, provision: provision)
		}
	}
}

// MARK: - Extension: View
extension CertificatesInfoView {
	private func _headerCard(data: Certificate) -> some View {
		let expired = (cert.expiration ?? data.ExpirationDate).timeIntervalSinceNow <= 0
		let normal = !cert.revoked && !expired

		return HStack(alignment: .top, spacing: 12) {
			ZStack {
				Circle()
					.fill(normal ? Color.green.opacity(0.16) : Color.red.opacity(0.16))
				Image(systemName: normal ? "checkmark.seal.fill" : "xmark.seal.fill")
					.font(.system(size: 22, weight: .semibold))
					.foregroundStyle(normal ? Color.green : Color.red)
			}
			.frame(width: 48, height: 48)

			VStack(alignment: .leading, spacing: 6) {
				Text(_headerTitle(data: data))
					.font(.headline)
					.lineLimit(2)
				Text(data.TeamName)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)

				HStack(spacing: 6) {
					_badge(_statusText(expired: expired), tint: normal ? .green : .red)
					_badge(_provisionType(data), tint: .pink)
					if let generation = p12Info?.generationLabel {
						_badge(generation, tint: .blue)
					}
				}
			}
			Spacer(minLength: 0)
		}
		.padding(14)
		.background(
			Color(.secondarySystemGroupedBackground),
			in: RoundedRectangle(cornerRadius: 16, style: .continuous)
		)
	}

	private func _p12Section(_ info: P12CertificateInfo) -> some View {
		_card(title: "证书 (P12)", systemImage: "doc.text") {
			_row("Common Name", info.commonName)
			_row("Organization", info.organization)
			_row("OU", info.organizationalUnit)
			_row("UID / Team ID", info.userID)
			_row("Country", info.country)
			_row("Serial", info.serial)
			_row("SHA-1", info.sha1, copyValue: info.sha1)
			_row("Not Before", _dateText(info.notBefore))
			_row("Not After", _dateText(info.notAfter))
			_row("Issuer", info.issuer)
		}
	}

	private func _provisionSection(data: Certificate) -> some View {
		_card(title: "描述文件", systemImage: "doc.badge.gearshape") {
			_row("Name", data.Name)
			_row("App ID Name", data.AppIDName)
			_row("Bundle ID", _bundleID(data), copyValue: _bundleID(data))
			_row("Team", data.TeamName)
			_row("Team ID", data.TeamIdentifier.first ?? "")
			_row("Type", _provisionType(data))
			_row("UUID", data.UUID, copyValue: data.UUID)
			_row("Version", "\(data.Version)")
			_row("Creation", _dateText(data.CreationDate))
			_row("Expiration", _dateText(data.ExpirationDate))
			_row("Devices", _devicesSummary(data))
			if let ppq = data.PPQCheck {
				_row("PPQCheck", ppq ? "Yes" : "No")
			}
		}
	}

	@ViewBuilder
	private func _entitlementsLink(data: Certificate) -> some View {
		if let entitlements = data.Entitlements {
			NavigationLink {
				CertificatesInfoEntitlementView(entitlements: entitlements)
			} label: {
				HStack {
					Text("查看权限")
						.foregroundStyle(.primary)
					Spacer()
					Image(systemName: "chevron.right")
						.font(.caption.weight(.semibold))
						.foregroundStyle(.tertiary)
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 14)
				.background(
					Color(.secondarySystemGroupedBackground),
					in: RoundedRectangle(cornerRadius: 16, style: .continuous)
				)
			}
			.buttonStyle(.plain)
		}
	}

	@ViewBuilder
	private func _devicesSection(data: Certificate) -> some View {
		if let devices = data.ProvisionedDevices, !devices.isEmpty {
			_card(title: "设备 UDID（\(devices.count) 台）", systemImage: "iphone") {
				ForEach(devices, id: \.self) { udid in
					_row("", udid, copyValue: udid)
				}
			}
		}
	}

	private func _card<Content: View>(
		title: String,
		systemImage: String,
		@ViewBuilder content: () -> Content
	) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			Label(title, systemImage: systemImage)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(Color.accentColor)
			content()
		}
		.padding(14)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(
			Color(.secondarySystemGroupedBackground),
			in: RoundedRectangle(cornerRadius: 16, style: .continuous)
		)
	}

	private func _row(_ title: String, _ value: String, copyValue: String? = nil) -> some View {
		HStack(alignment: .top, spacing: 10) {
			if !title.isEmpty {
				Text(title)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.frame(width: 108, alignment: .leading)
			}
			Text(value.isEmpty ? "—" : value)
				.font(.subheadline.weight(.medium))
				.foregroundStyle(.primary)
				.frame(maxWidth: .infinity, alignment: .leading)
				.textSelection(.enabled)
			if let copyValue, !copyValue.isEmpty {
				Button {
					UIPasteboard.general.string = copyValue
				} label: {
					Image(systemName: "doc.on.doc")
						.font(.footnote.weight(.semibold))
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("复制")
			}
		}
	}

	private func _badge(_ text: String, tint: Color) -> some View {
		Text(text)
			.font(.caption2.weight(.semibold))
			.foregroundStyle(tint)
			.padding(.horizontal, 7)
			.padding(.vertical, 3)
			.background(tint.opacity(0.14), in: Capsule())
	}

	private func _headerTitle(data: Certificate) -> String {
		if let name = p12Info?.commonName, !name.isEmpty {
			return name
		}
		if !data.TeamName.isEmpty {
			return data.TeamName
		}
		return data.Name
	}

	private func _statusText(expired: Bool) -> String {
		if cert.revoked && expired { return "已过期 / 已吊销" }
		if cert.revoked { return "已吊销" }
		if expired { return "已过期" }
		return "有效"
	}

	private func _provisionType(_ data: Certificate) -> String {
		if data.ProvisionsAllDevices == true {
			return "Enterprise"
		}
		let debug = _boolEntitlement(data, key: "get-task-allow")
		if debug == true {
			return "Development"
		}
		if let devices = data.ProvisionedDevices, !devices.isEmpty {
			return "Ad Hoc"
		}
		return "App Store"
	}

	private func _bundleID(_ data: Certificate) -> String {
		guard let raw = data.Entitlements?["application-identifier"]?.value as? String, !raw.isEmpty else {
			return ""
		}
		if let dot = raw.firstIndex(of: ".") {
			return String(raw[raw.index(after: dot)...])
		}
		return raw
	}

	private func _devicesSummary(_ data: Certificate) -> String {
		if data.ProvisionsAllDevices == true {
			return "全部设备"
		}
		let count = data.ProvisionedDevices?.count ?? 0
		return "\(count) devices"
	}

	private func _boolEntitlement(_ data: Certificate, key: String) -> Bool? {
		guard let value = data.Entitlements?[key]?.value else { return nil }
		if let bool = value as? Bool { return bool }
		if let number = value as? NSNumber { return number.boolValue }
		return nil
	}

	private func _dateText(_ date: Date?) -> String {
		guard let date else { return "" }
		return Self._dateFormatter.string(from: date)
	}

	private static let _dateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "zh_CN")
		formatter.dateFormat = "yyyy年M月d日 HH:mm"
		return formatter
	}()
}
