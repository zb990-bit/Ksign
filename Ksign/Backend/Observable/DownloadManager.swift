//
//  enum.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import Foundation
import Combine
import CoreData
import UIKit
import SwiftUI // For ByteCountFormatter
import UserNotifications

// Import the error handlers module
@_exported import class UIKit.UIImpactFeedbackGenerator

class Download: Identifiable, @unchecked Sendable, ObservableObject {
	enum PackagePhase {
		case queued, extracting, importing
	}

	@Published var progress: Double = 0.0
	@Published var bytesDownloaded: Int64 = 0
	@Published var totalBytes: Int64 = 0
	@Published var unpackageProgress: Double = 0.0
	@Published var isPaused: Bool = false
	@Published fileprivate(set) var isResolvingShare = false
	@Published fileprivate(set) var isTerminal = false
	@Published var packagePhase: PackagePhase = .queued
	
	var overallProgress: Double {
		onlyArchiving
		? unpackageProgress
		: (0.3 * unpackageProgress) + (0.7 * progress)
	}

	var formattedFileSize: String {
		return totalBytes.formattedByteCount
	}
	
	var progressText: String {
		if isResolvingShare {
			return shareRetry?.hasRetried == true
				? .localized("Looking for another download server…") : .localized("Resolving download link…")
		}
		if isPaused {
			let downloadedStr = bytesDownloaded.formattedByteCount
			let totalStr = totalBytes.formattedByteCount
			return "\(downloadedStr) / \(totalStr) (\(Int(progress * 100))%) · \(String.localized("Paused"))"
		}
		if isHandlingPackage {
			return packagePhase == .extracting ? "\(packageStatusText) \(Int(unpackageProgress * 100))%" : packageStatusText
		}
		let downloadedStr = bytesDownloaded.formattedByteCount
		let totalStr = totalBytes.formattedByteCount
		return "\(downloadedStr) / \(totalStr) (\(Int(progress * 100))%)"
	}
    var task: URLSessionDownloadTask?
    var resumeData: Data?
	
	let id: String
	fileprivate(set) var url: URL
	/// 展示/去重用文件名；落盘后会更新为 suggestedFilename
	var fileName: String
	/// 实际保存路径（Downloads 或临时目录），用于与已完成列表去重
	var savedFileURL: URL?
	let onlyArchiving: Bool
	fileprivate var isPausing = false
	fileprivate var shareRetry: ShareDownloadRetry?

	var isHandlingPackage: Bool { !isTerminal && (onlyArchiving || savedFileURL != nil) }

	var packageStatusText: String {
		switch packagePhase {
		case .queued: return .localized("Waiting to extract")
		case .extracting: return .localized("Extracting")
		case .importing: return .localized("Importing into Library…")
		}
	}

	/// 下载页标题：优先落盘名；URL 无扩展名时用商店条目名，避免多任务都显示成同一个旧文件名。
	var listDisplayTitle: String {
		if let saved = savedFileURL?.lastPathComponent, !saved.isEmpty {
			return saved
		}
		if isResolvingShare, let base = Self._storeBaseName(fromTaskId: id) { return base }
		let fromURL = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
		if !fromURL.isEmpty,
		   fromURL != "/",
		   fromURL.contains("."),
		   !fromURL.hasPrefix("?") {
			return fromURL
		}
		if let base = Self._storeBaseName(fromTaskId: id) {
			return base
		}
		return fromURL.isEmpty ? "download.ipa" : fromURL
	}

	private static func _storeBaseName(fromTaskId id: String) -> String? {
		// currentUniqueId = "\(base).\(url)"；url 以 http 开头
		guard let range = id.range(of: ".http", options: [.caseInsensitive]) else {
			return nil
		}
		let base = String(id[..<range.lowerBound])
			.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !base.isEmpty else { return nil }
		if let pipe = base.split(separator: "|").first, !pipe.isEmpty {
			return String(pipe)
		}
		return base
	}
    
