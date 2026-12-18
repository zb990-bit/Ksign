//
//  DefaultSourceBootstrap.swift
//  Ksign
//
//  按后台开关对齐默认源和推荐源。
//  关闭自动下发只撤掉上次自动加上的那一条，不再改用写死地址。
//  请求失败时保持本地现状。应用商店拉软件列表不等这条对齐。
//

import Foundation
import AltSourceKit

enum DefaultSourceBootstrap {
	/// 优先无后缀路径；失败再试 .php（兼容 nginx 别名未生效时）
	private static let configURLs: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/default-source")!,
		URL(string: "https://i.kyzsalist.cn/api/default-source.php")!,
	]

	private enum RemoteConfig {
		case enabled(String)
		case disabled
		case unavailable
	}

	/// 避免启动和软件源页同时各拉一次默认源。
	@MainActor private static var _defaultInFlight: Task<Void, Never>?

	/// App 启动后调用。对齐放到后台，不挡住应用商店拉软件列表。
	static func runIfNeeded() {
		Task { await reconcile() }
	}

	/// 按后台当前配置对齐默认源和推荐源。
	static func reconcile() async {
		await syncDefaultSource()
		await RecommendedSourcesService.shared.refresh()
	}

	/// 只等默认源接口。应用商店在本地还没有源时用它把第一条源加上，不等推荐源。
	static func syncDefaultSource() async {
		let task: Task<Void, Never> = await MainActor.run {
			if let existing = _defaultInFlight {
				return existing
			}
			let created = Task { @MainActor in
				await _syncDefaultSource()
				_defaultInFlight = nil
			}
			_defaultInFlight = created
			return created
		}
		await task.value
	}

	@MainActor
	private static func _syncDefaultSource() async {
		switch await fetchRemote() {
		case .unavailable:
			return
		case .disabled:
			ServerSourceLedger.removeManagedDefaultSource()
		case .enabled(let url):
			await applyEnabled(url)
		}
	}

	@MainActor
	private static func applyEnabled(_ raw: String) async {
		guard let normalized = ServerSourceLedger.normalize(raw) else { return }
		let previous = ServerSourceLedger.managedDefaultURL()
		if let previous, previous != normalized {
			ServerSourceLedger.removeManagedDefaultSource()
		}
		if ServerSourceLedger.isUserOwned(normalized) || ServerSourceLedger.isSkipped(normalized) {
			return
		}
		if ServerSourceLedger.sourceMatching(normalized) != nil {
			// 已经有这条地址：只有上次自动下发记下的才继续归后台管。
			// 用户自己加过的同一地址不要改判成下发源，否则关闭时会被删掉。
			if ServerSourceLedger.managedDefaultURL() == normalized {
				return
			}
			ServerSourceLedger.markUserOwned(normalized)
			return
		}
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			FR.handleSource(normalized, silent: true, origin: .managedDefault) {
				continuation.resume()
			}
		}
	}

	private static func fetchRemote() async -> RemoteConfig {
		var sawDisabled = false
		for configURL in configURLs {
			switch await fetchRemote(from: configURL) {
			case .enabled(let url):
				return .enabled(url)
			case .disabled:
				sawDisabled = true
			case .unavailable:
				continue
			}
		}
		return sawDisabled ? .disabled : .unavailable
	}

	private static func fetchRemote(from configURL: URL) async -> RemoteConfig {
		var request = URLRequest(url: configURL)
		request.timeoutInterval = 12
		request.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
		request.cachePolicy = .reloadIgnoringLocalCacheData
		do {
			let (data, response) = try await URLSession.shared.data(for: request)
			guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
				return .unavailable
			}
			guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
				return .unavailable
			}
			if (obj["enabled"] as? Bool) == false {
				return .disabled
			}
			let code = obj["code"] as? Int
			guard code == 0,
				  let url = obj["url"] as? String,
				  let normalized = ServerSourceLedger.normalize(url)
			else {
				// 接口明确拒绝（关闭或地址无效）时不要再塞备用源。
				if code != nil || obj["enabled"] != nil {
					return .disabled
				}
				return .unavailable
			}
			return .enabled(normalized)
		} catch {
			return .unavailable
		}
	}
}
