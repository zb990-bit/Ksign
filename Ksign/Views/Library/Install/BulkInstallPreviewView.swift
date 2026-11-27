//
//  BulkInstallPreviewView.swift
//  Ksign
//
//  Created by Nagata Asami on 27/1/26.
//

import SwiftUI
import NimbleViews

struct BulkInstallPreviewView: View {
	@Environment(\.dismiss) var dismiss
	var apps: [AppInfoPresentable]
	
	private let columns = [
		GridItem(.adaptive(minimum: 72), spacing: 10)
	]
	
	var body: some View {
		Group {
			if apps.count <= 4 {
				HStack(alignment: .top, spacing: 10) {
					ForEach(apps, id: \.uuid) { app in
						BulkInstallProgressView(app: app)
					}
				}
			} else {
				LazyVGrid(columns: columns, spacing: 12) {
					ForEach(apps, id: \.uuid) { app in
						BulkInstallProgressView(app: app)
					}
				}
			}
		}
		.padding(.horizontal, 16)
		// grabber 约占顶部，上边距略加大；底边略收，避免「上少下多」
		.padding(.top, 28)
		.padding(.bottom, 16)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.background(Color(UIColor.secondarySystemBackground))
	}
	
	/// sheet 高度：内容 + grabber + 底指示条余量
	static func preferredHeight(for count: Int) -> CGFloat {
		// 紧凑列实测：图标36 + 间距18 + 标题16 + 进度3 + 按钮28 ≈ 101
		let row: CGFloat = 120
		let chrome: CGFloat = 72 // grabber ≈20 + 上下 padding ≈44 + 安全区余量
		if count <= 4 {
			return row + chrome // ≈ 192，图标已真正缩小到 36，不再裁大切图
		}
		let rows = ceil(Double(count) / 4.0)
		return CGFloat(rows) * (row + 12) + chrome
	}
}
