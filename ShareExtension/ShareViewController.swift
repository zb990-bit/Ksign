//
//  ShareViewController.swift
//  ShareExtension
//
//  系统分享面板 → 写入 App Group → 唤起主 App 导入。
//

import UIKit
import UniformTypeIdentifiers
import MobileCoreServices
import ObjectiveC

final class ShareViewController: UIViewController {
	private static let inboxFolder = "SharedInbox"
	private static let openURLs: [URL] = [
		URL(string: "playablesign://import-shared")!,
		URL(string: "ksign://import-shared")!,
		URL(string: "esign://import-shared")!,
	]
	
	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .clear
		Task { await processShare() }
	}
	
	private func processShare() async {
		let urls = await collectSharedFileURLs()
		if !urls.isEmpty {
			_ = saveToSharedInbox(urls)
		}
		// 无论是否拿到文件都尝试跳回主 App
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
		
		let marker = inbox.appendingPathComponent(".group_id")
		try? groupID.data(using: .utf8)?.write(to: marker, options: .atomic)
		
		var saved: [URL] = []
		var savedNames = Set<String>()
		var savedFingerprints = Set<String>()
		for url in urls {
			let scoped = url.startAccessingSecurityScopedResource()
			defer { if scoped { url.stopAccessingSecurityScopedResource() } }
			
			let name = url.lastPathComponent.isEmpty ? UUID().uuidString : url.lastPathComponent
			// 同名 / 同内容只存一份，避免微信等来源双 attachment 导致资料库重复
			let nameKey = name.lowercased()
			if savedNames.contains(nameKey) { continue }
			if FileManager.default.fileExists(atPath: inbox.appendingPathComponent(name).path) {
				savedNames.insert(nameKey)
				continue
			}
			let fingerprint = Self.fileFingerprint(url)
			if savedFingerprints.contains(fingerprint) { continue }
			
			savedNames.insert(nameKey)
			savedFingerprints.insert(fingerprint)
			
			let dest = inbox.appendingPathComponent(name)
			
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
	
	private static func fileFingerprint(_ url: URL) -> String {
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
	
	private func finish(openHost: Bool) {
		let complete: () -> Void = { [weak self] in
			self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
		}
		
		guard openHost else {
			complete()
			return
		}
		
		// 先跳转，稍后再结束扩展，避免系统立刻拆掉扩展导致跳转被取消
		openHostApp { _ in
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
				complete()
			}
		}
	}
	
	private func openHostApp(completion: @escaping (Bool) -> Void) {
		// 1) UIApplication.open（运行时取 sharedApplication，Share Extension 最稳）
		for url in Self.openURLs {
			if openViaSharedApplication(url) {
				completion(true)
				return
			}
		}
		
		// 2) KYQ 重签后 URL Scheme 常失效 → 用宿主 Bundle ID 直开
		if openHostViaWorkspace() {
			completion(true)
			return
		}
		
		// 3) extensionContext.open
		if let context = extensionContext {
			context.open(Self.openURLs[0]) { opened in
				if opened {
					completion(true)
					return
				}
				DispatchQueue.main.async {
					completion(self.openURLViaResponder(Self.openURLs[0]))
				}
			}
			return
		}
		
		completion(openURLViaResponder(Self.openURLs[0]))
	}
	
	/// 运行时调用 UIApplication.shared.open，绕过 appex 对 UIApplication.shared 的编译限制。
	@discardableResult
	private func openViaSharedApplication(_ url: URL) -> Bool {
		guard let appClass = NSClassFromString("UIApplication") else { return false }
		let sharedSel = NSSelectorFromString("sharedApplication")
		guard let unmanaged = (appClass as AnyObject).perform(sharedSel),
			  let app = unmanaged.takeUnretainedValue() as? UIApplication
		else { return false }
		
		if app.responds(to: #selector(UIApplication.open(_:options:completionHandler:))) {
			app.open(url, options: [:], completionHandler: nil)
			return true
		}
		
		let openSel = sel_registerName("openURL:")
		if app.responds(to: openSel) {
			_ = app.perform(openSel, with: url)
			return true
		}
		return false
	}
	
	/// LSApplicationWorkspace.openApplicationWithBundleID: —— KYQ 改 Bundle ID / URL Scheme 后仍可用。
	@discardableResult
	private func openHostViaWorkspace() -> Bool {
		guard let hostID = hostBundleIdentifier(),
			  let workspaceClass = NSClassFromString("LSApplicationWorkspace")
		else { return false }
		
		let defaultSel = NSSelectorFromString("defaultWorkspace")
		guard let unmanaged = (workspaceClass as AnyObject).perform(defaultSel) else { return false }
		let workspace = unmanaged.takeUnretainedValue() as AnyObject
		let openSel = NSSelectorFromString("openApplicationWithBundleID:")
		guard workspace.responds(to: openSel) else { return false }
		_ = workspace.perform(openSel, with: hostID)
		return true
	}
	
	/// cn.xxx.PlayableSign.ShareExtension → cn.xxx.PlayableSign（KYQ 改写后仍成立）
	private func hostBundleIdentifier() -> String? {
		guard let id = Bundle.main.bundleIdentifier, !id.isEmpty else { return nil }
		if id.hasSuffix(".ShareExtension") {
			return String(id.dropLast(".ShareExtension".count))
		}
		let parts = id.split(separator: ".")
		guard parts.count > 1 else { return id }
		return parts.dropLast().joined(separator: ".")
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
