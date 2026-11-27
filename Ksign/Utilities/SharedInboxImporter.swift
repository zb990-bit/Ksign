//
//  SharedInboxImporter.swift
//  Ksign
//
//  读取 Share Extension 写入 App Group 的文件并导入主 App。
//

import Foundation
import UIKit

enum SharedInboxImporter {
	private static let inboxFolder = "SharedInbox"
	private static let processingFolder = "SharedInboxProcessing"
	private static let lock = NSLock()
	/// 短窗内只弹一次，挡住 import-shared / 回前台 / onAppear 并发调度
	private static var alertCooldownUntil: Date = .distantPast
	
	/// 把 SharedInbox 里的待处理文件导入资料库 / 文件目录。
	/// 先原子认领再导入，避免 deep link + 回前台重复扫、以及 IPA 异步删源导致双入库 / 双弹窗。
	@discardableResult
	static func importPending(showAlert: Bool = true) -> Int {
		lock.lock()
		let claimed = _claimInboxFiles()
		let shouldAlert: Bool
		if !claimed.isEmpty, showAlert, Date() >= alertCooldownUntil {
			alertCooldownUntil = Date().addingTimeInterval(3)
			shouldAlert = true
		} else {
			shouldAlert = false
		}
		lock.unlock()
		
		guard !claimed.isEmpty else { return 0 }
		
		var count = 0
		for url in claimed {
			let ext = url.pathExtension.lowercased()
			switch ext {
			case "ipa", "tipa":
				FR.handlePackageFile(url) { _ in
					try? FileManager.default.removeItem(at: url)
				}
				count += 1
			default:
				if _copyIntoDocuments(url) {
					try? FileManager.default.removeItem(at: url)
					count += 1
				} else {
					try? FileManager.default.removeItem(at: url)
				}
			}
		}
		
		if count > 0, shouldAlert {
			DispatchQueue.main.async {
				_showImportSuccessAlert()
			}
		}
		return count
	}
	
	/// 立刻把 SharedInbox 文件挪到 Processing，后续扫描看不到，杜绝重复导入。
	private static func _claimInboxFiles() -> [URL] {
		guard let groupID = AppGroupResolver.activeGroupID(),
			  let container = FileManager.default.containerURL(
				forSecurityApplicationGroupIdentifier: groupID
			  ) else {
			return []
		}
		
		let fm = FileManager.default
		let inbox = container.appendingPathComponent(inboxFolder, isDirectory: true)
		let processing = container.appendingPathComponent(processingFolder, isDirectory: true)
		try? fm.createDirectory(at: processing, withIntermediateDirectories: true)
		
		guard let files = try? fm.contentsOfDirectory(
			at: inbox,
			includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
			options: [.skipsHiddenFiles]
		) else {
			return []
		}
		
		var claimed: [URL] = []
		var seenNames = Set<String>()
		var seenFingerprints = Set<String>()
		
		for url in files {
			if url.lastPathComponent.hasPrefix(".") { continue }
			
			let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
			guard isFile else { continue }
			
			let nameKey = url.lastPathComponent.lowercased()
			if seenNames.contains(nameKey) {
				try? fm.removeItem(at: url)
				continue
			}
			
			let fingerprint = _fingerprint(url)
			if seenFingerprints.contains(fingerprint) {
				try? fm.removeItem(at: url)
				continue
			}
			
			let dest = processing.appendingPathComponent(url.lastPathComponent)
			// Processing 里已有同名 → 上一次认领尚未删完，丢掉 inbox 副本，禁止二次入库
			if fm.fileExists(atPath: dest.path) {
				try? fm.removeItem(at: url)
				continue
			}
			
			do {
				try fm.moveItem(at: url, to: dest)
				seenNames.insert(nameKey)
				seenFingerprints.insert(fingerprint)
				claimed.append(dest)
			} catch {
				do {
					try fm.copyItem(at: url, to: dest)
					try? fm.removeItem(at: url)
					// 源删不掉则仍可能被扫到；有 Processing 同名时下次会丢弃
					if fm.fileExists(atPath: url.path) {
						try? fm.removeItem(at: url)
					}
					seenNames.insert(nameKey)
					seenFingerprints.insert(fingerprint)
					claimed.append(dest)
				} catch {
					continue
				}
			}
		}
		return claimed
	}
	
	/// 体积 + 头尾字节，挡住微信等来源「同文件不同临时名」的双附件。
	private static func _fingerprint(_ url: URL) -> String {
		let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
		guard let handle = try? FileHandle(forReadingFrom: url) else {
			return "\(url.lastPathComponent.lowercased())|\(size)"
		}
		defer { try? handle.close() }
		
		let head = (try? handle.read(upToCount: 64)) ?? Data()
		if size > 128 {
			try? handle.seek(toOffset: UInt64(size - 64))
		}
		let tail = (try? handle.read(upToCount: 64)) ?? Data()
		return "\(size)|\(head.base64EncodedString())|\(tail.base64EncodedString())"
	}
	
	private static func _showImportSuccessAlert() {
		guard let presenter = UIApplication.topViewController() else { return }
		if presenter.presentedViewController != nil { return }
		
		let alert = UIAlertController(title: "导入成功", message: nil, preferredStyle: .alert)
		alert.addAction(UIAlertAction(title: "OK", style: .default))
		presenter.present(alert, animated: true)
	}
	
	private static func _copyIntoDocuments(_ url: URL) -> Bool {
		let docs = URL.documentsDirectory
		try? FileManager.default.createDirectoryIfNeeded(at: docs)
		
		var dest = docs.appendingPathComponent(url.lastPathComponent)
		if FileManager.default.fileExists(atPath: dest.path) {
			let base = dest.deletingPathExtension().lastPathComponent
			let ext = dest.pathExtension
			var i = 2
			repeat {
				let name = ext.isEmpty ? "\(base)_\(i)" : "\(base)_\(i).\(ext)"
				dest = docs.appendingPathComponent(name)
				i += 1
			} while FileManager.default.fileExists(atPath: dest.path)
		}
		
		do {
			try FileManager.default.copyItem(at: url, to: dest)
			return true
		} catch {
			return false
		}
	}
}
