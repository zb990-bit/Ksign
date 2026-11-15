//
//  IPADownloadManager.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import WebKit

class IPADownloadManager: NSObject, ObservableObject {
    @Published var downloadItems: [DownloadItem] = []
    
    var activeItems: [DownloadItem] {
        downloadItems.filter { !$0.isFinished }
    }
    
    var finishedItems: [DownloadItem] {
        downloadItems.filter { $0.isFinished }
    }
    
    private var urlSession: URLSession!
    private var activeDownloads: [Int: String] = [:] // taskIdentifier -> downloadItem.id
    
    override init() {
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
        url.pathExtension.lowercased() == "ipa"
    }

    /// http(s) 且非直链 `.ipa`：应用内 WebView 打开（网盘页等）；直链仍走下载。
    static func isBrowsableWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }
        return !isIPAFile(url)
    }

    func isBrowsableWebURL(_ url: URL) -> Bool {
        Self.isBrowsableWebURL(url)
    }

    func loadDownloadedIPAs() {
        let fileManager = FileManager.default
        
        let downloadDirectory = URL.documentsDirectory.appendingPathComponent("Downloads")
        
        
        let activeDownloads = downloadItems.filter { !$0.isFinished }
        downloadItems.removeAll()
        
        downloadItems.append(contentsOf: activeDownloads)
        
        do {
            try fileManager.createDirectoryIfNeeded(at: downloadDirectory)
            
            let fileURLs = try fileManager.contentsOfDirectory(at: downloadDirectory, includingPropertiesForKeys: [.fileSizeKey], options: [])
            
            for fileURL in fileURLs {
                if isIPAFile(fileURL) {
                    if activeDownloads.contains(where: { $0.localPath == fileURL }) {
                        continue
                    }
                    
                    let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
                    let fileSize = attributes[.size] as? Int64 ?? 0
                    
                    let item = DownloadItem(
                        title: fileURL.lastPathComponent,
                        url: fileURL,
                        localPath: fileURL,
                        isFinished: true,
                        progress: 1.0,
                        totalBytes: fileSize,
                        bytesDownloaded: fileSize
                    )
                    downloadItems.append(item)
                }
            }
            
        } catch {
            print("Failed to load downloaded IPAs: \(error)")
        }
    }
    
    func startDownload(url: URL, filename: String) {
        let fileManager = FileManager.default
        let downloadDirectory = URL.documentsDirectory.appendingPathComponent("Downloads")
        try? fileManager.createDirectoryIfNeeded(at: downloadDirectory)
        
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
        
        DispatchQueue.main.async {
            self.downloadItems.insert(item, at: 0)
        }
        
        let task = urlSession.downloadTask(with: url)
        
        activeDownloads[task.taskIdentifier] = item.id.uuidString
        
        task.resume()
    }
    
    
    /// Pause and keep resume data so the next start continues from the same offset.
    func pauseDownload(_ item: DownloadItem) {
        guard !item.isFinished, !item.isPaused else { return }
        
        urlSession.getAllTasks { [weak self] tasks in
            guard let self else { return }
            guard let task = tasks.first(where: {
                self.activeDownloads[$0.taskIdentifier] == item.id.uuidString
            }) as? URLSessionDownloadTask else {
                DispatchQueue.main.async {
                    if let index = self.downloadItems.firstIndex(where: { $0.id == item.id }) {
                        self.downloadItems[index].isPaused = true
                    }
                }
                return
            }
            
            task.cancel(byProducingResumeData: { [weak self] resumeData in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let index = self.downloadItems.firstIndex(where: { $0.id == item.id }) {
                        var updated = self.downloadItems[index]
                        updated.resumeData = resumeData
                        updated.isPaused = true
                        self.downloadItems[index] = updated
                    }
                    self.activeDownloads.removeValue(forKey: task.taskIdentifier)
                }
            })
        }
    }
    
    func resumeDownload(_ item: DownloadItem) {
        guard !item.isFinished else { return }
        guard let index = downloadItems.firstIndex(where: { $0.id == item.id }) else { return }
        
        var updated = downloadItems[index]
        updated.isPaused = false
        
        let task: URLSessionDownloadTask
        if let resumeData = updated.resumeData {
            task = urlSession.downloadTask(withResumeData: resumeData)
            updated.resumeData = nil
        } else {
            task = urlSession.downloadTask(with: updated.url)
        }
        
        downloadItems[index] = updated
        activeDownloads[task.taskIdentifier] = item.id.uuidString
        task.resume()
    }
    
    func cancelDownload(_ item: DownloadItem) {
        urlSession.getAllTasks { [weak self] tasks in
            guard let self else { return }
            if let task = tasks.first(where: {
                self.activeDownloads[$0.taskIdentifier] == item.id.uuidString
            }) {
                self.activeDownloads.removeValue(forKey: task.taskIdentifier)
                task.cancel()
            }
            DispatchQueue.main.async {
                if let index = self.downloadItems.firstIndex(where: { $0.id == item.id }) {
                    self.downloadItems.remove(at: index)
                }
            }
        }
    }
    
    /// 仅解析 itms-services 清单里的 IPA 直链，不开始本管理器下载。
    static func resolveITMSIPAURL(_ url: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems,
              let manifestURLString = queryItems.first(where: { $0.name == "url" })?.value,
              let manifestURL = URL(string: manifestURLString) else {
            completion(.failure(NSError(domain: "ITMSError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid manifest URL"])))
            return
        }

        URLSession.shared.dataTask(with: manifestURL) { data, _, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let data = data else {
                completion(.failure(NSError(domain: "ITMSError", code: 2, userInfo: [NSLocalizedDescriptionKey: "No data"])))
                return
            }
            Self.parseManifestPlistData(data, completion: completion)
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
        if isIPAFile(url) {
            startDownload(url: url, filename: url.lastPathComponent)
            completion(.success(url.lastPathComponent))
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
        let fileManager = FileManager.default
        guard let downloadItemId = activeDownloads[downloadTask.taskIdentifier],
              let index = downloadItems.firstIndex(where: { $0.id.uuidString == downloadItemId }) else { return }
        
        let item = downloadItems[index]
        
        do {
            if fileManager.fileExists(atPath: item.localPath.path) {
                try fileManager.removeItem(at: item.localPath)
            }
            try fileManager.moveItem(at: location, to: item.localPath)
            
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                
                var updatedItem = item
                updatedItem.isFinished = true
                updatedItem.progress = 1.0
                if let fileSize = try? FileManager.default.attributesOfItem(atPath: item.localPath.path)[.size] as? Int64 {
                    updatedItem.totalBytes = fileSize
                    updatedItem.bytesDownloaded = fileSize
                }
                
                if index < self.downloadItems.count {
                    self.downloadItems[index] = updatedItem
                }
                self.activeDownloads.removeValue(forKey: downloadTask.taskIdentifier)
            }
        } catch {
            print("Error saving downloaded file: \(error)")
            DispatchQueue.main.async { [weak self] in
                self?.downloadItems.remove(at: index)
                self?.activeDownloads.removeValue(forKey: downloadTask.taskIdentifier)
            }
        }
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let downloadItemId = activeDownloads[downloadTask.taskIdentifier],
              let index = downloadItems.firstIndex(where: { $0.id.uuidString == downloadItemId }) else { return }
        
        let progress = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self, index < self.downloadItems.count else { return }
            var item = self.downloadItems[index]
            item.progress = progress
            item.bytesDownloaded = totalBytesWritten
            item.totalBytes = totalBytesExpectedToWrite
            self.downloadItems[index] = item
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError? else {
            activeDownloads.removeValue(forKey: task.taskIdentifier)
            return
        }
        
        guard let downloadItemId = activeDownloads[task.taskIdentifier],
              let index = downloadItems.firstIndex(where: { $0.id.uuidString == downloadItemId }) else {
            activeDownloads.removeValue(forKey: task.taskIdentifier)
            return
        }
        
        // Pause / cancel(byProducingResumeData:) — keep the row and resume offset.
        if let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            DispatchQueue.main.async { [weak self] in
                guard let self, index < self.downloadItems.count else { return }
                var item = self.downloadItems[index]
                item.resumeData = resumeData
                item.isPaused = true
                self.downloadItems[index] = item
                self.activeDownloads.removeValue(forKey: task.taskIdentifier)
            }
            return
        }
        
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Already handled by pauseDownload completion.
            if index < self.downloadItems.count, self.downloadItems[index].isPaused {
                self.activeDownloads.removeValue(forKey: task.taskIdentifier)
                return
            }
            if index < self.downloadItems.count {
                self.downloadItems.remove(at: index)
            }
            self.activeDownloads.removeValue(forKey: task.taskIdentifier)
        }
    }
}
