//
//  DefaultSourceBootstrap.swift
//  Ksign
//
//  从 i.kyzsalist.cn 拉取后台配置的默认软件源，启动时自动添加。
//

import Foundation
import AltSourceKit

enum DefaultSourceBootstrap {
	/// 优先无后缀路径；失败再试 .php（兼容 nginx 别名未生效时）
	private static let configURLs: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/default-source")!,
		URL(string: "https://i.kyzsalist.cn/api/default-source.php")!,
	]
	private static let fallbackURL = "https://ios.kyzspage.cn/appstore"
	
	private static let skippedURLsKey = "Feather.defaultSource.skippedURLs"
	private static let lastAppliedKey = "Feather.defaultSource.lastAppliedURL"
	
	/// 避免启动 bootstrap 与应用商店首屏同时加源
	@MainActor private static var _inFlight: Task<Void, Never>?
	
	/// App 启动后调用：静默请求配置并添加默认源（已存在 / 用户删过则跳过）。
	static func runIfNeeded() {
		Task { await ensureDefaultSource() }
	}
	
	/// 应用商店首屏可 await：保证默认源加完（或确认已有源）再拉列表，避免一直转圈。
	@discardableResult
	static func ensureDefaultSource() async -> Bool {
		let task: Task<Void, Never> = await MainActor.run {
			if let existing = _inFlight {
				return existing
			}
			let created = Task<Void, Never> {
				await _ensureDefaultSourceBody()
				await MainActor.run { _inFlight = nil }
			}
			_inFlight = created
			return created
		}
		await task.value
		return await MainActor.run { !Storage.shared.getSources().isEmpty }
	}
	
	/// 用户删除源时调用：避免下次启动又自动加回同一地址。
	static func markUserRemoved(sourceURL: URL?) {
		guard let key = normalize(sourceURL?.absoluteString) else { return }
		var skipped = skippedURLSet()
		skipped.insert(key)
		UserDefaults.standard.set(Array(skipped), forKey: skippedURLsKey)
	}
	
	private static func _ensureDefaultSourceBody() async {
		let alreadyHaveSource = await MainActor.run {
			!Storage.shared.getSources().isEmpty
		}
		if alreadyHaveSource { return }
		
		let remoteURL = await fetchConfiguredURL() ?? fallbackURL
		await applyAndWait(urlString: remoteURL)
	}
	
	@MainActor
	private static func applyAndWait(urlString: String) async {
		guard let normalized = normalize(urlString),
			  let url = URL(string: normalized),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https"
		else { return }
		
		if skippedURLSet().contains(normalized) {
			return
		}
		
		if localSourceExists(urlString: normalized) {
			UserDefaults.standard.set(normalized, forKey: lastAppliedKey)
			return
		}
		
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			FR.handleSource(normalized, silent: true) {
				UserDefaults.standard.set(normalized, forKey: lastAppliedKey)
				continuation.resume()
			}
		}
	}
	
	private static func localSourceExists(urlString: String) -> Bool {
		let target = normalize(urlString)
		for source in Storage.shared.getSources() {
			if let existing = normalize(source.sourceURL?.absoluteString),
			   existing == target {
				return true
			}
			if let id = source.identifier, normalize(id) == target {
				return true
			}
		}
		return false
	}
	
	private static func fetchConfiguredURL() async -> String? {
		for configURL in configURLs {
			if let url = await fetchConfiguredURL(from: configURL) {
				return url
			}
		}
		return nil
	}
	
	private static func fetchConfiguredURL(from configURL: URL) async -> String? {
		var request = URLRequest(url: configURL)
		request.timeoutInterval = 12
		request.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
		request.cachePolicy = .reloadIgnoringLocalCacheData
		do {
			let (data, response) = try await URLSession.shared.data(for: request)
			guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
				return nil
			}
			guard
				let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
				let code = obj["code"] as? Int, code == 0,
				(obj["enabled"] as? Bool) ?? true,
				let url = obj["url"] as? String
			else {
				return nil
			}
			return normalize(url)
		} catch {
			return nil
		}
	}
	
	private static func skippedURLSet() -> Set<String> {
		let arr = UserDefaults.standard.stringArray(forKey: skippedURLsKey) ?? []
		return Set(arr.compactMap { normalize($0) })
	}
	
	private static func normalize(_ raw: String?) -> String? {
		guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
			return nil
		}
		while s.hasSuffix("/") { s.removeLast() }
		return s
	}
}
