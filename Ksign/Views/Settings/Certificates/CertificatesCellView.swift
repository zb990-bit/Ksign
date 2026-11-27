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
	@State var data: Certificate?
	
	@ObservedObject var cert: CertificatePair
	
	private var _isNormal: Bool {
		!cert.revoked && (cert.expiration.map { $0.timeIntervalSinceNow > 0 } ?? true)
	}
	
	private var _isExpired: Bool {
		cert.expiration.map { $0.timeIntervalSinceNow <= 0 } ?? false
	}
	
	// MARK: Body
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(alignment: .center, spacing: 12) {
				_certBadge
				
				VStack(alignment: .leading, spacing: 3) {
					HStack(spacing: 6) {
						Text(_titleText)
							.font(.body.weight(.semibold))
							.foregroundStyle(.primary)
							.lineLimit(1)
						
						if _isNormal {
							Image(systemName: "checkmark.circle.fill")
								.font(.system(size: 14, weight: .semibold))
								.foregroundStyle(Color.accentColor)
						}
					}
					
					Text(_teamIdentifier)
						.font(.caption.weight(.medium))
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
				
				Spacer(minLength: 0)
			}
			
			LazyVGrid(columns: [
				GridItem(.flexible(), spacing: 8),
				GridItem(.flexible(), spacing: 8)
			], spacing: 8) {
				_paramChip(title: "类型", value: _certTypeText, valueColor: .primary)
				_paramChip(title: "状态", value: _statusText, valueColor: _statusColor)
				_paramChip(title: "到期", value: _expiryDateText, valueColor: .primary)
				_paramChip(title: "剩余", value: _remainingText, valueColor: _remainingColor)
			}
		}
		.contentTransition(.opacity)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear {
			data = Storage.shared.getProvisionFileDecoded(for: cert)
		}
	}
	
	@ViewBuilder
	private var _certBadge: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(_isNormal ? Color.green.opacity(0.18) : Color.red.opacity(0.18))
			Image(systemName: _isNormal ? "checkmark.seal.fill" : "xmark.seal.fill")
				.font(.system(size: 22, weight: .semibold))
				.foregroundStyle(_isNormal ? Color.green : Color.red)
		}
		.frame(width: 44, height: 44)
	}
	
	@ViewBuilder
	private func _paramChip(title: String, value: String, valueColor: Color) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(title)
				.font(.caption2.weight(.medium))
				.foregroundStyle(.tertiary)
			Text(value)
				.font(.caption.weight(.semibold))
				.foregroundStyle(valueColor)
				.lineLimit(1)
				.minimumScaleFactor(0.85)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.horizontal, 10)
		.padding(.vertical, 8)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color.primary.opacity(0.05))
		)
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
	
	private var _remainingText: String {
		guard let expiration = cert.expiration ?? data?.ExpirationDate else {
			return "—"
		}
		if cert.revoked {
			return .localized("Revoked")
		}
		let daysLeft = Int(expiration.timeIntervalSinceNow / 86400)
		if daysLeft < 0 {
			return .localized("Expired")
		}
		if daysLeft == 0 {
			return "不足 1 天"
		}
		return "\(daysLeft) 天"
	}
	
	private var _remainingColor: Color {
		guard let expiration = cert.expiration ?? data?.ExpirationDate, !cert.revoked else {
			return .red
		}
		let daysLeft = Int(expiration.timeIntervalSinceNow / 86400)
		if daysLeft < 0 { return .red }
		if daysLeft < 30 { return .orange }
		return .secondary
	}
	
	private static let _dateFormatter: DateFormatter = {
		let f = DateFormatter()
		f.locale = Locale(identifier: "zh_CN")
		f.dateFormat = "yyyy/MM/dd"
		return f
	}()
}
