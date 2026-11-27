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
        var digest = [UInt8](repeating: 0, count: 16)
        for (index, byte) in key.utf8.enumerated() {
            digest[index % 16] ^= byte
        }
        // 标成 RFC 4122 variant / version 4 形态，仅作稳定 Identifiable，非加密
        digest[6] = (digest[6] & 0x0F) | 0x40
        digest[8] = (digest[8] & 0x3F) | 0x80
        return UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15]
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
