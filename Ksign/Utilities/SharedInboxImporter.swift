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
	
	/// 把 SharedInbox 里的待处理文件导入资料库 / 文件目录。
	@discardableResult
	static func importPending(showAlert: Bool = true) -> Int {
		guard let groupID = AppGroupResolver.activeGroupID(),
			  let container = FileManager.default.containerURL(
				forSecurityApplicationGroupIdentifier: groupID
			  ) else {
			return 0
		}
		
		let inbox = container.appendingPathComponent(inboxFolder, isDirectory: true)
		guard let files = try? FileManager.default.contentsOfDirectory(
			at: inbox,
			includingPropertiesForKeys: [.isRegularFileKey],
			options: [.skipsHiddenFiles]
		) else {
			return 0
		}
		
		var count = 0
		for url in files {
			if url.lastPathComponent.hasPrefix(".") { continue }
			
			let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
			guard isFile else { continue }
			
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
				}
			}
		}
		
		if count > 0, showAlert {
			DispatchQueue.main.async {
				_showImportSuccessAlert()
			}
		}
		return count
	}
	
	private static func _showImportSuccessAlert() {
		guard let presenter = UIApplication.topViewController() else { return }
		
		let alert = UIAlertController(title: "导入成功", message: nil, preferredStyle: .alert)
		
		let paragraph = NSMutableParagraphStyle()
		paragraph.alignment = .center
		paragraph.lineBreakMode = .byClipping
		let message = NSAttributedString(
			string: "文件已导入到文件",
			attributes: [
				.font: UIFont.systemFont(ofSize: 13),
				.paragraphStyle: paragraph,
			]
		)
		alert.setValue(message, forKey: "attributedMessage")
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