    init(
		id: String,
		url: URL,
		onlyArchiving: Bool = false
	) {
		self.id = id
        self.url = url
		self.onlyArchiving = onlyArchiving
        self.fileName = url.lastPathComponent
    }
}

class DownloadManager: NSObject, ObservableObject {
	static let shared = DownloadManager()
	
	@Published private(set) var downloads: [Download] = []
	/// Source app ids that finished download+import (show 「完成」)
	@Published private(set) var completedIds: Set<String> = []
	/// completedId → IPA file name under Documents/Downloads (used to clear 「完成」 when package is deleted)
	private var completedFileNames: [String: String] = [:]
	/// completedId → whether handlePackageFile imported into Library (资料库)
	private var completedImportedFlags: [String: Bool] = [:]
	private var completedBundleIds: [String: String] = [:]
	private let _completedIdsKey = "Feather.completedSourceDownloadIds"
	private let _completedFilesKey = "Feather.completedSourceDownloadFiles"
	private let _completedImportedKey = "Feather.completedSourceDownloadImported"
	private let _completedBundlesKey = "Feather.completedSourceDownloadBundleIds"
	/// 进度回调很密；节流 manager 级刷新，行内进度仍靠 Download.@Published。
	private var _lastProgressPublish: CFAbsoluteTime = 0
	private let _progressPublishInterval: CFAbsoluteTime = 0.25
	
	var manualDownloads: [Download] {
		downloads.filter { isManualDownload($0.id) }
	}
	
    private var _session: URLSession!
    
