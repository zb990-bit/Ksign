//
//  AppUpdateService.swift
//  Ksign
//
//  从 i.kyzsalist.cn 拉取更新提示；后台可开关推送与更新文案。
//

import Foundation
import UIKit
import Combine

struct AppUpdateInfo: Equatable {
	let version: String
	let title: String
	let subtitle: String
	let changelog: String
	let url: URL?
}

@MainActor
final class AppUpdateService: ObservableObject {
	static let shared = AppUpdateService()

	@Published private(set) var pending: AppUpdateInfo?

	private static let skippedVersionKey = "kyq.appUpdate.skippedVersion"
	private var didStart = false

	private let endpoints: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/app-update.php")!,
		URL(string: "https://i.kyzsalist.cn/api/app-update")!,
	]

	func checkOnLaunch() {
		guard !didStart else { return }
		didStart = true
		Task { await refresh() }
	}

	func refresh() async {
		do {
			guard let info = try await fetchRemote() else {
				pending = nil
				return
			}
			let local = Bundle.main.version
			guard Self.isVersion(info.version, newerThan: local) else {
				pending = nil
				return
			}
			let skipped = UserDefaults.standard.string(forKey: Self.skippedVersionKey) ?? ""
			if skipped == info.version {
				pending = nil
				return
			}
			pending = info
		} catch {
			// 网络失败不打扰
			pending = nil
		}
	}

	func dismissLater() {
		if let v = pending?.version {
			UserDefaults.standard.set(v, forKey: Self.skippedVersionKey)
		}
		pending = nil
	}

	func openUpdate() {
		guard let info = pending else { return }
		guard let url = info.url else { return }
		Self.openURL(url, versionHint: info.version)
		pending = nil
	}

	/// 设置页版本卡：优先用 i 站 app-update 下发的默认更新/下载地址，失败回落官网。
	func openConfiguredSite() async {
		if let pendingURL = pending?.url {
			Self.openURL(pendingURL, versionHint: pending?.version)
			return
		}
		if let remoteURL = try? await fetchConfiguredURL() {
			Self.openURL(remoteURL, versionHint: nil)
			return
		}
		if let fallback = URL(string: "https://i.kyzsalist.cn") {
			UIApplication.shared.open(fallback, options: [:], completionHandler: nil)
		}
	}

	private static func openURL(_ url: URL, versionHint: String?) {
		let scheme = (url.scheme ?? "").lowercased()
		if scheme == "itms-services" {
			UIApplication.shared.open(url, options: [:], completionHandler: nil)
			return
		}

		// IPA 直链：应用内下载；其余 http/https 网页地址用系统浏览器打开
		let path = url.path.lowercased()
		let isIPAFile = path.hasSuffix(".ipa") || path.hasSuffix(".tipa")
		if isIPAFile, scheme == "http" || scheme == "https" {
			let suffix = versionHint ?? "site"
			_ = DownloadManager.shared.startDownload(
				from: url,
				id: "AppUpdate_\(suffix)_\(UUID().uuidString)"
			)
			return
		}

		UIApplication.shared.open(url, options: [:], completionHandler: nil)
	}

	private func fetchRemote() async throws -> AppUpdateInfo? {
		let obj = try await fetchRawObject()
		return try Self.parseUpdateInfo(obj)
	}

	/// 读取 i 站配置的更新/下载地址（不要求 enabled / 有新版本）。
	private func fetchConfiguredURL() async throws -> URL? {
		let obj = try await fetchRawObject()
		let code = obj["code"] as? Int ?? 1
		guard code == 0 else { return nil }
		guard let raw = obj["url"] as? String else { return nil }
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		return URL(string: trimmed)
	}

	private func fetchRawObject() async throws -> [String: Any] {
		var lastError: Error?
		for endpoint in endpoints {
			var req = URLRequest(url: endpoint)
			req.timeoutInterval = 12
			req.cachePolicy = .reloadIgnoringLocalCacheData
			req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
			do {
				let (data, response) = try await URLSession.shared.data(for: req)
				guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
					continue
				}
				guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
					throw URLError(.cannotParseResponse)
				}
				return obj
			} catch {
				lastError = error
			}
		}
		if let lastError { throw lastError }
		throw URLError(.badServerResponse)
	}

	private static func parseUpdateInfo(_ obj: [String: Any]) throws -> AppUpdateInfo? {
		let code = obj["code"] as? Int ?? 1
		let enabled = (obj["enabled"] as? Bool) ?? false
		guard code == 0, enabled else { return nil }
		guard let version = (obj["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
			  !version.isEmpty
		else { return nil }

		let title = ((obj["title"] as? String) ?? "发现新版本")
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let subtitle = ((obj["subtitle"] as? String) ?? "有更新可用")
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let changelog = (obj["changelog"] as? String) ?? ""
		var url: URL?
		if let raw = obj["url"] as? String {
			let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty {
				url = URL(string: trimmed)
			}
		}
		return AppUpdateInfo(
			version: version,
			title: title.isEmpty ? "发现新版本" : title,
			subtitle: subtitle.isEmpty ? "有更新可用" : subtitle,
			changelog: changelog,
			url: url
		)
	}

	/// 简易 semver / 点分数字比较：remote > local
	static func isVersion(_ remote: String, newerThan local: String) -> Bool {
		let r = components(remote)
		let l = components(local)
		let n = max(r.count, l.count)
		for i in 0..<n {
			let rv = i < r.count ? r[i] : 0
			let lv = i < l.count ? l[i] : 0
			if rv != lv { return rv > lv }
		}
		return false
	}

	private static func components(_ raw: String) -> [Int] {
		raw.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" })
			.map { Int($0.filter(\.isNumber)) ?? 0 }
	}
}
