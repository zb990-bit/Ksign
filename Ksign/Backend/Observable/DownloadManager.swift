//
//  enum.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import Foundation
import Combine
import UIKit
import SwiftUI // For ByteCountFormatter
import UserNotifications

// Import the error handlers module
@_exported import class UIKit.UIImpactFeedbackGenerator

class Download: Identifiable, @unchecked Sendable, ObservableObject {
	@Published var progress: Double = 0.0
	@Published var bytesDownloaded: Int64 = 0
	@Published var totalBytes: Int64 = 0
	@Published var unpackageProgress: Double = 0.0
	@Published var isPaused: Bool = false
	@Published fileprivate(set) var isResolvingShare = false
	fileprivate var shareRetry: ShareDownloadRetry?
	fileprivate var shareNodeURL: URL?
	fileprivate var sharePauseToken: UUID?
	
	var overallProgress: Double {
		onlyArchiving
		? unpackageProgress
		: (0.3 * unpackageProgress) + (0.7 * progress)
	}

	var formattedFileSize: String {
		return totalBytes.formattedByteCount
	}
	
	var progressText: String {
		if isPaused {
			let downloadedStr = bytesDownloaded.formattedByteCount
			let totalStr = totalBytes.formattedByteCount
			return "\(downloadedStr) / \(totalStr) (\(Int(progress * 100))%) · \(String.localized("Paused"))"
		}
		if unpackageProgress > 0 {
			// 下载已完成，正在串行解压入库（多任务时会排队）
			return "\(String.localized("Extracting")) \(Int(unpackageProgress * 100))%"
		}
		let downloadedStr = bytesDownloaded.formattedByteCount
		let totalStr = totalBytes.formattedByteCount
		return "\(downloadedStr) / \(totalStr) (\(Int(progress * 100))%)"
	}
    var task: URLSessionDownloadTask?
    var resumeData: Data?
	
	/// 可变：商店刷新后 uniqueId 可能变，需就地改写以免按钮闪回「获取」
	var id: String
	let url: URL
	/// 展示/去重用文件名；落盘后会更新为 suggestedFilename
	var fileName: String
	/// 实际保存路径（Downloads 或临时目录），用于与已完成列表去重
	var savedFileURL: URL?
	let onlyArchiving: Bool
    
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
	
	@Published var downloads: [Download] = []
	/// Source app ids that finished download+import (show 「完成」)
	@Published private(set) var completedIds: Set<String> = []
	/// completedId → IPA file name under Documents/Downloads (used to clear 「完成」 when package is deleted)
	private var completedFileNames: [String: String] = [:]
	/// completedId → whether handlePackageFile imported into Library (资料库)
	private var completedImportedFlags: [String: Bool] = [:]
	private let _completedIdsKey = "Feather.completedSourceDownloadIds"
	private let _completedFilesKey = "Feather.completedSourceDownloadFiles"
	private let _completedImportedKey = "Feather.completedSourceDownloadImported"
	/// 进度回调很密；节流 manager 级刷新，行内进度仍靠 Download.@Published。
	private var _lastProgressPublish: CFAbsoluteTime = 0
	private let _progressPublishInterval: CFAbsoluteTime = 0.25
	
	var manualDownloads: [Download] {
		downloads.filter { isManualDownload($0.id) }
	}
	
