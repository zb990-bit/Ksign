//
//  IPADownloadManager.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import Foundation
import SwiftUI
import WebKit

class IPADownloadManager: NSObject, ObservableObject {
    static let shared = IPADownloadManager()

    @Published var downloadItems: [DownloadItem] = []
    
    var activeItems: [DownloadItem] {
        downloadItems.filter { !$0.isFinished }
    }
    
    var finishedItems: [DownloadItem] {
        downloadItems.filter { $0.isFinished }
    }
    
    private var urlSession: URLSession!
    // 状态只在主队列访问；暂停、继续后，旧 URLSession 回调只能匹配旧任务。
    private var activeDownloads: [UUID: URLSessionDownloadTask] = [:]
    private var pausingItems: Set<UUID> = []
    /// 进度回调很密；按任务节流 UI，避免多任务互相抢刷新
    private var _lastProgressPublishById: [UUID: CFAbsoluteTime] = [:]
    private let _progressPublishInterval: CFAbsoluteTime = 0.25
    
    private override init() {
        super.init()
        setupURLSession()
        loadDownloadedIPAs()
    }
    
    private func setupURLSession() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300 // 5 minutes
        config.waitsForConnectivity = true
        urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func isIPAFile(_ url: URL) -> Bool {
        Self.isIPAFile(url)
    }

