//
//  DownloadButtonView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews
import UIKit

struct DownloadButtonView: View {
	let source: ASRepository
	let app: ASRepository.App
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var sourcesViewModel = SourcesViewModel.shared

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
				StoreDownloadActivity(download: currentDownload, manager: downloadManager)
					.transition(.opacity)
			} else if needsUnlock {
				capsuleLabel("Unlock")
					.onTapGesture {
						UIImpactFeedbackGenerator(style: .light).impactOccurred()
						SourceUnlockPresenter.present(source: source, app: app)
					}
					.transition(.opacity)
			} else if downloadManager.isCompleted(id: app.currentUniqueId) {
				capsuleLabel("Done")
					.onTapGesture(perform: _openCompletedDestination)
					.transition(.opacity)
			} else {
				capsuleLabel("Get")
					.onTapGesture(perform: _startDownload)
					.transition(.opacity)
			}
		}
		.frame(width: controlWidth, height: controlHeight)
		.background(Color(uiColor: .quaternarySystemFill))
		.clipShape(Capsule())
		.onAppear(perform: syncActiveDownloadID)
		.onChange(of: activeDownload.map { ObjectIdentifier($0) }) { _ in
			syncActiveDownloadID()
		}
		.onChange(of: app.currentUniqueId) { _ in
			syncActiveDownloadID()
		}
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

	private func capsuleLabel(_ localizationKey: String) -> some View {
		Text(.localized(localizationKey))
			.lineLimit(1)
			.font(.headline.bold())
			.foregroundStyle(Color.accentColor)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.contentShape(Capsule())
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
		// 网盘/网页地址：应用内打开，勿走 DownloadManager（避免上岛空下载）
		if IPADownloadManager.isBrowsableWebURL(url) {
			_browserURL = url
			return
		}
		_ = downloadManager.startDownload(from: url, id: app.currentUniqueId)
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

	private func syncActiveDownloadID() {
		// 刷新后 uniqueId 变了：把进行中任务的 id 对齐，保持按钮进度
		guard let download = activeDownload, download.id != app.currentUniqueId else { return }
		download.id = app.currentUniqueId
		downloadManager.objectWillChange.send()
	}
}

private struct StoreDownloadActivity: View {
	@ObservedObject var download: Download
	let manager: DownloadManager
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var progress: StoreDownloadProgress {
		StoreDownloadProgress(overall: download.overallProgress, isPaused: download.isPaused)
	}

	var body: some View {
		Button(action: togglePause) {
			ZStack {
				GeometryReader { geometry in
					Rectangle()
						.fill(Color.accentColor.opacity(0.20))
						.frame(width: geometry.size.width * CGFloat(progress.fraction))
						.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: progress.fraction)
				}
				Image(systemName: progress.phase.symbol)
					.foregroundStyle(Color.accentColor)
					.font(.caption2.bold())
			}
			.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.disabled(progress.phase == .processing)
		.accessibilityLabel(Text(.localized(progress.phase.accessibilityKey)))
		.accessibilityValue(Text(progress.fraction, format: .percent.precision(.fractionLength(0))))
	}

	private func togglePause() {
		// Read the live phase in case a progress update arrived just before the tap.
		guard manager.getDownload(by: download.id) === download else { return }
		switch progress.phase {
		case .downloading:
			// A second tap can arrive before URLSession has produced the resume data.
			guard download.task?.state != .canceling else { return }
			manager.pauseDownload(download)
		case .paused:
			manager.resumeDownload(download)
		case .processing:
			break
		}
	}
}

private struct StoreDownloadProgress {
	enum Phase {
		case downloading, paused, processing

		var symbol: String {
			switch self {
			case .downloading: return "pause.fill"
			case .paused: return "play.fill"
			case .processing: return "archivebox"
			}
		}

		var accessibilityKey: String {
			switch self {
			case .downloading: return "Pause Download"
			case .paused: return "Resume Download"
			case .processing: return "Processing Download"
			}
		}
	}

	let fraction: Double
	let phase: Phase

	init(overall: Double, isPaused: Bool) {
		fraction = overall.isFinite ? min(max(overall, 0), 1) : 0
		// Keep the existing tap boundary; the icon follows the same condition.
		phase = fraction > 0.75 ? .processing : (isPaused ? .paused : .downloading)
	}
}
