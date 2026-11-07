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
	
	// MARK: Body
	var body: some View {
		HStack(spacing: 12) {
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
			
			// 绿点 = 证书正常状态
			if _isNormal {
				Circle()
					.fill(Color.green)
					.frame(width: 10, height: 10)
					.shadow(color: .green.opacity(0.45), radius: 3, y: 0)
			}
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
	
}