    static func isIPAFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "ipa" || ext == "tipa"
    }

    static func manualDownloadURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowercased = trimmed.lowercased()
        if ["http://", "https://", "itms-services:"].contains(where: { lowercased.hasPrefix($0) }) {
            return URL(string: trimmed)
        }
        return URL(string: "https://" + trimmed)
    }

    /// 浏览器 / URL 输入里应直接下载、不要当网页打开的常见二进制扩展名。
    static let downloadableExtensions: Set<String> = [
        "ipa", "tipa",
        "zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "xz",
        "deb", "dylib", "framework",
        "mobileprovision", "p12", "pem", "cer", "crt",
        "plist", "json", "txt", "log",
        "dmg", "pkg", "apk", "exe", "msi",
        "pdf", "mp3", "mp4", "mov", "png", "jpg", "jpeg", "gif", "webp",
    ]

    static func isDownloadableFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        return downloadableExtensions.contains(ext)
    }

    func isDownloadableFile(_ url: URL) -> Bool {
        Self.isDownloadableFile(url)
    }

    /// http(s) 且非直链可下载文件：应用内 WebView 打开（网盘页等）；直链仍走下载。
    static func isBrowsableWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }
        return !isDownloadableFile(url)
    }

    func isBrowsableWebURL(_ url: URL) -> Bool {
        Self.isBrowsableWebURL(url)
    }

    /// 根据 MIME / Content-Disposition 判断响应是否应按文件下载。
    /// 注意：网盘预览 URL 常带 `.zip` 却返回 `text/html`，必须先排除页面类型。
    static func shouldDownloadHTTPResponse(_ response: URLResponse) -> Bool {
        let mime = (response.mimeType ?? "").lowercased()
        if mime.hasPrefix("text/html")
            || mime.hasPrefix("application/xhtml")
            || mime.hasPrefix("text/css")
            || mime.hasPrefix("application/javascript")
            || mime.hasPrefix("text/javascript")
            || mime.hasPrefix("application/json") {
            return false
        }

        if let url = response.url, isDownloadableFile(url) {
            return true
        }

        let alwaysDownloadMIME = [
            "application/zip",
            "application/x-zip-compressed",
            "application/x-7z-compressed",
            "application/x-rar-compressed",
            "application/gzip",
            "application/x-gzip",
            "application/x-tar",
            "application/x-apple-aspen-config",
            "application/x-ios-app",
            "application/vnd.iphone",
            "application/vnd.android.package-archive",
            "application/octet-stream",
            "application/force-download",
        ]
        if alwaysDownloadMIME.contains(where: { mime == $0 || mime.hasPrefix($0) }) {
            // octet-stream 需配合附件头或可识别扩展名，避免误拦普通接口
            if mime == "application/octet-stream" || mime == "application/force-download" {
                if let url = response.url, isDownloadableFile(url) {
                    return true
                }
                if let http = response as? HTTPURLResponse,
                   let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
                   disposition.contains("attachment") || disposition.contains("filename=") {
                    return true
                }
                return false
            }
            return true
        }

        if let http = response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
           disposition.contains("attachment") || disposition.contains("filename=") {
            return true
        }

        return false
    }

    func loadDownloadedIPAs() {
		let apply: () -> Void = { [weak self] in
			guard let self else { return }
			let fileManager = FileManager.default
			let downloadDirectory = URL.documentsDirectory.appendingPathComponent("Downloads")
			
			let activeDownloads = self.downloadItems.filter { !$0.isFinished }
			var nextItems = activeDownloads
			var seenPaths = Set<String>()
			
			do {
				try fileManager.createDirectoryIfNeeded(at: downloadDirectory)
				
				let fileURLs = try fileManager.contentsOfDirectory(
					at: downloadDirectory,
					includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
					options: [.skipsHiddenFiles]
				)
				
				for fileURL in fileURLs {
					let standardized = fileURL.standardizedFileURL
					guard let values = try? standardized.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
						  values.isDirectory == false else { continue }
					let pathKey = standardized.path
					// 低系统偶发重复扫描/路径形式不一致时，避免同文件多行
					guard seenPaths.insert(pathKey).inserted else { continue }
					
					let fileSize = Int64(values.fileSize ?? 0)
					
					let item = DownloadItem(
						id: DownloadItem.stableId(forFileAt: standardized),
						title: standardized.lastPathComponent,
						url: standardized,
						localPath: standardized,
						isFinished: true,
						progress: 1.0,
						totalBytes: fileSize,
						bytesDownloaded: fileSize
					)
					nextItems.append(item)
				}
			} catch {
				print("Failed to load downloaded files: \(error)")
			}
			
			self.downloadItems = nextItems
		}
		
		if Thread.isMainThread {
			apply()
		} else {
			DispatchQueue.main.async(execute: apply)
		}
    }
    
    func startDownload(url: URL, filename: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.startDownload(url: url, filename: filename) }
            return
        }
        let downloadDirectory = URL.documentsDirectory.appendingPathComponent("Downloads")
        let destinationURL = downloadDirectory.appendingPathComponent(filename)
        let item = DownloadItem(
            title: filename,
            url: url,
            localPath: destinationURL,
            isFinished: false,
            progress: 0,
            totalBytes: 0,
            bytesDownloaded: 0
        )
        
        let task = urlSession.downloadTask(with: url)
        activeDownloads[item.id] = task
        downloadItems.insert(item, at: 0)
        task.resume()
    }
    
    
    /// Pause and keep resume data so the next start continues from the same offset.
    func pauseDownload(_ item: DownloadItem) {
        let id = item.id
        guard let task = activeDownloads.removeValue(forKey: id) else { return }
        pausingItems.insert(id)
        task.cancel(byProducingResumeData: { [weak self] resumeData in
            DispatchQueue.main.async {
                guard let self, self.pausingItems.remove(id) != nil,
                      let index = self.downloadItems.firstIndex(where: { $0.id == id && !$0.isFinished }) else { return }
                var updated = self.downloadItems[index]
                updated.resumeData = resumeData
                updated.isPaused = true
                self.downloadItems[index] = updated
            }
        })
    }
    
    func resumeDownload(_ item: DownloadItem) {
        guard activeDownloads[item.id] == nil, !pausingItems.contains(item.id),
              let index = downloadItems.firstIndex(where: { $0.id == item.id && !$0.isFinished && $0.isPaused }) else { return }
        
        var updated = downloadItems[index]
        updated.isPaused = false
        
        let task: URLSessionDownloadTask
        if let resumeData = updated.resumeData {
            task = urlSession.downloadTask(withResumeData: resumeData)
            updated.resumeData = nil
        } else {
            task = urlSession.downloadTask(with: updated.url)
        }
        
        activeDownloads[item.id] = task
        _lastProgressPublishById.removeValue(forKey: item.id)
        downloadItems[index] = updated
        task.resume()
    }
    
    func cancelDownload(_ item: DownloadItem) {
        let task = activeDownloads.removeValue(forKey: item.id)
        pausingItems.remove(item.id)
        _lastProgressPublishById.removeValue(forKey: item.id)
        downloadItems.removeAll { $0.id == item.id && !$0.isFinished }
        task?.cancel()
    }

    private func _itemIndex(for task: URLSessionTask) -> Int? {
        guard let id = activeDownloads.first(where: { $0.value === task })?.key else { return nil }
        return downloadItems.firstIndex { $0.id == id && !$0.isFinished }
    }
    
    /// 仅解析 itms-services 清单里的 IPA 直链，不开始本管理器下载。
    static func resolveITMSIPAURL(
        _ url: URL, session: URLSession = .shared, requireHTTPS: Bool = false,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems,
              let manifestURLString = queryItems.first(where: { $0.name == "url" })?.value,
              let manifestURL = URL(string: manifestURLString) else {
            completion(.failure(NSError(domain: "ITMSError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid manifest URL"])))
            return
        }
        if requireHTTPS, !ShareDownloadRetry.isSecure(manifestURL) {
            completion(.failure(URLError(.secureConnectionFailed)))
            return
        }

        session.dataTask(with: manifestURL) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            if requireHTTPS {
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let responseURL = http.url, ShareDownloadRetry.isSecure(responseURL) else {
                    completion(.failure(URLError(.badServerResponse)))
                    return
                }
            }
            guard let data = data else {
                completion(.failure(NSError(domain: "ITMSError", code: 2, userInfo: [NSLocalizedDescriptionKey: "No data"])))
                return
            }
            Self.parseManifestPlistData(data) { result in
                completion(result.flatMap { ipaURL in
                    !requireHTTPS || ShareDownloadRetry.isSecure(ipaURL)
                        ? .success(ipaURL) : .failure(URLError(.secureConnectionFailed))
                })
            }
        }.resume()
    }

    func handleITMSServicesURL(_ url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        Self.resolveITMSIPAURL(url) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let ipaURL):
                let filename = ipaURL.lastPathComponent.isEmpty ? "app.ipa" : ipaURL.lastPathComponent
                self.startDownload(url: ipaURL, filename: filename)
                completion(.success(filename))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func checkFileTypeAndDownload(url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        if isDownloadableFile(url) {
            let filename = url.lastPathComponent.isEmpty ? "download.bin" : url.lastPathComponent
            startDownload(url: url, filename: filename)
            completion(.success(filename))
        } else {
            completion(.failure(NSError(domain: "FileTypeError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid file type"])))
        }
    }
    
    private func parseManifestPlist(_ data: Data, completion: @escaping (Result<URL, Error>) -> Void) {
        Self.parseManifestPlistData(data, completion: completion)
    }

    private static func parseManifestPlistData(_ data: Data, completion: @escaping (Result<URL, Error>) -> Void) {
        do {
            if let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let items = plist["items"] as? [[String: Any]],
               let firstItem = items.first,
               let assets = firstItem["assets"] as? [[String: Any]] {

                for asset in assets {
                    if let kind = asset["kind"] as? String, kind == "software-package",
                       let urlString = asset["url"] as? String,
                       let url = URL(string: urlString) {
                        completion(.success(url))
                        return
                    }
                }
            }
            completion(.failure(NSError(domain: "ManifestParseError", code: 2, userInfo: [NSLocalizedDescriptionKey: "No IPA URL found"])))
        } catch {
            completion(.failure(error))
        }
    }
}

    // MARK: - URLSessionDownloadDelegate

