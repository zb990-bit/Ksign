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
	let build: String?
	let title: String
	let subtitle: String
	let changelog: String
	let url: URL?
	let selfUpdate: Bool
}

@MainActor
final class AppUpdateService: ObservableObject {
	static let shared = AppUpdateService()

	enum CheckStatus: Equatable {
		case idle, checking, checked, failed
	}

	@Published private(set) var latestRelease: AppUpdateInfo?
	@Published private(set) var checkStatus: CheckStatus = .idle
	@Published private(set) var pending: AppUpdateInfo?
	@Published private(set) var isSelfUpdating = false
	@Published private(set) var selfUpdateMessage: String?
	@Published private(set) var completedSelfUpdate: String?

	private static let skippedVersionKey = "kyq.appUpdate.skippedVersion"
	private static let attemptKey = "kyq.appUpdate.attempt.v1"
	private var didStart = false
	private var checkTask: Task<Void, Never>?
	private var skippedKey: String {
		pending.map(Self.skipKey) ?? ""
	}

	private struct Attempt: Codable {
		let id: String
		let version: String
		let build: String
		let startedAt: Date
		var handedOff = false
	}

	private var attempt: Attempt? {
		get {
			guard let data = UserDefaults.standard.data(forKey: Self.attemptKey) else { return nil }
			return try? JSONDecoder().decode(Attempt.self, from: data)
		}
		set {
			if let newValue, let data = try? JSONEncoder().encode(newValue) {
				UserDefaults.standard.set(data, forKey: Self.attemptKey)
			} else {
				UserDefaults.standard.removeObject(forKey: Self.attemptKey)
			}
		}
	}

	static var installedBuild: String {
		Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
	}

	// Browsing Settings must still show an update after dismissing its popup.
	var availableUpdate: AppUpdateInfo? {
		guard let info = latestRelease else { return nil }
		let local = Bundle.main.version
		let isNewer = info.build.map {
			SelfUpdateRelease.newer(version: info.version, build: $0, thanVersion: local, thanBuild: Self.installedBuild)
		} ?? Self.isVersion(info.version, newerThan: local)
		return isNewer ? info : nil
	}

