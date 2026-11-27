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
		GridItem(.adaptive(minimum: 76), spacing: 10)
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
		.padding(.top, 20)
		.padding(.bottom, 24)
		.frame(maxWidth: .infinity, alignment: .top)
		.background(Color(UIColor.secondarySystemBackground))
	}
	
	/// 给 sheet presentationDetents 用的合适高度（含 grabber / 安全区余量）
	static func preferredHeight(for count: Int) -> CGFloat {
		// 紧凑列：图标40 + 间距6×3 + 标题16 + 进度3 + 按钮≈32 ≈ 109
		// 再加上下内边距 44 + grabber/底安全区 ≈ 56
		let row: CGFloat = 170
		let chrome: CGFloat = 56
		if count <= 4 {
			return row + chrome // ≈ 226，避免图标被裁切
		}
		let rows = ceil(Double(count) / 4.0)
		return CGFloat(rows) * (row + 12) + chrome
	}
}