    private var _session: URLSession!
    private var _shareSession: URLSession!
    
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
        _session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        _shareSession = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
		if let saved = UserDefaults.standard.array(forKey: _completedIdsKey) as? [String] {
			completedIds = Set(saved)
		}
		if let savedFiles = UserDefaults.standard.dictionary(forKey: _completedFilesKey) as? [String: String] {
			completedFileNames = savedFiles
		}
		if let savedImported = UserDefaults.standard.dictionary(forKey: _completedImportedKey) as? [String: Bool] {
			completedImportedFlags = savedImported
		}
		reconcileCompletedDownloads()
	}

	func isCompleted(id: String) -> Bool {
		completedIds.contains(id)
	}

	/// IPA file name under Documents/Downloads when the package was kept there; nil if only imported.
	func completedFileName(for id: String) -> String? {
		completedFileNames[id]
	}

	func hasDownloadsIPA(forCompletedId id: String) -> Bool {
		guard let fileName = completedFileNames[id], !fileName.isEmpty else { return false }
		let path = URL.documentsDirectory
			.appendingPathComponent("Downloads")
			.appendingPathComponent(fileName)
			.path
		return FileManager.default.fileExists(atPath: path)
	}

	/// `handlePackageFile` 成功写入资料库时为 true。旧数据无记录时默认 true（完成即曾导入）。
	func wasImportedToLibrary(id: String) -> Bool {
		guard completedIds.contains(id) else { return false }
		return completedImportedFlags[id] ?? true
	}

	func markCompleted(id: String, fileName: String? = nil, importedToLibrary: Bool = true) {
		DispatchQueue.main.async {
			self.completedIds.insert(id)
			self.completedImportedFlags[id] = importedToLibrary
			if let fileName, !fileName.isEmpty {
				self.completedFileNames[id] = fileName
			}
			self._persistCompleted()
			self.objectWillChange.send()
		}
	}

	func clearCompleted(id: String) {
		DispatchQueue.main.async {
			self.completedIds.remove(id)
			self.completedFileNames.removeValue(forKey: id)
			self.completedImportedFlags.removeValue(forKey: id)
			self._persistCompleted()
			self.objectWillChange.send()
		}
	}

	/// Clear 「完成」 when an IPA is removed from the Downloads tab (or Documents/Downloads).
	func clearCompleted(matchingFileName fileName: String) {
		guard !fileName.isEmpty else { return }
		DispatchQueue.main.async {
			var toRemove = Set(self.completedFileNames.compactMap { $0.value == fileName ? $0.key : nil })
			// Fallback: uniqueId embeds the download URL / path
			for id in self.completedIds where id.hasSuffix(fileName) || id.contains("/\(fileName)") {
				toRemove.insert(id)
			}
			guard !toRemove.isEmpty else { return }
			for id in toRemove {
				self.completedIds.remove(id)
				self.completedFileNames.removeValue(forKey: id)
				self.completedImportedFlags.removeValue(forKey: id)
			}
			self._persistCompleted()
			self.objectWillChange.send()
		}
	}

	/// Drop completed entries whose Downloads-folder IPA no longer exists.
	func reconcileCompletedDownloads() {
		let apply: () -> Void = {
			let downloadsDir = URL.documentsDirectory.appendingPathComponent("Downloads")
			let staleIds = self.completedFileNames.compactMap { id, fileName -> String? in
				let path = downloadsDir.appendingPathComponent(fileName).path
				return FileManager.default.fileExists(atPath: path) ? nil : id
			}
			guard !staleIds.isEmpty else { return }
			for id in staleIds {
				self.completedIds.remove(id)
				self.completedFileNames.removeValue(forKey: id)
				self.completedImportedFlags.removeValue(forKey: id)
			}
			self._persistCompleted()
			self.objectWillChange.send()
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
	}
    
    func startDownload(
		from url: URL,
		id: String = UUID().uuidString
	) -> Download {
		let begin: () -> Download = {
			self.clearCompleted(id: id)
			if let existingDownload = self.downloads.first(where: {
				$0.id == id || ($0.shareRetry == nil && $0.url == url)
			}) {
				if existingDownload.id != id {
					existingDownload.id = id
				}
				// 已在下就别再开新 task，否则进度偶发被冲掉/闪回
				if existingDownload.isPaused || existingDownload.task == nil {
					self.resumeDownload(existingDownload)
				}
				self.objectWillChange.send()
				return existingDownload
			}
			print(id)
			let download = Download(id: id, url: url)
			
			let task = self._session.downloadTask(with: url)
			download.task = task
			task.resume()
			
			self.downloads.append(download)
			self.objectWillChange.send()
			if #available(iOS 26.0, *) {
				BackgroundTaskManager.shared.startTask(for: id, filename: url.lastPathComponent)
			} else {
				self._updateBackgroundAudioState()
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

	/// Reserve the store row before resolving. Replacements only change the node and network task.
	@discardableResult
	func startShareDownload(from url: URL, id: String,
							resolve: @escaping ShareDownloadRetry.Resolve = SharePagePackageResolver.resolve) -> Download? {
		if !Thread.isMainThread {
			return DispatchQueue.main.sync { startShareDownload(from: url, id: id, resolve: resolve) }
		}
		if let existing = getDownload(by: id) {
			if existing.isPaused { resumeDownload(existing) }
			return existing
		}
		guard let shareURL = ShareDownloadRetry.backgroundShareURL(from: url),
			  let retry = ShareDownloadRetry(shareURL: shareURL, resolve: resolve) else {
			showShareDownloadError(.localized("This download requires a secure HTTPS link."))
			return nil
		}
		clearCompleted(id: id)
		let download = Download(id: id, url: url)
		if ["", "/"].contains(download.fileName) { download.fileName = "IPA" }
		download.shareRetry = retry
		download.isResolvingShare = true
		downloads.append(download)
		if #available(iOS 26.0, *) {
			BackgroundTaskManager.shared.startTask(for: id, filename: download.fileName)
		} else {
			_updateBackgroundAudioState()
		}
		retry.resolveInitial { [weak self, weak download] result in
			guard let self, let download, download.isResolvingShare,
				  self.downloads.contains(where: { $0 === download }) else { return }
			switch result {
			case .success(let node):
				self.startShareTransfer(download, from: node)
			case .failure(let error as NSError) where ShareDownloadRetry.isCertificateFailure(error):
				self.retryShareDownload(download, error: error, failedURL: shareURL)
			case .failure:
				self.failShareDownload(download, message: .localized("Could not resolve a download link from this share page. Please try again later."))
			}
		}
		return download
	}
	
	/// 按 id，其次按下载 URL 查找（应对商店刷新后 uniqueId 漂移）
	func getDownload(by id: String, url: URL? = nil) -> Download? {
		if let hit = downloads.first(where: { $0.id == id }) {
			return hit
		}
		if let url {
			return downloads.first(where: { $0.shareRetry == nil && $0.url == url })
		}
		return nil
	}
	
	func startArchive(
		from url: URL,
		id: String = UUID().uuidString
	) -> Download {
		let download = Download(id: id, url: url, onlyArchiving: true)
		downloads.append(download)
		_updateBackgroundAudioState()
		return download
	}
    
	/// Pause and keep resume data so the next start continues from the same offset.
	func pauseDownload(_ download: Download) {
		guard !download.onlyArchiving, !download.isPaused, !download.isResolvingShare else { return }
		if download.shareRetry != nil {
			guard let task = download.task else { return }
			let token = UUID()
			download.sharePauseToken = token
			download.task = nil
			download.isPaused = true
			task.cancel(byProducingResumeData: { [weak download] resumeData in
				DispatchQueue.main.async {
					guard let download, download.sharePauseToken == token else { return }
					download.resumeData = resumeData
				}
			})
			objectWillChange.send()
			_updateBackgroundAudioState()
			return
		}
		guard let task = download.task else {
			download.isPaused = true
			objectWillChange.send()
			return
		}
		task.cancel(byProducingResumeData: { [weak self, weak download] resumeData in
			DispatchQueue.main.async {
				guard let self, let download else { return }
				download.resumeData = resumeData
				download.task = nil
				download.isPaused = true
				self.objectWillChange.send()
				self._updateBackgroundAudioState()
			}
		})
	}
	
    func resumeDownload(_ download: Download) {
		if download.shareRetry != nil {
			guard download.isPaused, let node = download.shareNodeURL else { return }
			startShareTransfer(download, from: node)
			_updateBackgroundAudioState()
			return
		}
		download.isPaused = false
        if let resumeData = download.resumeData {
            let task = _session.downloadTask(withResumeData: resumeData)
            download.task = task
			download.resumeData = nil
            task.resume()
            _updateBackgroundAudioState()
			objectWillChange.send()
        } else {
            let task = _session.downloadTask(with: download.url)
            download.task = task
            task.resume()
            _updateBackgroundAudioState()
			objectWillChange.send()
        }
    }
    
    func cancelDownload(_ download: Download) {
		download.shareRetry?.cancel()
		download.isResolvingShare = false
		download.sharePauseToken = nil
        download.task?.cancel()
		download.resumeData = nil
		download.isPaused = false
        
        if let index = downloads.firstIndex(where: { $0.id == download.id }) {
            downloads.remove(at: index)
            _updateBackgroundAudioState()
            if #available(iOS 26.0, *) {
                BackgroundTaskManager.shared.stopTask(for: download.id, success: false)
            }
        }
    }
    
	func isManualDownload(_ string: String) -> Bool {
		return string.contains("FeatherManualDownload")
	}
	
	
	func getDownloadIndex(by id: String) -> Int? {
		return downloads.firstIndex(where: { $0.id == id })
	}
	
	func getDownloadTask(by task: URLSessionDownloadTask) -> Download? {
		return downloads.first(where: { $0.task == task })
	}

	private func startShareTransfer(_ download: Download, from url: URL) {
		download.sharePauseToken = nil
		let task: URLSessionDownloadTask
		if let resumeData = download.resumeData {
			task = _shareSession.downloadTask(withResumeData: resumeData)
		} else {
			task = _shareSession.downloadTask(with: url)
		}
		download.resumeData = nil
		download.shareNodeURL = url
		if !url.lastPathComponent.isEmpty { download.fileName = url.lastPathComponent }
		download.task = task
		download.isPaused = false
		download.isResolvingShare = false
		objectWillChange.send()
		task.resume()
	}

	private func retryShareDownload(_ download: Download, error: NSError, failedURL: URL) {
		let started = download.shareRetry?.retry(error: error, failedURL: failedURL, previousURL: download.shareNodeURL) { [weak self, weak download] node in
			guard let self, let download, download.isResolvingShare,
				  self.downloads.contains(where: { $0 === download }) else { return }
			if let node {
				self.startShareTransfer(download, from: node)
			} else {
				self.failShareDownload(download)
			}
		} ?? false
		if started {
			download.task = nil
			download.resumeData = nil
			download.progress = 0
			download.bytesDownloaded = 0
			download.totalBytes = 0
			download.isResolvingShare = true
			objectWillChange.send()
		} else {
			failShareDownload(download)
		}
	}

	private func failShareDownload(_ download: Download, message: String? = nil) {
		cancelDownload(download)
		showShareDownloadError(message ?? .localized("No other download server passed certificate validation. Please try again later."))
	}

	private func showShareDownloadError(_ message: String) {
		UINotificationFeedbackGenerator().notificationOccurred(.error)
		UIAlertController.showAlertWithOk(title: .localized("Unable to Download"), message: message)
	}
}

