//
//  DownloadItem.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI

struct DownloadItem: Identifiable {
    let id: UUID
    let title: String
    let url: URL
    let localPath: URL
    var isFinished: Bool
    var progress: Double
    var totalBytes: Int64
    var bytesDownloaded: Int64
    var isPaused: Bool = false
    var resumeData: Data? = nil

    init(
        id: UUID = UUID(),
        title: String,
        url: URL,
        localPath: URL,
        isFinished: Bool,
        progress: Double,
        totalBytes: Int64,
        bytesDownloaded: Int64,
        isPaused: Bool = false,
        resumeData: Data? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.localPath = localPath
        self.isFinished = isFinished
        self.progress = progress
        self.totalBytes = totalBytes
        self.bytesDownloaded = bytesDownloaded
        self.isPaused = isPaused
        self.resumeData = resumeData
    }

    /// 已落盘文件用路径生成稳定 id，避免每次扫描目录都换新 UUID 导致列表错乱
    static func stableId(forFileAt path: URL) -> UUID {
        let key = path.standardizedFileURL.path
        var hasher = Hasher()
        hasher.combine(key)
        let hash = hasher.hashValue
        let bytes = withUnsafeBytes(of: hash) { Data($0) }
        var uuidBytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<min(bytes.count, 8) {
            uuidBytes[i] = bytes[i]
            uuidBytes[i + 8] = bytes[i]
        }
        return UUID(uuid: (
            uuidBytes[0], uuidBytes[1], uuidBytes[2], uuidBytes[3],
            uuidBytes[4], uuidBytes[5], uuidBytes[6], uuidBytes[7],
            uuidBytes[8], uuidBytes[9], uuidBytes[10], uuidBytes[11],
            uuidBytes[12], uuidBytes[13], uuidBytes[14], uuidBytes[15]
        ))
    }

    var formattedFileSize: String {
        return totalBytes.formattedByteCount
    }
    
    var progressText: String {
        let downloadedStr = bytesDownloaded.formattedByteCount
        let totalStr = totalBytes.formattedByteCount
        let base = "\(downloadedStr) / \(totalStr) (\(Int(progress * 100))%)"
        if isPaused {
            return "\(base) · \(String.localized("Paused"))"
        }
        return base
    }
}
