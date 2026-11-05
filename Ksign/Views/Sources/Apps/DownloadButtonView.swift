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

	/// Keep Get / progress / Done the same footprint so the control stays centered.
	private let controlWidth: CGFloat = 76
	private let controlHeight: CGFloat = 32

	var body: some View {
		ZStack {
			if let currentDownload = downloadManager.getDownload(by: app.currentUniqueId) {
				ZStack {
					Circle()
						.trim(from: 0, to: downloadProgress)
						.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
						.rotationEffect(.degrees(-90))
						.frame(width: 27, height: 27)
						.animation(.smooth, value: downloadProgress)

					Image(systemName: downloadProgress >= 0.75 ? "archivebox" : "square.fill")
						.foregroundStyle(.tint)
						.font(.caption2).bold()
				}
				.frame(width: controlWidth, height: controlHeight)
				.contentShape(Rectangle())
				.onTapGesture {
					if downloadProgress <= 0.75 {
						downloadManager.cancelDownload(currentDownload)
					}
				}
				.compatTransition()
			} else if downloadManager.isCompleted(id: app.currentUniqueId) {
				Text(.localized("Done"))
					.lineLimit(1)
					.font(.headline.bold())
					.foregroundStyle(Color.accentColor)
					.frame(width: controlWidth, height: controlHeight)
					.background(Color(uiColor: .quaternarySystemFill))
					.clipShape(Capsule())
					.contentShape(Capsule())
					.onTapGesture(perform: _startDownload)
					.compatTransition()
			} else {
				Text(.localized("Get"))
					.lineLimit(1)
					.font(.headline.bold())
					.foregroundStyle(Color.accentColor)
					.frame(width: controlWidth, height: controlHeight)
					.background(Color(uiColor: .quaternarySystemFill))
					.clipShape(Capsule())
					.contentShape(Capsule())
					.onTapGesture(perform: _startDownload)
					.compatTransition()
			}
		}
		.frame(width: controlWidth, height: controlHeight)
		.onAppear(perform: setupObserver)
		.onDisappear { cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in
			setupObserver()
		}
		.onChange(of: downloadManager.completedIds) { _ in }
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
