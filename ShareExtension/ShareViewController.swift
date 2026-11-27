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
	private static let inboxFolder = "SharedInbox"
	private static let openURL = URL(string: "playablesign://import-shared")!
	
	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .clear
		Task { await processShare() }
	}
	
	private func processShare() async {
		let urls = await collectSharedFileURLs()
		if urls.isEmpty {
			// 即使没拿到文件，也尝试唤起主 App，避免「点了没反应」
			finish(openHost: true)
			return
		}
		
		_ = saveToSharedInbox(urls)
		// 无论写入是否成功都唤起主 App（写入失败时主 App 会显示空导入）
		finish(openHost: true)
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
			"public.data",
			"public.item",
			"public.content",
			"public.executable",
			"com.apple.mach-o-dylib",
			"com.apple.mach-o-binary",
			UTType.zip.identifier,
			"com.apple.itunes.ipa",
			"public.archive",
		]
		
		// 先按已知类型；再扫 provider 自己声明的类型
		var tried = Set<String>()
		var ordered = typeIds
		for typeId in provider.registeredTypeIdentifiers {
			if !ordered.contains(typeId) {
				ordered.append(typeId)
			}
		}
		
		for typeId in ordered where provider.hasItemConformingToTypeIdentifier(typeId) {
			guard !tried.contains(typeId) else { continue }
			tried.insert(typeId)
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
				if let str = item as? String {
					if let url = URL(string: str), url.isFileURL {
						continuation.resume(returning: url)
						return
					}
					let pathURL = URL(fileURLWithPath: str)
					if FileManager.default.fileExists(atPath: pathURL.path) {
						continuation.resume(returning: pathURL)
						return
					}
				}
				continuation.resume(returning: nil)
			}
		}
	}
	
	@discardableResult
	private func saveToSharedInbox(_ urls: [URL]) -> [URL] {
		guard let groupID = AppGroupResolver.activeGroupID(),
			  let container = FileManager.default.containerURL(
				forSecurityApplicationGroupIdentifier: groupID
			  ) else {
			return []
		}
		
		let inbox = container.appendingPathComponent(Self.inboxFolder, isDirectory: true)
		try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
		
		// 记下实际使用的 group，主 App 侧也会自行探测；这里额外写标记文件方便排查
		let marker = inbox.appendingPathComponent(".group_id")
		try? groupID.data(using: .utf8)?.write(to: marker, options: .atomic)
		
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
		
		openHostApp(Self.openURL) { _ in
			// open 回调后再结束扩展，提高跳转成功率
			DispatchQueue.main.async {
				complete()
			}
		}
	}
	
	private func openHostApp(_ url: URL, completion: @escaping (Bool) -> Void) {
		// 1) 官方接口（部分 iOS 版本对 Share Extension 可用）
		if let context = extensionContext {
			context.open(url) { opened in
				if opened {
					completion(true)
					return
				}
				// 2) responder 链兜底
				DispatchQueue.main.async {
					let ok = self.openURLViaResponder(url)
					completion(ok)
				}
			}
			return
		}
		completion(openURLViaResponder(url))
	}
	
	@discardableResult
	private func openURLViaResponder(_ url: URL) -> Bool {
		var responder: UIResponder? = self
		let openSel = sel_registerName("openURL:")
		let openOptionsSel = sel_registerName("openURL:options:completionHandler:")
		while let r = responder {
			if r.responds(to: openOptionsSel) {
				typealias OpenFn = @convention(c) (AnyObject, Selector, URL, NSDictionary, AnyObject?) -> Void
				let imp = r.method(for: openOptionsSel)
				let fn = unsafeBitCast(imp, to: OpenFn.self)
				fn(r, openOptionsSel, url, [:], nil)
				return true
			}
			if r.responds(to: openSel) {
				r.perform(openSel, with: url)
				return true
			}
			responder = r.next
		}
		return false
	}
}
