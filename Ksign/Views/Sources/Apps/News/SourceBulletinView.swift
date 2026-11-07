//
//  SourceBulletinView.swift
//  Ksign
//
//  单源页搜索框下的软件源公告板：卡片模块、居中排版，高度随内容自适应完整显示。
//

import SwiftUI

struct SourceBulletinView: View {
	/// 公告正文（占位符已由服务端替换）
	var text: String
	
	private var normalizedText: String {
		text
			.replacingOccurrences(of: "\\r\\n", with: "\n")
			.replacingOccurrences(of: "\\n", with: "\n")
			.replacingOccurrences(of: "\r\n", with: "\n")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
	
	var body: some View {
		VStack(spacing: 8) {
			HStack(spacing: 5) {
				Image(systemName: "megaphone.fill")
					.font(.caption2.weight(.semibold))
				Text("公告")
					.font(.caption.weight(.semibold))
			}
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity)
			
			// 高度随正文自适应，避免 tableHeader 内嵌套滚动被列表抢走导致裁切
			Text(normalizedText)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.frame(maxWidth: .infinity, alignment: .center)
				.fixedSize(horizontal: false, vertical: true)
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity)
		.background(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(Color(.tertiarySystemFill))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
		)
		.padding(.horizontal, 16)
		.padding(.top, 10)
		.padding(.bottom, 6)
	}
}