extension DownloadManager: URLSessionDownloadDelegate {
	
	func handlePachageFile(
		url: URL,
		dl: Download?,
		completion: @escaping (Error?) -> Void
	) {
		FR.handlePackageFile(url, download: dl) { err in
			if let error = err {
				let generator = UINotificationFeedbackGenerator()
				generator.notificationOccurred(.error)
				print("Package handling error: \(error.localizedDescription)")
				if let nsError = error as? NSError {
					if nsError.domain == NSPOSIXErrorDomain && nsError.code == 28 {
						print("No space left on device")
					} else if nsError.domain == NSCocoaErrorDomain {
						print("Cocoa error: \(nsError.localizedDescription)")
					}
				}
				let errorString = String(describing: error)
				if errorString.contains("notEnoughDiskSpace") {
					print("Not enough disk space for extraction")
				} else if errorString.contains("payloadNotFound") {
					print("Payload folder not found in archive")
				}
			}
			DispatchQueue.main.async {
				// iOS 16：整表替换比 remove(at:) 更能触发 SwiftUI List 刷新，避免「Extracting 100%」残影
				if let dl = dl {
					self.downloads = self.downloads.filter { $0.id != dl.id }
				}
				self._updateBackgroundAudioState()
				self.objectWillChange.send()
				if err == nil {
					if let dl = dl {
						let downloadsDir = URL.documentsDirectory.appendingPathComponent("Downloads")
						let savedInDownloads = url.standardizedFileURL.path.hasPrefix(downloadsDir.standardizedFileURL.path)
						self.markCompleted(
							id: dl.id,
							fileName: savedInDownloads ? url.lastPathComponent : nil
						)
					}
					self._notifyDownloadCompleted(fileName: url.lastPathComponent)
				}
				IPADownloadManager.shared.loadDownloadedIPAs()
				completion(err)
			}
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
		if session === _shareSession {
			// The temporary URL is valid only until the delegate returns.
			let save: () -> Void = {
				guard let download = self.getDownloadTask(by: downloadTask) else { return }
				guard let response = downloadTask.response as? HTTPURLResponse,
					  (200..<300).contains(response.statusCode),
					  response.url.map(ShareDownloadRetry.isSecure) == true else {
					self.failShareDownload(download, message: .localized("The download server did not return an IPA file."))
					return
				}
				let mime = (response.mimeType ?? "").lowercased()
				guard !mime.hasPrefix("text/"), !mime.hasPrefix("application/xhtml"), !mime.hasPrefix("application/json") else {
					self.failShareDownload(download, message: .localized("The download server did not return an IPA file."))
					return
				}
				self.saveDownloadedPackage(download, task: downloadTask, at: location)
			}
			if Thread.isMainThread { save() } else { DispatchQueue.main.sync(execute: save) }
			return
		}
		guard let download = getDownloadTask(by: downloadTask) else { return }
		saveDownloadedPackage(download, task: downloadTask, at: location)
	}

	private func saveDownloadedPackage(_ download: Download, task downloadTask: URLSessionDownloadTask, at location: URL) {
		var downloadDir: URL
		if !OptionsManager.shared.options.saveAppStoreDownloadsToDownloadsFolder {
			let tempDirectory = FileManager.default.temporaryDirectory
			downloadDir = tempDirectory.appendingPathComponent("FeatherDownloads", isDirectory: true)
		} else {
			downloadDir = URL.documentsDirectory.appendingPathComponent("Downloads")
		}
		
		do {
			try FileManager.default.createDirectoryIfNeeded(at: downloadDir)
			var suggestedFileName = downloadTask.response?.suggestedFilename ?? download.fileName
			if download.shareRetry != nil {
				suggestedFileName = (suggestedFileName as NSString).lastPathComponent
				if ["", "/", ".", ".."].contains(suggestedFileName) {
					suggestedFileName = "download.ipa"
				} else if !["ipa", "tipa"].contains((suggestedFileName as NSString).pathExtension.lowercased()) {
					suggestedFileName += ".ipa"
				}
			}
			// 并发完成时避免互相覆盖；解压中的文件也不要被下一任务删掉
			let destinationURL = _uniqueDownloadURL(in: downloadDir, preferredName: suggestedFileName)
			try FileManager.default.moveItem(at: location, to: destinationURL)
			if download.shareRetry != nil {
				download.task = nil
				download.unpackageProgress = 0.01
			}
			DispatchQueue.main.async {
				download.fileName = destinationURL.lastPathComponent
				download.savedFileURL = destinationURL
				download.progress = 1.0
				if download.unpackageProgress <= 0 {
					download.unpackageProgress = 0.01
				}
				// 刷新下载页列表；解压期间由 UI 侧隐藏「已完成」重复行
				IPADownloadManager.shared.loadDownloadedIPAs()
				self.objectWillChange.send()
			}
			self.handlePachageFile(url: destinationURL, dl: download) { err in
				if let error = err {
					print("Error handling downloaded file: \(error.localizedDescription)")
				}
				DispatchQueue.main.async {
					IPADownloadManager.shared.loadDownloadedIPAs()
					self._updateBackgroundAudioState()
					self.objectWillChange.send()
				}
			}
		} catch {
			if download.shareRetry != nil {
				failShareDownload(download, message: error.localizedDescription)
			}
			print("Error handling downloaded file: \(error.localizedDescription)")
		}
	}
	
	/// 在目录中生成不冲突的目标路径（保留原始文件名优先）。
	private func _uniqueDownloadURL(in directory: URL, preferredName: String) -> URL {
		let safeName = (preferredName as NSString).lastPathComponent
		let preferred = safeName.isEmpty ? "download.ipa" : safeName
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
			guard let download = self.getDownloadTask(by: downloadTask) else { return }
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
		guard session === _shareSession else {
			completionHandler(request)
			return
		}
		DispatchQueue.main.async {
			guard let task = task as? URLSessionDownloadTask, let download = self.getDownloadTask(by: task) else {
				completionHandler(nil)
				return
			}
			guard let url = request.url, ShareDownloadRetry.isSecure(url) else {
				completionHandler(nil)
				self.failShareDownload(download, message: .localized("This download requires a secure HTTPS link."))
				return
			}
			if download.shareRetry?.hasFailedHost(url) == true {
				self.retryShareDownload(download, error: URLError(.serverCertificateUntrusted) as NSError, failedURL: url)
				completionHandler(nil)
				return
			}
			completionHandler(request)
		}
	}
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let error = error as NSError?,
			  let downloadTask = task as? URLSessionDownloadTask else {
			return
		}
		if session === _shareSession {
			DispatchQueue.main.async {
				guard let download = self.getDownloadTask(by: downloadTask) else { return }
				if ShareDownloadRetry.isCertificateFailure(error) {
					self.retryShareDownload(download, error: error,
											failedURL: downloadTask.currentRequest?.url ?? download.shareNodeURL ?? download.url)
				} else if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled {
					self.cancelDownload(download)
				} else if let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
					download.resumeData = resumeData
					download.task = nil
					download.isPaused = true
					self.objectWillChange.send()
					self._updateBackgroundAudioState()
				} else {
					self.failShareDownload(download, message: error.localizedDescription)
				}
			}
			return
		}
		
		// Prefer lookup by task; after pause, task may already be cleared — fall back by id map is N/A.
		let download = getDownloadTask(by: downloadTask)
			?? downloads.first(where: { $0.shareRetry == nil && $0.task == nil && $0.isPaused && $0.url == downloadTask.originalRequest?.url })
		
		guard let download else { return }
		
		// Pause / transient cancel with resume data — keep the download entry.
		if let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
			DispatchQueue.main.async {
				download.resumeData = resumeData
				download.task = nil
				download.isPaused = true
				self.objectWillChange.send()
				self._updateBackgroundAudioState()
			}
			return
		}
		
		// Already handled by pauseDownload completion.
		if download.isPaused {
			return
		}
		
		DispatchQueue.main.async {
			if let index = self.getDownloadIndex(by: download.id) {
				self.downloads.remove(at: index)
				self.objectWillChange.send()
				self._updateBackgroundAudioState()
			}
			if #available(iOS 26.0, *) {
				BackgroundTaskManager.shared.stopTask(for: download.id, success: false)
			}
		}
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
