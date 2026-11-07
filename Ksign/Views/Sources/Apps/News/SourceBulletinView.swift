//
//  SourceBulletinView.swift
//  Ksign
//
//  单源页搜索框下的软件源公告板：限高，内容可滚动完整阅读。
//

import SwiftUI

struct SourceBulletinView: View {
	/// 公告正文（占位符已由服务端替换）
	var text: String
	/// 固定可视高度，避免挤占应用列表；超长内容在栏内滚动
	var maxHeight: CGFloat = 96
	
	private var normalizedText: String {
		text
			.replacingOccurrences(of: "\\r\\n", with: "\n")
			.replacingOccurrences(of: "\\n", with: "\n")
			.replacingOccurrences(of: "\r\n", with: "\n")
	}
	
	var body: some View {
		ScrollView(.vertical, showsIndicators: true) {
			Text(normalizedText)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, 14)
				.padding(.vertical, 10)
		}
		.frame(maxWidth: .infinity)
		.frame(height: maxHeight)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color(.secondarySystemGroupedBackground))
		)
		.padding(.horizontal, 16)
		.padding(.top, 8)
		.padding(.bottom, 4)
	}
}
