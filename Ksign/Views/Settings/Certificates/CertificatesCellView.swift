//
//  CertificateCellView.swift
//  Feather
//
//  Created by samara on 16.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct CertificatesCellView: View {
	enum Style {
		/// 证书管理页：紧凑卡片（图一）
		case card
		/// 签名页等：单行精简（图三）
		case row
	}
	
	@State private var data: Certificate?
	
	/// 不用 @ObservedObject：放进 Form/NavigationLink label 时在 iOS 16 会导致整行不渲染。
	var cert: CertificatePair
	var style: Style = .card
	var isSelected: Bool = false
	var onShowDetail: (() -> Void)? = nil
	
	private var _isNormal: Bool {
		!cert.revoked && (cert.expiration.map { $0.timeIntervalSinceNow > 0 } ?? true)
	}
	
	private var _isExpired: Bool {
		cert.expiration.map { $0.timeIntervalSinceNow <= 0 } ?? false
	}
	
	// MARK: Body
	var body: some View {
		Group {
			switch style {
			case .card:
				_cardBody
			case .row:
				_rowBody
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear {
			if data == nil {
				data = Storage.shared.getProvisionFileDecoded(for: cert)
			}
		}
		.task(id: cert.objectID) {
			data = Storage.shared.getProvisionFileDecoded(for: cert)
		}
	}
	
	/// 图一：图标 + 名称/ID + 「类型 · 状态」与到期同一行
	@ViewBuilder
	private var _cardBody: some View {
		HStack(alignment: .center, spacing: 12) {
			_certBadge(size: 40, corner: 10, iconSize: 18)
			
			VStack(alignment: .leading, spacing: 4) {
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					Text(_titleText)
						.font(.body.weight(.semibold))
						.foregroundStyle(.primary)
						.lineLimit(1)
					
					Spacer(minLength: 4)
					
					if isSelected {
						Image(systemName: "checkmark.circle.fill")
							.font(.system(size: 16, weight: .semibold))
							.foregroundStyle(Color.accentColor)
					}
				}
				
				HStack(alignment: .center, spacing: 8) {
					Text(_teamIdentifier)
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.lineLimit(1)
					Spacer(minLength: 4)
					if let onShowDetail {
						Button(action: onShowDetail) {
							Text("详情")
								.font(.caption.weight(.semibold))
								.foregroundStyle(Color.accentColor)
								.padding(.vertical, 4)
								.padding(.leading, 8)
								.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						.accessibilityLabel("查看证书详情")
					}
				}
				
				HStack(alignment: .center, spacing: 8) {
					Text("\(_certTypeText) · \(_statusText)")
						.font(.caption.weight(.medium))
						.foregroundStyle(_statusColor)
						.lineLimit(1)
					
					Spacer(minLength: 4)
					
					if _expiryDateText != "—" {
						HStack(spacing: 3) {
							Image(systemName: "clock")
								.font(.system(size: 10, weight: .medium))
							Text("到期 \(_expiryDateText)")
								.font(.caption)
						}
						.foregroundStyle(.secondary)
						.lineLimit(1)
					}
				}
			}
		}
	}
	
	/// 图三：一排显示完
	@ViewBuilder
	private var _rowBody: some View {
		HStack(spacing: 10) {
			_certBadge(size: 32, corner: 8, iconSize: 14)
			
			VStack(alignment: .leading, spacing: 2) {
				Text(_titleText)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)
				
				Text("\(_teamIdentifier) · \(_statusText) · 到期 \(_expiryDateText)")
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.minimumScaleFactor(0.85)
			}
			
			Spacer(minLength: 0)
		}
		.padding(.vertical, 2)
	}
	
	@ViewBuilder
	private func _certBadge(size: CGFloat, corner: CGFloat, iconSize: CGFloat) -> some View {
		ZStack {
			RoundedRectangle(cornerRadius: corner, style: .continuous)
				.fill(_isNormal ? Color.green.opacity(0.18) : Color.red.opacity(0.18))
			Image(systemName: _isNormal ? "checkmark.seal.fill" : "xmark.seal.fill")
				.font(.system(size: iconSize, weight: .semibold))
				.foregroundStyle(_isNormal ? Color.green : Color.red)
		}
		.frame(width: size, height: size)
	}
	
	private var _titleText: String {
		data?.TeamName
			?? cert.nickname
			?? data?.Name
			?? .localized("Unknown")
	}
	
	private var _teamIdentifier: String {
		if let id = data?.TeamIdentifier.first, !id.isEmpty {
			return id
		}
		return data?.AppIDName ?? .localized("Unknown")
	}
	
	private var _certTypeText: String {
		if data?.ProvisionsAllDevices == true {
			return "企业证书"
		}
		if let devices = data?.ProvisionedDevices, !devices.isEmpty {
			return "个人证书"
		}
		return "描述文件"
	}
	
	private var _statusText: String {
		if cert.revoked {
			return .localized("Revoked")
		}
		if _isExpired {
			return .localized("Expired")
		}
		return .localized("Valid")
	}
	
	private var _statusColor: Color {
		if cert.revoked || _isExpired { return .red }
		return .green
	}
	
	private var _expiryDateText: String {
		guard let expiration = cert.expiration ?? data?.ExpirationDate else {
			return "—"
		}
		return Self._dateFormatter.string(from: expiration)
	}
	
	private static let _dateFormatter: DateFormatter = {
		let f = DateFormatter()
		f.locale = Locale(identifier: "zh_CN")
		f.dateFormat = "yyyy/MM/dd"
		return f
	}()
}