extension IPADownloadManager: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // 临时文件只在回调返回前有效，文件移动与行状态更新必须一起完成。
        DispatchQueue.main.sync {
            guard let index = self._itemIndex(for: downloadTask) else { return }
            let item = self.downloadItems[index]
            self.activeDownloads.removeValue(forKey: item.id)
            self._lastProgressPublishById.removeValue(forKey: item.id)
            let fileManager = FileManager.default
            let directory = URL.documentsDirectory.appendingPathComponent("Downloads")
            do {
                try fileManager.createDirectoryIfNeeded(at: directory)
                let destination = DownloadManager.uniqueDownloadURL(in: directory, preferredName: item.title)
                try fileManager.moveItem(at: location, to: destination)
                let fileSize = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? Int64)
                    ?? item.bytesDownloaded
                self.downloadItems[index] = DownloadItem(
                    id: DownloadItem.stableId(forFileAt: destination),
                    title: destination.lastPathComponent,
                    url: destination,
                    localPath: destination,
                    isFinished: true,
                    progress: 1,
                    totalBytes: fileSize,
                    bytesDownloaded: fileSize
                )
            } catch {
                self.downloadItems.remove(at: index)
                DownloadManager.reportDownloadSaveError(error)
            }
        }
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let progress = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        
        DispatchQueue.main.async { [weak self] in
            guard let self, let index = self._itemIndex(for: downloadTask) else { return }
            let downloadItemId = self.downloadItems[index].id
            let now = CFAbsoluteTimeGetCurrent()
            // 接近完成时仍立即刷一次，避免卡在 99%
            let force = progress >= 0.999
            let last = self._lastProgressPublishById[downloadItemId] ?? 0
            guard force || now - last >= self._progressPublishInterval else { return }
            self._lastProgressPublishById[downloadItemId] = now
            var item = self.downloadItems[index]
            item.progress = progress
            item.bytesDownloaded = totalBytesWritten
            item.totalBytes = totalBytesExpectedToWrite
            self.downloadItems[index] = item
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError? else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let index = self._itemIndex(for: task) else { return }
            let id = self.downloadItems[index].id
            self.activeDownloads.removeValue(forKey: id)
            self._lastProgressPublishById.removeValue(forKey: id)
            if let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                var item = self.downloadItems[index]
                item.resumeData = resumeData
                item.isPaused = true
                self.downloadItems[index] = item
            } else {
                self.downloadItems.remove(at: index)
            }
        }
    }
}