    private func _updateBackgroundAudioState() {
        if #unavailable(iOS 26.0){
            let hasActive = downloads.contains { !$0.isPaused && !$0.onlyArchiving }
            if hasActive || downloads.contains(where: { $0.onlyArchiving }) {
                BackgroundAudioManager.shared.start()
            } else  {
                BackgroundAudioManager.shared.stop()
            }
        }
    }
    
    override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        _session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
		if let saved = UserDefaults.standard.array(forKey: _completedIdsKey) as? [String] {
			completedIds = Set(saved)
		}
		if let savedFiles = UserDefaults.standard.dictionary(forKey: _completedFilesKey) as? [String: String] {
			completedFileNames = savedFiles
		}
		if let savedImported = UserDefaults.standard.dictionary(forKey: _completedImportedKey) as? [String: Bool] {
			completedImportedFlags = savedImported
		}
		if let savedBundles = UserDefaults.standard.dictionary(forKey: _completedBundlesKey) as? [String: String] {
			completedBundleIds = savedBundles
		}
		reconcileCompletedDownloads()
	}

	func isCompleted(id: String) -> Bool {
		completedIds.contains(id)
	}

	func hasDownloadsIPA(forCompletedId id: String) -> Bool {
		guard let fileName = completedFileNames[id], !fileName.isEmpty else { return false }
		let path = URL.documentsDirectory
			.appendingPathComponent("Downloads")
			.appendingPathComponent(fileName)
			.path
		var isDirectory: ObjCBool = false
		return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
	}

	/// 「完成」必须对应还在的包：下载页 IPA，或资料库已下载。桌面已安装不算。
	func hasRetainedPackage(id: String, bundleId: String? = nil) -> Bool {
		hasDownloadsIPA(forCompletedId: id) || hasLibraryCopy(forCompletedId: id, sourceBundleId: bundleId)
	}

	func hasLibraryCopy(forCompletedId id: String, sourceBundleId: String? = nil) -> Bool {
		guard let bundleId = _completionBundleId(id: id, sourceBundleId: sourceBundleId) else { return false }
		return libraryContainsImported(bundleId: bundleId)
	}

	private func _completionBundleId(id: String, sourceBundleId: String? = nil) -> String? {
		if let bundle = completedBundleIds[id] { return bundle }
		if let bundle = sourceBundleId?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty {
			return bundle
		}
		// 兼容旧记录：有 bundle ID 的商店任务使用 bundleID + "." + 下载地址。
		guard !isManualDownload(id) else { return nil }
		let base = id.range(of: #"\.https?://"#, options: [.regularExpression, .caseInsensitive])
			.map { String(id[..<$0.lowerBound]) } ?? id
		return !base.isEmpty && !base.contains("|") ? base : nil
	}

	private func libraryContainsImported(bundleId: String) -> Bool {
		let request = Imported.fetchRequest()
		request.predicate = NSPredicate(format: "identifier == %@", bundleId)
		return (try? Storage.shared.context.fetch(request))?.contains { !$0.isDeleted } ?? false
	}

	/// 标记了完成但下载页/资料库都没包 → 清掉，恢复「获取」
	@discardableResult
	func reconcileStaleCompletion(id: String, bundleId: String? = nil) -> Bool {
		guard isCompleted(id: id) else { return false }
		if hasRetainedPackage(id: id, bundleId: bundleId) { return false }
		// 旧记录若没有可用 bundle ID，无法判断资料库副本；先保留记录，
		// 但按钮仍仅在能确认有副本时才显示「完成」。
		if _completionBundleId(id: id, sourceBundleId: bundleId) == nil,
		   completedImportedFlags[id] != false { return false }
		_clearCompletedSync(id: id)
		return true
	}

	private func _markCompleted(id: String, fileName: String?, importedBundleId: String?) {
		completedFileNames[id] = fileName
		completedBundleIds[id] = importedBundleId
		completedImportedFlags[id] = true
		completedIds.insert(id)
		_persistCompleted()
	}

	private func _clearCompletedSync(id: String) {
		_discardCompletions([id])
	}

	private func _discardCompletions(_ ids: Set<String>) {
		let existing = completedIds.intersection(ids)
		guard !existing.isEmpty else { return }
		for id in existing {
			completedFileNames.removeValue(forKey: id)
			completedImportedFlags.removeValue(forKey: id)
			completedBundleIds.removeValue(forKey: id)
		}
		completedIds.subtract(existing)
		_persistCompleted()
	}

	func reconcileAfterDeletingDownload(named fileName: String) {
		let ids = completedFileNames.compactMap { $0.value == fileName ? $0.key : nil }
		guard !ids.isEmpty else { return }
		// 清掉文件关联，避免将来同名的新包被错认成旧任务的副本。
		for id in ids { completedFileNames.removeValue(forKey: id) }
		_discardCompletions(Set(ids.filter { !_canKeepCompletionWithoutFile(id: $0) }))
		_persistCompleted()
		objectWillChange.send()
	}

	func reconcileAfterDeletingImport(bundleId: String) {
		let ids = completedIds.filter { _completionBundleId(id: $0) == bundleId }
		guard !ids.isEmpty else { return }
		_discardCompletions(Set(ids.filter { !hasRetainedPackage(id: $0) }))
		objectWillChange.send()
	}

	private func _canKeepCompletionWithoutFile(id: String) -> Bool {
		// 对无法还原 bundle ID 的旧记录保守处理，不让删除一个文件直接抹掉可能的资料库关联。
		if _completionBundleId(id: id) == nil { return completedImportedFlags[id] != false }
		return hasLibraryCopy(forCompletedId: id)
	}

	func reconcileCompletedDownloads() {
		let apply: () -> Void = {
			let missingFiles = self.completedFileNames.keys.filter { !self.hasDownloadsIPA(forCompletedId: $0) }
			for id in missingFiles { self.completedFileNames.removeValue(forKey: id) }
			self._discardCompletions(Set(self.completedIds.filter { id in
				self.completedFileNames[id] == nil && !self._canKeepCompletionWithoutFile(id: id)
			}))
			if !missingFiles.isEmpty {
				self._persistCompleted()
				self.objectWillChange.send()
			}
		}
		if Thread.isMainThread {
			apply()
		} else {
			DispatchQueue.main.async(execute: apply)
		}
	}

	private func _persistCompleted() {
		UserDefaults.standard.set(Array(completedIds), forKey: _completedIdsKey)
		UserDefaults.standard.set(completedFileNames, forKey: _completedFilesKey)
		UserDefaults.standard.set(completedImportedFlags, forKey: _completedImportedKey)
		UserDefaults.standard.set(completedBundleIds, forKey: _completedBundlesKey)
	}
    
    func startDownload(
		from url: URL,
		id: String = UUID().uuidString,
		shareRetry: ShareDownloadRetry? = nil,
		resolveShare: @escaping ShareDownloadRetry.Resolve = SharePagePackageResolver.resolve
	) -> Download {
		let begin: () -> Download = {
			// 只按 id 复用。多个商店条目常共用同一下载链，按 URL 合并会导致
			// 只能下一份、其它按钮转圈后闪回「获取」。
			if let existingDownload = self.downloads.first(where: { $0.id == id }) {
				if existingDownload.isPaused {
					self.resumeDownload(existingDownload)
				}
				return existingDownload
			}
			self._clearCompletedSync(id: id)
			let download = Download(id: id, url: url)
			let initialLookup = shareRetry == nil ? ShareDownloadRetry.backgroundShareURL(from: url).flatMap {
				ShareDownloadRetry(shareURL: $0, resolve: resolveShare)
			} : nil
			download.shareRetry = shareRetry ?? initialLookup
			if initialLookup != nil {
				download.isResolvingShare = true
			} else {
				download.task = self._session.downloadTask(with: url)
			}

			self.downloads.append(download)
			if #available(iOS 26.0, *) {
				BackgroundTaskManager.shared.startTask(for: id, filename: url.lastPathComponent)
			} else {
				self._updateBackgroundAudioState()
			}
			if let initialLookup {
				self._resolveInitialShare(download, retry: initialLookup)
			} else {
				download.task?.resume()
			}
			return download
		}
		if Thread.isMainThread {
			return begin()
		}
		var result: Download!
		DispatchQueue.main.sync { result = begin() }
		return result
    }
	
	/// 严格按任务 id 查找。不要按 URL 回退，否则同链多开条目会互抢进度/闪回「获取」。
	func getDownload(by id: String) -> Download? {
		if !Thread.isMainThread {
			return DispatchQueue.main.sync { self.getDownload(by: id) }
		}
		return downloads.first(where: { $0.id == id })
	}
	
	func startArchive(
		from url: URL,
		id: String = UUID().uuidString
	) -> Download {
		if !Thread.isMainThread {
			return DispatchQueue.main.sync { self.startArchive(from: url, id: id) }
		}
		let download = Download(id: id, url: url, onlyArchiving: true)
		download.savedFileURL = url
		downloads.append(download)
		_updateBackgroundAudioState()
		return download
	}
    
	/// Pause and keep resume data so the next start continues from the same offset.
	func pauseDownload(_ download: Download) {
		guard _contains(download), !download.isHandlingPackage, !download.isPaused,
			  !download.isResolvingShare, !download.isPausing, let task = download.task else { return }
		// 先断开旧 task；它的结束回调不能再触碰这一行或相同 URL 的其它行。
		download.task = nil
		download.isPausing = true
		task.cancel(byProducingResumeData: { [weak self, weak download] resumeData in
			DispatchQueue.main.async {
				guard let self, let download, self._contains(download), download.isPausing else { return }
				download.resumeData = resumeData
				download.isPausing = false
				download.isPaused = true
				self.objectWillChange.send()
				self._updateBackgroundAudioState()
			}
		})
	}
	
    func resumeDownload(_ download: Download) {
		guard _contains(download), !download.isHandlingPackage, download.isPaused,
			  !download.isPausing, download.task == nil else { return }
		let task: URLSessionDownloadTask
		if let resumeData = download.resumeData {
			task = _session.downloadTask(withResumeData: resumeData)
		} else {
			task = _session.downloadTask(with: download.url)
		}
		download.resumeData = nil
		download.task = task
		download.isPaused = false
		task.resume()
		_updateBackgroundAudioState()
		objectWillChange.send()
    }
    
    func cancelDownload(_ download: Download) {
		if !Thread.isMainThread {
			DispatchQueue.main.async { self.cancelDownload(download) }
			return
		}
		guard _contains(download), !download.isHandlingPackage else { return }
		let task = download.task
		_finishDownload(download, success: false)
		task?.cancel()
    }
    
	func isManualDownload(_ string: String) -> Bool {
		return string.contains("FeatherManualDownload")
	}
	
	
	private func _contains(_ download: Download) -> Bool {
		downloads.contains { $0 === download }
	}
	
	private func _download(for task: URLSessionDownloadTask) -> Download? {
		downloads.first { $0.task === task }
	}

	private func _finishDownload(_ download: Download, success: Bool) {
		guard _contains(download) else { return }
		download.shareRetry?.cancel()
		download.shareRetry = nil
		download.task = nil
		download.resumeData = nil
		download.isPausing = false
		download.isResolvingShare = false
		download.isTerminal = true
		// Publish a fresh value so iOS 16's List drops the old progress row.
		downloads = downloads.filter { $0 !== download }
		_updateBackgroundAudioState()
		if #available(iOS 26.0, *) {
			BackgroundTaskManager.shared.stopTask(for: download.id, success: success)
		}
	}
}

