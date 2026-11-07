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
	
	// MARK: Body
	var body: some View {
		VStack(spacing: 6) {
			
			NBTitleWithSubtitleView(
				// 仅改列表展示：标题用团队名称，副标题用团队标识符（不改导入/选证逻辑）
				title: data?.TeamName
					?? cert.nickname
					?? data?.Name
					?? .localized("Unknown"),
				subtitle: {
					if let id = data?.TeamIdentifier.first, !id.isEmpty {
						return id
					}
					return data?.AppIDName ?? .localized("Unknown")
				}()
			)
			
			_certInfoPill(data: cert)
		}
		.frame(height: 80)
		.contentTransition(.opacity)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear {
			withAnimation {
				data = Storage.shared.getProvisionFileDecoded(for: cert)
//                Storage.shared.revokagedCertificate(for: cert)
			}
		}
	}
}

// MARK: - Extension: View
extension CertificatesCellView {
	@ViewBuilder
	private func _certInfoPill(data: CertificatePair) -> some View {
		let pillItems = _buildPills(from: data)
		HStack(spacing: 6) {
			ForEach(pillItems.indices, id: \.hashValue) { index in
				let pill = pillItems[index]
				NBPillView(
					title: pill.title,
					icon: pill.icon,
					color: pill.color,
					index: index,
					count: pillItems.count
				)
			}
		}
	}
	
	private func _buildPills(from cert: CertificatePair) -> [NBPillItem] {
		var pills: [NBPillItem] = []
		
		if cert.ppQCheck == true {
			pills.append(NBPillItem(title: .localized("PPQCheck"), icon: "checkmark.shield", color: .red))
		}
        
        if cert.revoked {
            pills.append(NBPillItem(title: .localized("Revoked"), icon: "xmark.octagon", color: .red))
        }
        else {
            pills.append(NBPillItem(title: .localized("Valid"), icon: "checkmark.circle", color: .green))
        }
		
		if let info = cert.expiration?.expirationInfo() {
			pills.append(NBPillItem(
				title: info.formatted,
				icon: info.icon,
				color: info.color
			))
		}
		
		return pills
	}
}
