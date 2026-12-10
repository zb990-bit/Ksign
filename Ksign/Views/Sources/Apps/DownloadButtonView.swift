//
//  DownloadButtonView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import CoreData
import AltSourceKit
import NimbleViews
import UIKit

struct DownloadButtonView: View {
	let source: ASRepository
	let app: ASRepository.App
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var sourcesViewModel = SourcesViewModel.shared

	@State private var downloadProgress: Double = 0
	@State private var cancellable: AnyCancellable?
	@State private var _showNoURLAlert = false
	/// 非直链网页（如网盘分享页）→ 应用内 WebView，不上岛下载
	@State private var _browserURL: URL?

	/// Keep Get / Unlock / progress / Done the same footprint so the control stays centered.
	private let controlWidth: CGFloat = 76
	private let controlHeight: CGFloat = 32

	/// 有 downloadURL →「获取」；无地址且源需解锁/购买 →「解锁」
	///（ios.kyzspage 卡密有效时仍返回 lock=1，但会带下载链）
	private var needsUnlock: Bool {
		if app.currentDownloadUrl != nil { return false }
		if app.isLocked { return true }
		if source.currentPayURL != nil || source.unlockURL != nil || source.hasLockedApps {
			return true
		}
		return false
	}

	private var activeDownload: Download? {
		downloadManager.getDownload(by: app.currentUniqueId, url: app.currentDownloadUrl)
	}

	var body: some View {
		ZStack {
			if let currentDownload = activeDownload {
				progressControl(for: currentDownload)
			} else if needsUnlock {
				Text(.localized("Unlock"))
					.lineLimit(1)
					.font(.headline.bold())
					.foregroundStyle(Color.accentColor)
					.frame(width: controlWidth, height: controlHeight)
					.background(Color(uiColor: .quaternarySystemFill))
					.clipShape(Capsule())
					.contentShape(Capsule())
					.onTapGesture {
						UIImpactFeedbackGenerator(style: .light).impactOccurred()
						SourceUnlockPresenter.present(source: source, app: app)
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
					.onTapGesture(perform: _openCompletedDestination)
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
		.onChange(of: downloadManager.downloads.map(\.id)) { _ in
			setupObserver()
		}
		.onChange(of: downloadManager.completedIds) { _ in }
		.onChange(of: sourcesViewModel.sources.count) { _ in }
		.animation(.easeInOut(duration: 0.3), value: activeDownload != nil)
		.animation(.easeInOut(duration: 0.3), value: downloadManager.completedIds)
		.alert(.localized("Unable to Download"), isPresented: $_showNoURLAlert) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(.localized("This app has no download URL in the source."))
		}
		.fullScreenCover(item: $_browserURL) { url in
			SourceWebBrowserCover(url: url)
		}
	}

	private func progressControl(for download: Download) -> some View {
		ZStack {
			Circle()
				.trim(from: 0, to: downloadProgress)
				.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.frame(width: 27, height: 27)
				.animation(.default, value: downloadProgress)

			if download.isResolvingShare {
				ProgressView().scaleEffect(0.7)
			} else {
				Image(systemName: downloadProgress >= 0.75
					  ? "archivebox"
					  : (download.isPaused ? "play.fill" : "pause.fill"))
					.foregroundStyle(.tint)
					.font(.caption2).bold()
			}
		}
		.frame(width: controlWidth, height: controlHeight)
		.contentShape(Rectangle())
		.onTapGesture {
			guard !download.isResolvingShare, downloadProgress <= 0.75 else { return }
			if download.isPaused {
				downloadManager.resumeDownload(download)
			} else {
				downloadManager.pauseDownload(download)
			}
		}
		.compatTransition()
	}

	private func _startDownload() {
		if needsUnlock {
			SourceUnlockPresenter.present(source: source, app: app)
			return
		}
		guard let url = app.currentDownloadUrl else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			// 有购买地址时走解锁弹窗，而不是静默失败
			if source.currentPayURL != nil || source.unlockURL != nil {
				SourceUnlockPresenter.present(source: source, app: app)
			} else {
				_showNoURLAlert = true
			}
			return
		}
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		if ShareDownloadRetry.isShareLink(url) {
			downloadManager.startShareDownload(from: url, id: app.currentUniqueId)
		} else if IPADownloadManager.isBrowsableWebURL(url) {
			_browserURL = url
		} else {
			_ = downloadManager.startDownload(from: url, id: app.currentUniqueId)
		}
	}

	/// 「完成」：已导入资料库 → 资料库·已下载；仅留在下载页 → 下载 Tab。不重新下载。
	private func _openCompletedDestination() {
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		let id = app.currentUniqueId
		// 商店下载完成 = handlePackageFile 成功，即使 IPA 还留在下载文件夹，也优先进资料库。
		// 以前用源站名称去匹配资料库常失败，导致误跳下载页。
		if downloadManager.wasImportedToLibrary(id: id) || _isInLibrary() {
			TabRouter.select(.library, librarySegment: 0)
		} else if downloadManager.hasDownloadsIPA(forCompletedId: id) {
			TabRouter.select(.downloader)
		} else {
			TabRouter.select(.library, librarySegment: 0)
		}
	}

	private func _isInLibrary() -> Bool {
		let context = Storage.shared.context
		let request = Imported.fetchRequest()
		if let bundleId = app.id?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleId.isEmpty {
			request.predicate = NSPredicate(format: "identifier == %@", bundleId)
			request.fetchLimit = 1
			if let count = try? context.count(for: request), count > 0 {
				return true
			}
		}
		return false
	}

	private func setupObserver() {
		cancellable?.cancel()
		guard let download = activeDownload else {
			downloadProgress = 0
			return
		}
		// 刷新后 uniqueId 变了：把进行中任务的 id 对齐，保持按钮进度
		if download.id != app.currentUniqueId {
			download.id = app.currentUniqueId
			downloadManager.objectWillChange.send()
		}
		downloadProgress = download.overallProgress

		let publisher = Publishers.CombineLatest(
			download.$progress,
			download.$unpackageProgress
		)

		cancellable = publisher.receive(on: DispatchQueue.main).sink { _, _ in
			downloadProgress = download.overallProgress
		}
	}
}