extension DownloadManager: URLSessionDownloadDelegate {
	
	func handlePachageFile(
		url: URL,
		dl: Download?,
		completion: @escaping (Error?) -> Void
	) {
		FR.handlePackageFileWithImportedBundleId(url, download: dl) { result in
			// Publish the saved file first; the list keeps one row for this path while the task is active.
			IPADownloadManager.shared.loadDownloadedIPAs()
			let err: Error?
			switch result {
			case .success(let importedBundleId):
				err = nil
				if let dl, self._contains(dl) {
					let downloadsDir = URL.documentsDirectory.appendingPathComponent("Downloads")
					let savedInDownloads = url.deletingLastPathComponent().standardizedFileURL.path
						== downloadsDir.standardizedFileURL.path
					self._markCompleted(
						id: dl.id,
						fileName: savedInDownloads ? url.lastPathComponent : nil,
						importedBundleId: importedBundleId
					)
				}
				self._notifyDownloadCompleted(fileName: url.lastPathComponent)
			case .failure(let error):
				err = error
			}
			if let error = err {
				let generator = UINotificationFeedbackGenerator()
				generator.notificationOccurred(.error)
				print("Package handling error: \(error.localizedDescription)")
				let nsError = error as NSError
				if nsError.domain == NSPOSIXErrorDomain && nsError.code == 28 {
					print("No space left on device")
				} else if nsError.domain == NSCocoaErrorDomain {
					print("Cocoa error: \(nsError.localizedDescription)")
				}
				let errorString = String(describing: error)
				if errorString.contains("notEnoughDiskSpace") {
					print("Not enough disk space for extraction")
				} else if errorString.contains("payloadNotFound") {
					print("Payload folder not found in archive")
				}
			}
			if let dl {
				self._finishDownload(dl, success: err == nil)
			}
			completion(err)
		}
	}

