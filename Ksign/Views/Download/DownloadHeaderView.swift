//
//  DownloadHeaderView.swift
//  Feather
//
//  Created by samara on 16.05.2025.
//

import SwiftUI
import Combine
import UIKit

struct DownloadHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager
	
	/// 不在 App 顶部叠下载列表；进度改走系统通知岛（iOS 26+ BGContinuedProcessing）与「下载」页。
	var body: some View {
		EmptyView()
	}
}

struct DownloadItemView: View {
	@ObservedObject var download: Download
	
	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(download.fileName)
				.font(.subheadline.weight(.semibold))
				.lineLimit(1)
			
			ProgressView(value: overallProgress)
				.progressViewStyle(.linear)
			
			HStack {
				Text(download.progressText)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
				Spacer()
			}
			.font(.caption)
			.foregroundColor(.secondary)
		}
		.padding(.vertical, 2)
	}
	
	private var overallProgress: Double {
		download.overallProgress
	}
}
