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
	
	/// 应用商店 + 手动下载都要上岛；旧系统无 iOS 26 系统岛，全靠这里。
	private var activeDownloads: [Download] {
		downloadManager.downloads
	}
	
	var body: some View {
		ZStack {
			if !activeDownloads.isEmpty {
				VStack {
					VStack(spacing: 10) {
						ForEach(Array(activeDownloads.prefix(3)), id: \.id) { download in
							DownloadItemView(download: download)
						}
						
						if activeDownloads.count > 3 {
							HStack {
								Spacer()
								Text(verbatim: "+\(activeDownloads.count - 3)")
									.font(.caption)
									.foregroundColor(.secondary)
									.padding(.vertical, 2)
							}
						}
					}
					.padding(.horizontal, 12)
					.padding(.vertical, 10)
					.background(
						RoundedRectangle(cornerRadius: 14, style: .continuous)
							.fill(Color(UIColor.secondarySystemBackground))
					)
					.padding(.horizontal)
				}
				.transition(.move(edge: .top).combined(with: .opacity))
			}
		}
		.animation(.spring(), value: activeDownloads.map(\.id))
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