	func handlePachageFile(url: URL, dl: Download?) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			self.handlePachageFile(url: url, dl: dl) { err in
				if let error = err {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			}
		}
	}
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		// URLSession 会在此回调返回后删除临时文件；在同一主队列步骤内认领任务、
		// 移动文件并发布实际路径，避免列表扫描看到尚未标记为正在解压的文件。
		DispatchQueue.main.sync {
			guard let download = self._download(for: downloadTask) else { return }
			if let response = downloadTask.response as? HTTPURLResponse,
			   !(200..<300).contains(response.statusCode) {
				self._finishDownload(download, success: false)
				let reason = HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
				Self._showTransferFailure("\(reason) (HTTP \(response.statusCode))")
				return
			}
			if download.shareRetry != nil, let mime = downloadTask.response?.mimeType?.lowercased(),
			   mime.hasPrefix("text/") || mime == "application/xhtml+xml" || mime == "application/json" {
				self._finishDownload(download, success: false)
				Self._showTransferFailure(.localized("The download server did not return an IPA file."))
				return
			}
			let downloadDir = OptionsManager.shared.options.saveAppStoreDownloadsToDownloadsFolder
				? URL.documentsDirectory.appendingPathComponent("Downloads")
				: FileManager.default.temporaryDirectory.appendingPathComponent("FeatherDownloads", isDirectory: true)
			do {
				try FileManager.default.createDirectoryIfNeeded(at: downloadDir)
				let suggestedFileName = downloadTask.response?.suggestedFilename ?? download.url.lastPathComponent
				let preferredName = download.shareRetry == nil ? suggestedFileName
					: Self.sharePackageFileName(suggestedFileName)
				let destinationURL = Self.uniqueDownloadURL(in: downloadDir, preferredName: preferredName)
				try FileManager.default.moveItem(at: location, to: destinationURL)
				download.task = nil
				download.fileName = destinationURL.lastPathComponent
				download.savedFileURL = destinationURL
				download.progress = 1.0
				self.objectWillChange.send()
				self.handlePachageFile(url: destinationURL, dl: download) { _ in }
			} catch {
				self._finishDownload(download, success: false)
				Self.reportDownloadSaveError(error)
			}
		}
	}

	static func reportDownloadSaveError(_ error: Error) {
		print("Error saving downloaded file: \(error.localizedDescription)")
		UINotificationFeedbackGenerator().notificationOccurred(.error)
		UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
	}

	private static func _showTransferFailure(_ message: String) {
		UINotificationFeedbackGenerator().notificationOccurred(.error)
		UIAlertController.showAlertWithOk(title: .localized("Unable to Download"), message: message)
	}

	static func showShareRetryFailure() {
		_showTransferFailure(.localized("No other download server passed certificate validation. Please try again later."))
	}

	static func showInsecureShareDownload() {
		_showTransferFailure(.localized("This download requires a secure HTTPS link."))
	}

	static func sharePackageFileName(_ suggested: String) -> String {
		let fileName = (suggested as NSString).lastPathComponent
		if ["", "/", ".", ".."].contains(fileName) { return "download.ipa" }
		if ["ipa", "tipa"].contains((fileName as NSString).pathExtension.lowercased()) { return fileName }
		// Some signed endpoints identify the package by MIME and omit the extension.
		return "\(fileName).ipa"
	}
	
	/// 在目录中生成不冲突的目标路径（保留原始文件名优先）。
	static func uniqueDownloadURL(in directory: URL, preferredName: String) -> URL {
		let safeName = (preferredName as NSString).lastPathComponent
		let preferred = ["", "/", ".", ".."].contains(safeName) ? "download.ipa" : safeName
		var candidate = directory.appendingPathComponent(preferred)
		if !FileManager.default.fileExists(atPath: candidate.path) {
			return candidate
		}
		let base = (preferred as NSString).deletingPathExtension
		let ext = (preferred as NSString).pathExtension
		var index = 2
		repeat {
			let name = ext.isEmpty ? "\(base)_\(index)" : "\(base)_\(index).\(ext)"
			candidate = directory.appendingPathComponent(name)
			index += 1
		} while FileManager.default.fileExists(atPath: candidate.path)
		return candidate
	}
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        DispatchQueue.main.async {
			guard let download = self._download(for: downloadTask) else { return }
            download.progress = totalBytesExpectedToWrite > 0
			? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
			: 0
            download.bytesDownloaded = totalBytesWritten
            download.totalBytes = totalBytesExpectedToWrite
			// 行进度走 Download.@Published；manager 刷新节流，避免资料库等页卡顿
			let now = CFAbsoluteTimeGetCurrent()
			if now - self._lastProgressPublish >= self._progressPublishInterval {
				self._lastProgressPublish = now
				self.objectWillChange.send()
			}
            if #available(iOS 26.0, *) {
                BackgroundTaskManager.shared.updateProgress(for: download.id, progress: download.overallProgress)
            }
        }
    }
    
	func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
					newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
		DispatchQueue.main.async {
			guard let downloadTask = task as? URLSessionDownloadTask,
				  let download = self._download(for: downloadTask) else {
				completionHandler(nil)
				return
			}
			if download.shareRetry != nil, request.url.map(ShareDownloadRetry.isSecure) != true {
				self._finishDownload(download, success: false)
				completionHandler(nil)
				Self.showInsecureShareDownload()
			} else if let retry = download.shareRetry, let url = request.url, retry.hasFailedHost(url) {
				// The freshly resolved URL may redirect back to a node already rejected by TLS.
				let error = URLError(.serverCertificateUntrusted) as NSError
				self._retryShareDownload(download, retry: retry, error: error, failedURL: url)
				completionHandler(nil)
			} else {
				completionHandler(request)
			}
		}
	}

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let error = error as NSError?,
			  let downloadTask = task as? URLSessionDownloadTask else {
			return
		}
		DispatchQueue.main.async {
			guard let download = self._download(for: downloadTask) else { return }
			if let retry = download.shareRetry, ShareDownloadRetry.isCertificateFailure(error) {
				self._retryShareDownload(download, retry: retry, error: error, failedURL: downloadTask.currentRequest?.url ?? download.url)
				return
			}
			if let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
				download.resumeData = resumeData
				download.task = nil
				download.isPaused = true
				self.objectWillChange.send()
				self._updateBackgroundAudioState()
			} else {
				self._finishDownload(download, success: false)
				if error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled {
					Self._showTransferFailure(error.localizedDescription)
				}
			}
		}
    }

	private func _retryShareDownload(_ download: Download, retry: ShareDownloadRetry, error: NSError, failedURL: URL) {
		let started = retry.retry(error: error, failedURL: failedURL, previousURL: download.url) { [weak self, weak download] candidate in
			guard let self, let download, self._contains(download), download.isResolvingShare else { return }
			guard let candidate else {
				self._finishDownload(download, success: false)
				Self.showShareRetryFailure()
				return
			}
			self._startResolvedTransfer(download, from: candidate)
		}
		if started {
			download.task = nil
			download.resumeData = nil
			download.progress = 0
			download.bytesDownloaded = 0
			download.totalBytes = 0
			download.isResolvingShare = true
			self.objectWillChange.send()
		} else {
			self._finishDownload(download, success: false)
			if retry.hasRetried {
				Self.showShareRetryFailure()
			} else {
				Self._showTransferFailure(error.localizedDescription)
			}
		}
	}

	private func _resolveInitialShare(_ download: Download, retry: ShareDownloadRetry) {
		retry.resolveInitial { [weak self, weak download, weak retry] result in
			guard let self, let download, let retry, self._contains(download), download.isResolvingShare else { return }
			switch result {
			case .success(let candidate):
				self._startResolvedTransfer(download, from: candidate)
			case .failure(let error as NSError) where ShareDownloadRetry.isCertificateFailure(error):
				self._retryShareDownload(download, retry: retry, error: error, failedURL: retry.shareURL)
			case .failure:
				self._finishDownload(download, success: false)
				Self._showTransferFailure(.localized("Could not resolve a download link from this share page. Please try again later."))
			}
		}
	}

	private func _startResolvedTransfer(_ download: Download, from url: URL) {
		// The initial lookup and every replacement keep the same app-level task and row.
		download.url = url
		download.fileName = url.lastPathComponent
		let task = _session.downloadTask(with: url)
		download.task = task
		download.isResolvingShare = false
		objectWillChange.send()
		task.resume()
	}

    private func _notifyDownloadCompleted(fileName: String) {
        guard OptionsManager.shared.options.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = String.localized("Download Completed")
        content.body = fileName
        content.sound = .default
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
        let request = UNNotificationRequest(
            identifier: "download.\(fileName)",
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error { print("Failed to schedule notification: \(error.localizedDescription)") }
        }
    }
}