	private let endpoints: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/app-update.php")!,
		URL(string: "https://i.kyzsalist.cn/api/app-update")!,
	]

	func checkOnLaunch() {
		guard !didStart else { return }
		didStart = true
		if let saved = attempt, Storage.shared.isStoreAvailable,
		   SelfUpdateRelease.reached(version: Bundle.main.version, build: Self.installedBuild,
									 targetVersion: saved.version, targetBuild: saved.build) {
			attempt = nil
			if saved.handedOff { completedSelfUpdate = Bundle.main.version }
		}
		Task {
			await refresh()
			guard checkStatus == .checked, let info = availableUpdate,
			      UserDefaults.standard.string(forKey: Self.skippedVersionKey) != Self.skipKey(info)
			else { return }
			showAvailableUpdate()
		}
	}

	func refresh() async {
		if let checkTask {
			await checkTask.value
			return
		}
		checkStatus = .checking
		let task = Task {
			defer { checkTask = nil }
			do {
				latestRelease = try await fetchRemote()
				checkStatus = .checked
			} catch {
				// Keep the last known release if the network is unavailable.
				checkStatus = .failed
			}
		}
		checkTask = task
		await task.value
	}

	func showAvailableUpdate() {
		guard pending == nil, !isSelfUpdating, let info = availableUpdate else { return }
		pending = info
	}

	func dismissLater() {
		guard !isSelfUpdating else { return }
		if pending != nil {
			UserDefaults.standard.set(skippedKey, forKey: Self.skippedVersionKey)
		}
		pending = nil
		selfUpdateMessage = nil
	}

	func openUpdate() {
		guard !isSelfUpdating else { return }
		guard let info = pending else { return }
		guard let url = info.url else { return }
		Self.openURL(url, versionHint: info.version)
		pending = nil
		selfUpdateMessage = nil
	}

	func dismissCompletedSelfUpdate() { completedSelfUpdate = nil }

	/// 证书与描述文件尚未上传（资格检查阶段）时为 false；一旦开始上传或恢复任务即为 true。
	private var selfUpdateSigningStarted = false
	/// 已交给系统安装并即将 exit；保持弹窗锁定直到进程退出。
	private var stayLockedForExit = false

	func beginSelfUpdate() {
		guard !isSelfUpdating, pending?.selfUpdate == true else { return }
		isSelfUpdating = true
		selfUpdateSigningStarted = false
		stayLockedForExit = false
		selfUpdateMessage = "正在检查更新资格…"
		Task {
			defer {
				if !stayLockedForExit {
					isSelfUpdating = false
				}
			}
			do {
				try await performSelfUpdate()
			} catch {
				// 失败后不再自动打开外链，避免一次点击误入未校验地址；用户可主动点「访问官网」。
				let code = (error as? SelfUpdateAPIError)?.code
				let keepsMessage = ["local_save", "busy", "rate_limited", "pending"].contains(code ?? "")
				if !selfUpdateSigningStarted, !keepsMessage, pending?.url != nil {
					selfUpdateMessage = (error as? LocalizedError)?.errorDescription
						?? "KYQ 自更新暂不可用。可点「访问官网」使用原更新地址。"
					return
				}
				selfUpdateMessage = (error as? LocalizedError)?.errorDescription
					?? "暂时无法连接 KYQ。当前可玩签和本地数据未改动。"
			}
		}
	}

	private func performSelfUpdate() async throws {
		guard let udid = BoundDeviceUDID.current else {
			throw SelfUpdateAPIError(code: "device_denied")
		}
		let api = SelfUpdateKYQ()

		if let saved = attempt {
			selfUpdateSigningStarted = true
			do {
				let reply = try await waitForJob(api, id: saved.id, udid: udid)
				try await handOff(reply, for: saved)
			} catch let error as SelfUpdateAPIError {
				if Self.shouldClearAttempt(error, saved: saved) { attempt = nil }
				throw error
			}
			return
		}

		await waitForBoundUDID()
		if let obj = try? await fetchRawObject(), (obj["self_update"] as? Bool) != true {
			throw SelfUpdateAPIError(code: "device_denied")
		}
		let material = try SelfUpdateSigningIdentity.resolve(udid: udid)
		let release = try await api.preflight(
			udid: udid, version: Bundle.main.version, build: Self.installedBuild,
			identity: material.identity
		)
		guard let token = release.uploadToken, let version = release.version, let build = release.build,
		      SelfUpdateRelease.newer(version: version, build: build, thanVersion: Bundle.main.version,
									 thanBuild: Self.installedBuild) else {
			throw SelfUpdateAPIError(code: "no_update")
		}
		if let advertised = pending,
		   !SelfUpdateRelease.reached(version: version, build: build,
									 targetVersion: advertised.version, targetBuild: advertised.build ?? "0") {
			throw SelfUpdateAPIError(code: "release_unavailable")
		}
		// Check the local store before acquiring a short-lived install artifact.
		do { try Storage.shared.flushBeforeSelfUpdate() }
		catch { throw SelfUpdateAPIError(code: "local_save") }
		let saved = Attempt(id: UUID().uuidString.lowercased(), version: version, build: build, startedAt: Date())
		attempt = saved
		selfUpdateSigningStarted = true
		selfUpdateMessage = "KYQ 正在准备签名更新包…"

		do {
			let reply: SelfUpdateKYQ.Response
			do {
				reply = try await api.sign(material, uploadToken: token, id: saved.id, udid: udid)
			} catch let error as SelfUpdateAPIError where error.code == "busy" {
				// KYQ reports busy before accepting an upload. A new user action
				// can take a new ticket without waiting for a nonexistent job.
				attempt = nil
				throw error
			} catch let error as SelfUpdateAPIError where !["pending", "rate_limited"].contains(error.code) {
				if Self.shouldClearAttempt(error, saved: saved) { attempt = nil }
				throw error
			} catch {
				// An interrupted HTTP response is not proof the upload failed.
				let recovered = try await waitForJob(api, id: saved.id, udid: udid)
				try await handOff(recovered, for: saved)
				return
			}
			let ready = reply.status == "pending"
				? try await waitForJob(api, id: saved.id, udid: udid) : reply
			try await handOff(ready, for: saved)
		} catch let error as SelfUpdateAPIError {
			if Self.shouldClearAttempt(error, saved: saved) { attempt = nil }
			throw error
		}
	}

	private func waitForJob(_ api: SelfUpdateKYQ, id: String, udid: String) async throws -> SelfUpdateKYQ.Response {
		var last = SelfUpdateAPIError(code: "pending")
		for i in 0..<4 {
			if i > 0 { try await Task.sleep(nanoseconds: UInt64(i) * 2_000_000_000) }
			do {
				let response = try await api.status(id: id, udid: udid)
				if response.status == "ready" { return response }
				guard response.status == "pending" else {
					throw SelfUpdateAPIError(code: response.code ?? "sign_failed")
				}
				last = SelfUpdateAPIError(code: "pending")
			} catch let error as SelfUpdateAPIError where error.code == "not_found" {
				last = SelfUpdateAPIError(code: "unknown_upload_result")
			} catch is URLError {
				last = SelfUpdateAPIError(code: "unknown_upload_result")
			}
		}
		throw last
	}

	private static func shouldClearAttempt(_ error: SelfUpdateAPIError, saved: Attempt) -> Bool {
		switch error.code {
		case "pending", "busy", "rate_limited", "cannot_open", "local_save",
		     "unauthorized", "invalid_token", "forbidden":
			return false
		case "not_found", "unknown_upload_result":
			// A user can retry from the beginning after an unconfirmed request has
			// had ample time to appear. Never resend during the same user action.
			return Date().timeIntervalSince(saved.startedAt) > 180
		default:
			return true
		}
	}

	private func handOff(_ response: SelfUpdateKYQ.Response, for saved: Attempt) async throws {
		guard response.status == "ready", response.version == saved.version,
		      response.build == saved.build, let manifest = response.manifestURL else {
			throw SelfUpdateAPIError(code: "invalid_manifest")
		}
		let link = try SelfUpdateKYQ.installURL(for: manifest)
		do { try Storage.shared.flushBeforeSelfUpdate() }
		catch { throw SelfUpdateAPIError(code: "local_save") }
		var submitted = saved
		submitted.handedOff = true
		attempt = submitted
		guard await UIApplication.shared.open(link) else {
			attempt = saved
			throw SelfUpdateAPIError(code: "cannot_open")
		}
		// 系统安装框没有回调；稍等弹窗出现后退出，便于覆盖正在运行的包。
		stayLockedForExit = true
		selfUpdateMessage = "已交给 iOS 安装。请在弹窗中点「安装」；可玩签将自动退出以便覆盖，完成后请重新打开。"
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: 2_000_000_000)
			exit(0)
		}
	}

	/// 关于应用页的手动下载入口：优先用 i 站地址，失败回落官网。
	func openConfiguredSite() async {
		if let release = pending ?? latestRelease, let url = release.url {
			Self.openURL(url, versionHint: release.version)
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
		guard let safe = allowedUpdateURL(url) else { return }
		let scheme = (safe.scheme ?? "").lowercased()
		// IPA 直链：应用内下载；其余 https 网页用系统浏览器打开
		let path = safe.path.lowercased()
		let isIPAFile = path.hasSuffix(".ipa") || path.hasSuffix(".tipa")
		if isIPAFile, scheme == "https" {
			let suffix = versionHint ?? "site"
			_ = DownloadManager.shared.startDownload(
				from: safe,
				id: "AppUpdate_\(suffix)_\(UUID().uuidString)"
			)
			return
		}
		UIApplication.shared.open(safe, options: [:], completionHandler: nil)
	}

	/// 与 i 站白名单一致：仅 https，主机属于可玩签相关域名。
	private static func allowedUpdateURL(_ url: URL?) -> URL? {
		guard let url,
		      let scheme = url.scheme?.lowercased(), scheme == "https",
		      let host = url.host?.lowercased(), !host.isEmpty,
		      url.user == nil, url.password == nil else { return nil }
		let suffixes = ["kyzsalist.cn", "kyzsapp.com", "kyzsapp.cn", "kyzspage.cn"]
		guard suffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
		return url
	}

	private func fetchRemote() async throws -> AppUpdateInfo? {
		await waitForBoundUDID()
		let obj = try await fetchRawObject()
		return try Self.parseUpdateInfo(obj)
	}

	/// 安装包里通常立刻能读到 UDID；设置里后补的号可能稍晚，短等几次再决定在线更新资格。
	private func waitForBoundUDID() async {
		if BoundDeviceUDID.current != nil { return }
		for _ in 0..<8 {
			try? await Task.sleep(nanoseconds: 250_000_000)
			if BoundDeviceUDID.current != nil { return }
		}
	}

	/// 读取 i 站配置的更新/下载地址（不要求 enabled / 有新版本）。
	private func fetchConfiguredURL() async throws -> URL? {
		let obj = try await fetchRawObject()
		let code = obj["code"] as? Int ?? 1
		guard code == 0 else { return nil }
		guard let raw = obj["url"] as? String else { return nil }
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		return Self.allowedUpdateURL(URL(string: trimmed))
	}

	private func fetchRawObject() async throws -> [String: Any] {
		var lastError: Error?
		for endpoint in endpoints {
			var req = URLRequest(url: Self.updateCheckURL(endpoint))
			req.timeoutInterval = 12
			req.cachePolicy = .reloadIgnoringLocalCacheData
			req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
			if let udid = BoundDeviceUDID.current {
				req.setValue(udid, forHTTPHeaderField: "X-Ksign-UDID")
			}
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
				url = Self.allowedUpdateURL(URL(string: trimmed))
			}
		}
		return AppUpdateInfo(
			version: version,
			build: obj["build"] as? String,
			title: title.isEmpty ? "发现新版本" : title,
			subtitle: subtitle.isEmpty ? "有更新可用" : subtitle,
			changelog: changelog,
			url: url,
			selfUpdate: (obj["self_update"] as? Bool) == true
		)
	}

	private static func updateCheckURL(_ endpoint: URL) -> URL {
		guard let udid = BoundDeviceUDID.current,
		      var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
		else { return endpoint }
		var items = parts.queryItems ?? []
		items.removeAll { $0.name == "udid" }
		items.append(URLQueryItem(name: "udid", value: udid))
		parts.queryItems = items
		return parts.url ?? endpoint
	}

	private static func skipKey(_ info: AppUpdateInfo) -> String {
		guard let build = info.build else { return info.version }
		return "\(info.version)+\(build)"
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
