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
		.padding(.top, 14)
		.padding(.bottom, 18)
		.frame(maxWidth: .infinity, alignment: .center)
		.background(Color(UIColor.secondarySystemBackground))
	}
	
	/// 给 sheet presentationDetents 用的合适高度
	static func preferredHeight(for count: Int) -> CGFloat {
		// 单列内容约：图标40 + 间距 + 标题16 + 进度3 + 按钮26 + 内边距 ≈ 120
		let row: CGFloat = 120
		if count <= 4 {
			return row + 36
		}
		let rows = ceil(Double(count) / 4.0)
		return CGFloat(rows) * (row + 8) + 36
	}
}
