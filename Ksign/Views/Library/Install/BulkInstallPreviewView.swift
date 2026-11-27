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
		GridItem(.adaptive(minimum: 80), spacing: 12)
	]
	
	var body: some View {
		// 与单应用 InstallPreviewView 同款：内层灰卡 + 外圈 padding，
		// 高系统 sheet 呈现「液态」白边框，低系统则为白色外边距。
		Group {
			if apps.count <= 4 {
				HStack(alignment: .top, spacing: 12) {
					ForEach(apps, id: \.uuid) { app in
						BulkInstallProgressView(app: app)
					}
				}
			} else {
				LazyVGrid(columns: columns, spacing: 14) {
					ForEach(apps, id: \.uuid) { app in
						BulkInstallProgressView(app: app)
					}
				}
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 20)
		.frame(maxWidth: .infinity)
		.background(Color(UIColor.secondarySystemBackground))
		.cornerRadius(22.5)
		.padding()
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
	}
	
	/// sheet 高度：液态外圈 padding + 内卡内容 + grabber
	static func preferredHeight(for count: Int) -> CGFloat {
		// 图标52 + 间距8×3 + 标题16 + 进度3 + 按钮28 ≈ 123；内边距40；外圈 padding 约32；grabber/安全区约40
		let row: CGFloat = 140
		let chrome: CGFloat = 100
		if count <= 4 {
			return row + chrome
		}
		let rows = ceil(Double(count) / 4.0)
		return CGFloat(rows) * (row + 14) + chrome
	}
}
