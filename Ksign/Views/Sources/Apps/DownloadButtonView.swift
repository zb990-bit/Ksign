//
//  DownloadButtonView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import UIKit

struct DownloadButtonView: View {
	let app: ASRepository.App
	@ObservedObject private var downloadManager = DownloadManager.shared

	@State private var downloadProgress: Double = 0
	@State private var cancellable: AnyCancellable?
	@State private var _showNoURLAlert = false

	var body: some View {
		ZStack {
			if let currentDownload = downloadManager.getDownload(by: app.currentUniqueId) {
				ZStack {
					Circle()
						.trim(from: 0, to: downloadProgress)
						.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
						.rotationEffect(.degrees(-90))
						.frame(width: 31, height: 31)
						.animation(.smooth, value: downloadProgress)

					Image(systemName: downloadProgress >= 0.75 ? "archivebox" : "square.fill")
						.foregroundStyle(.tint)
						.font(.footnote).bold()
				}
				.contentShape(Rectangle())
				.onTapGesture {
					if downloadProgress <= 0.75 {
						downloadManager.cancelDownload(currentDownload)
					}
				}
				.compatTransition()
			} else {
				Text(.localized("Get"))
					.lineLimit(0)
					.font(.headline.bold())
					.foregroundStyle(Color.accentColor)
					.padding(.horizontal, 24)
					.padding(.vertical, 6)
					.background(Color(uiColor: .quaternarySystemFill))
					.clipShape(Capsule())
					.contentShape(Capsule())
					// UIHostingConfiguration 内用 Button 易被 cell 手势吞掉；改用 tap
					.onTapGesture(perform: _startDownload)
					.compatTransition()
			}
		}
		.onAppear(perform: setupObserver)
		.onDisappear { cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in
			setupObserver()
		}
		.animation(.easeInOut(duration: 0.3), value: downloadManager.getDownload(by: app.currentUniqueId) != nil)
		.alert(.localized("Unable to Download"), isPresented: $_showNoURLAlert) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(.localized("This app has no download URL in the source."))
		}
	}

	private func _startDownload() {
		guard let url = app.currentDownloadUrl else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			_showNoURLAlert = true
			return
		}
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		_ = downloadManager.startDownload(from: url, id: app.currentUniqueId)
	}

	private func setupObserver() {
		cancellable?.cancel()
		guard let download = downloadManager.getDownload(by: app.currentUniqueId) else {
			downloadProgress = 0
			return
		}
		downloadProgress = download.overallProgress

		let publisher = Publishers.CombineLatest(
			download.$progress,
			download.$unpackageProgress
		)

		cancellable = publisher.sink { _, _ in
			downloadProgress = download.overallProgress
		}
	}
}
