//
//  DownloadButtonView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import UIKit

struct DownloadButtonView: View {
	let source: ASRepository
	let app: ASRepository.App
	@ObservedObject private var downloadManager = DownloadManager.shared
	@State private var _showNoURLAlert = false
	/// 非直链网页（如网盘分享页）→ 应用内 WebView，不上岛下载
	@State private var _browserRequest: BrowserRequest?

	private struct BrowserRequest: Identifiable {
		let url: URL
		let packageTaskID: String?

		var id: URL { url }
	}

	/// Keep Get / Unlock / progress / Done the same footprint so the control stays centered.
	private let controlWidth: CGFloat = 76
	private let controlHeight: CGFloat = 32
	private let hitHeight: CGFloat = 44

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
		downloadManager.getDownload(by: app.currentUniqueId)
	}

	/// 只有下载页或资料库还留着包才显示「完成」。桌面已安装不算。
	private var showsCompleted: Bool {
		let id = app.currentUniqueId
		guard downloadManager.isCompleted(id: id) else { return false }
		return downloadManager.hasRetainedPackage(id: id, bundleId: app.id)
	}

	var body: some View {
		let download = activeDownload
		let unlock = needsUnlock
		let completed = !unlock && download == nil && showsCompleted
		// 保持 Button 本身不变，只更新标签，避免状态刷新时丢失正在进行的点击。
		Button {
			if let download {
				guard !download.isHandlingPackage, !download.isResolvingShare else { return }
				if download.isPaused {
					downloadManager.resumeDownload(download)
				} else {
					downloadManager.pauseDownload(download)
				}
			} else if unlock {
				UIImpactFeedbackGenerator(style: .light).impactOccurred()
				SourceUnlockPresenter.present(source: source, app: app)
			} else if completed {
				_openCompletedDestination()
			} else {
				_startDownload()
			}
		} label: {
			Group {
				if let download {
					ProgressLabel(download: download)
				} else {
					capsuleLabel(title: unlock ? .localized("Unlock") : (completed ? .localized("Done") : .localized("Get")))
				}
			}
			.frame(width: controlWidth, height: hitHeight)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.onAppear { _reconcileStaleCompleted() }
		.onChange(of: downloadManager.completedIds) { _ in
			_reconcileStaleCompleted()
		}
		.onChange(of: app.currentUniqueId) { _ in
			_reconcileStaleCompleted()
		}
		.alert(.localized("Unable to Download"), isPresented: $_showNoURLAlert) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(.localized("This app has no download URL in the source."))
		}
		.fullScreenCover(item: $_browserRequest) { request in
			SourceWebBrowserCover(url: request.url, packageTaskID: request.packageTaskID)
		}
	}

	private struct ProgressLabel: View {
		@ObservedObject var download: Download

		var body: some View {
			let progress = min(max(download.overallProgress, 0), 1)
			ZStack {
				Circle()
					.stroke(Color.accentColor.opacity(0.25), lineWidth: 2.3)
					.frame(width: 27, height: 27)
				Circle()
					.trim(from: 0, to: progress)
					.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
					.rotationEffect(.degrees(-90))
					.frame(width: 27, height: 27)
					.animation(.default, value: progress)

				Image(systemName: download.isResolvingShare ? "arrow.triangle.2.circlepath" : download.isHandlingPackage
					  ? "archivebox"
					  : (download.isPaused ? "play.fill" : "pause.fill"))
					.foregroundStyle(.tint)
					.font(.caption2).bold()
			}
		}
	}

	private func capsuleLabel(title: String) -> some View {
		Text(title)
			.lineLimit(1)
			.font(.headline.bold())
			.foregroundStyle(Color.accentColor)
			.frame(width: controlWidth, height: controlHeight)
			.background(Color(uiColor: .quaternarySystemFill))
			.clipShape(Capsule())
	}

	private func _reconcileStaleCompleted() {
		downloadManager.reconcileStaleCompletion(
			id: app.currentUniqueId,
			bundleId: app.id
		)
	}

	private func _startDownload() {
		let taskId = app.currentUniqueId
		guard downloadManager.getDownload(by: taskId) == nil else { return }
		if needsUnlock {
			SourceUnlockPresenter.present(source: source, app: app)
			return
		}
		guard let url = app.currentDownloadUrl else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			if source.currentPayURL != nil || source.unlockURL != nil {
				SourceUnlockPresenter.present(source: source, app: app)
			} else {
				_showNoURLAlert = true
			}
			return
		}
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		let isSupportedShare = ShareDownloadRetry.supports(url)
		if isSupportedShare || IPADownloadManager.isBrowsableWebURL(url) {
			_browserRequest = BrowserRequest(url: url, packageTaskID: isSupportedShare ? taskId : nil)
			return
		}
		_ = downloadManager.startDownload(from: url, id: taskId)
	}

	/// 「完成」：已导入资料库 → 资料库·已下载；仅留在下载页 → 下载 Tab。不重新下载。
	private func _openCompletedDestination() {
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		let id = app.currentUniqueId
		if downloadManager.reconcileStaleCompletion(id: id, bundleId: app.id) {
			// 包已不在，当作获取重新下
			_startDownload()
			return
		}
		if downloadManager.hasLibraryCopy(forCompletedId: id, sourceBundleId: app.id) {
			TabRouter.select(.library, librarySegment: 0)
		} else if downloadManager.hasDownloadsIPA(forCompletedId: id) {
			TabRouter.select(.downloader)
		} else {
			_startDownload()
		}
	}
}
