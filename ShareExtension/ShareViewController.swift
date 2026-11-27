//
//  ShareViewController.swift
//  ShareExtension
//
//  系统分享面板 → 写入 App Group → 唤起主 App 导入。
//

import UIKit
import UniformTypeIdentifiers
import MobileCoreServices

final class ShareViewController: UIViewController {
	private static let appGroupID = "group.cn.kyzsalist.PlayableSign"
	private static let inboxFolder = "SharedInbox"
	private static let openURL = URL(string: "playablesign://import-shared")!
	
	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .clear
		Task { await processShare() }
	}
	
	private func processShare() async {
		let urls = await collectSharedFileURLs()
		guard !urls.isEmpty else {
			finish(openHost: false)
			return
		}
		
		let saved = saveToSharedInbox(urls)
		finish(openHost: !saved.isEmpty)
	}
	
	private func collectSharedFileURLs() async -> [URL] {
		guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
			return []
		}
		
		var results: [URL] = []
		for item in items {
			guard let attachments = item.attachments else { continue }
			for provider in attachments {
				if let url = await loadFileURL(from: provider) {
					results.append(url)
				}
			}
		}
		return results
	}
	
	private func loadFileURL(from provider: NSItemProvider) async -> URL? {
		let typeIds = [
			UTType.fileURL.identifier,
			UTType.url.identifier,
			"public.file-url",
			"public.url",
			UTType.data.identifier,
			UTType.item.identifier,
			UTType.zip.identifier,
			"com.apple.itunes.ipa",
		]
		
		for typeId in typeIds where provider.hasItemConformingToTypeIdentifier(typeId) {
			if let url = await loadURL(provider: provider, typeId: typeId) {
				return url
			}
		}
		return nil
	}
	
	private func loadURL(provider: NSItemProvider, typeId: String) async -> URL? {
		await withCheckedContinuation { continuation in
			provider.loadItem(forTypeIdentifier: typeId, options: nil) { item, _ in
				if let url = item as? URL {
					continuation.resume(returning: url)
					return
				}
				if let data = item as? Data {
					let suggested = provider.suggestedName ?? "shared.bin"
					let tmp = FileManager.default.temporaryDirectory
						.appendingPathComponent(suggested)
					do {
						try data.write(to: tmp, options: .atomic)
						continuation.resume(returning: tmp)
					} catch {
						continuation.resume(returning: nil)
					}
					return
				}
				if let str = item as? String, let url = URL(string: str), url.isFileURL {
					continuation.resume(returning: url)
					return
				}
				continuation.resume(returning: nil)
			}
		}
	}
	
	@discardableResult
	private func saveToSharedInbox(_ urls: [URL]) -> [URL] {
		guard let container = FileManager.default.containerURL(
			forSecurityApplicationGroupIdentifier: Self.appGroupID
		) else {
			return []
		}
		
		let inbox = container.appendingPathComponent(Self.inboxFolder, isDirectory: true)
		try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
		
		var saved: [URL] = []
		for url in urls {
			let scoped = url.startAccessingSecurityScopedResource()
			defer { if scoped { url.stopAccessingSecurityScopedResource() } }
			
			let name = url.lastPathComponent.isEmpty ? UUID().uuidString : url.lastPathComponent
			var dest = inbox.appendingPathComponent(name)
			if FileManager.default.fileExists(atPath: dest.path) {
				let base = dest.deletingPathExtension().lastPathComponent
				let ext = dest.pathExtension
				var i = 2
				repeat {
					let n = ext.isEmpty ? "\(base)_\(i)" : "\(base)_\(i).\(ext)"
					dest = inbox.appendingPathComponent(n)
					i += 1
				} while FileManager.default.fileExists(atPath: dest.path)
			}
			
			do {
				if FileManager.default.fileExists(atPath: url.path) {
					try FileManager.default.copyItem(at: url, to: dest)
				} else {
					let data = try Data(contentsOf: url)
					try data.write(to: dest, options: .atomic)
				}
				saved.append(dest)
			} catch {
				continue
			}
		}
		return saved
	}
	
	private func finish(openHost: Bool) {
		let complete: () -> Void = { [weak self] in
			self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
		}
		
		guard openHost else {
			complete()
			return
		}
		
		// Share Extension 上 extensionContext.open 常失败，用 responder 链兜底
		openHostApp(Self.openURL)
		// 稍等再结束，给系统一点时间切换到主 App
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
			complete()
		}
	}
	
	private func openHostApp(_ url: URL) {
		var responder: UIResponder? = self
		let sel = sel_registerName("openURL:")
		while let r = responder {
			if r.responds(to: sel) {
				r.perform(sel, with: url)
				return
			}
			responder = r.next
		}
		extensionContext?.open(url, completionHandler: { _ in })
	}
}
