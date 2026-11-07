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
	/// 当前是否为选中用于签名的证书（右侧绿点）
	var isSelected: Bool = false
	
	// MARK: Body
	var body: some View {
		HStack(spacing: 12) {
			_statusIcon
			
			VStack(alignment: .leading, spacing: 4) {
				Text(_titleText)
					.font(.body.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)
				
				Text(_subtitleText)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			
			if isSelected {
				Circle()
					.fill(Color.green)
					.frame(width: 10, height: 10)
					.shadow(color: .green.opacity(0.45), radius: 3, y: 0)
			}
			
			Image(systemName: "ellipsis")
				.font(.body.weight(.medium))
				.foregroundStyle(.secondary)
				.frame(width: 22, alignment: .center)
		}
		.padding(.vertical, 2)
		.contentTransition(.opacity)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear {
			data = Storage.shared.getProvisionFileDecoded(for: cert)
		}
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
	
	private var _subtitleText: String {
		let id = _teamIdentifier
		guard let expiration = cert.expiration else {
			return id
		}
		let daysLeft = Int(expiration.timeIntervalSinceNow / 86400)
		if daysLeft < 0 || cert.revoked {
			return "\(id) · \(String.localized("Expired"))"
		}
		return "\(id) · 还差 \(daysLeft) 天到期"
	}
	
	@ViewBuilder
	private var _statusIcon: some View {
		let ok = !cert.revoked && (cert.expiration.map { $0.timeIntervalSinceNow > 0 } ?? true)
		ZStack {
			Circle()
				.fill(ok ? Color.green.opacity(0.85) : Color.red.opacity(0.85))
			Image(systemName: ok ? "checkmark" : "xmark")
				.font(.system(size: 15, weight: .bold))
				.foregroundStyle(.white)
		}
		.frame(width: 40, height: 40)
	}
}
