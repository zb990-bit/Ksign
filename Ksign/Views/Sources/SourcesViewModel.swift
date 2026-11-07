//
//  SourcesViewModel.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import Foundation
import AltSourceKit
import SwiftUI
import CryptoKit

// MARK: - Class
final class SourcesViewModel: ObservableObject {
	static let shared = SourcesViewModel()

	private(set) var isFinished = true
	/// Keyed by source URL (or identifier) — never by NSManagedObject identity.
	@Published private(set) var sources: [String: ASRepository] = [:]
	/// Soft refresh banner (does not clear cached list)
	@Published private(set) var isRefreshing = false
	@Published private(set) var lastUpdatedAt: Date? = nil
	/// Bumps on every successful apply so UI reloads even when count is unchanged.
	@Published private(set) var contentRevision: Int = 0

	private let _lastUpdatedKey = "Feather.sourcesLastUpdatedAt"
	private var _activeFetches = 0

	private let _cacheFolder: URL = {
		let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
			?? FileManager.default.temporaryDirectory
		let dir = base.appendingPathComponent("SourceRepos", isDirectory: true)
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}()

	init() {
		if let ts = UserDefaults.standard.object(forKey: _lastUpdatedKey) as? Date {
			lastUpdatedAt = ts
		}
	}

	static func cacheKey(for source: AltSource) -> String? {
		if let url = source.sourceURL?.absoluteString, !url.isEmpty { return url }
		if let id = source.identifier, !id.isEmpty { return id }
		return nil
	}

	static func cacheKey(for url: URL) -> String {
		url.absoluteString
	}

	func repository(for source: AltSource) -> ASRepository? {
		guard let key = Self.cacheKey(for: source) else { return nil }
		return sources[key]
	}

	/// Immediately show a newly added source (already fetched during add) without waiting for network refresh.
	@MainActor
	func applyPreloaded(_ repo: ASRepository, for url: URL, payload: Data? = nil) {
		let key = Self.cacheKey(for: url)
		// Assign a new dictionary so @Published always notifies (in-place subscript may not).
		var next = sources
		// 勿用「无下载链」结果覆盖内存中已解锁数据（无 UDID 的加源请求会抢跑）
		if let existing = next[key],
		   Self._hasDownloadableApps(existing),
		   !Self._hasDownloadableApps(repo) {
			contentRevision &+= 1
			return
		}
		next[key] = repo
		sources = next
		contentRevision &+= 1
		if let payload {
			_saveCache(payload, forKey: key)
		}
	}

	func fetchSources(_ sources: FetchedResults<AltSource>, refresh: Bool = false, batchSize: Int = 8) async {
		await fetchSources(Array(sources), refresh: refresh, batchSize: batchSize)
	}

	func fetchSources(_ sourcesArray: [AltSource], refresh: Bool = false, batchSize: Int = 8) async {
		// Non-refresh: skip if already busy or everything is warm in memory
		if !refresh {
			guard isFinished else { return }
			if !sourcesArray.isEmpty,
			   sourcesArray.allSatisfy({ repository(for: $0) != nil }) {
				// 已有缓存但仍缺下载链、且设备已绑定 UDID：继续拉网，避免首次打开一直显示「解锁」
				let needsUDIDPass = BoundDeviceUDID.current != nil
					&& sourcesArray.contains { src in
						guard let repo = repository(for: src), !repo.apps.isEmpty else { return false }
						return !Self._hasDownloadableApps(repo)
					}
				if !needsUDIDPass {
					return
				}
			}
		}

		guard !sourcesArray.isEmpty else {
			// 首次安装 bootstrap 未完成时可能传入空列表：勿清空已有预加载缓存
			return
		}

		_activeFetches += 1
		isFinished = false
		await MainActor.run { self.isRefreshing = refresh || self.sources.isEmpty }
		defer {
			_activeFetches -= 1
			if _activeFetches == 0 {
				isFinished = true
				Task { @MainActor in self.isRefreshing = false }
			}
		}

		// 1) Instant: hydrate from disk cache (do NOT clear existing memory)
		var hydrated: [String: ASRepository] = [:]
		for source in sourcesArray {
			guard let key = Self.cacheKey(for: source) else { continue }
			if let cached = _loadCache(forKey: key, relativeTo: source.sourceURL) {
				hydrated[key] = cached
			} else if let existing = self.sources[key] {
				hydrated[key] = existing
			}
		}
		if !hydrated.isEmpty {
			await MainActor.run {
				var next = self.sources
				for (key, repo) in hydrated {
					// 保留磁盘/内存里的 downloadURL。切页/refresh 时先 lockedForDisplay
					// 会把已解锁态清成「解锁」，网络稍慢或失败就会一直不稳定。
					// 以带 UDID 的网络结果为准：卡密过期时服务端会返回无地址。
					let existing = next[key]
					if let existing,
					   Self._hasDownloadableApps(existing),
					   !Self._hasDownloadableApps(repo) {
						// 磁盘缓存偏旧（无下载链）但内存已解锁：刷新瞬间保留内存，等网络覆盖
						next[key] = existing
					} else {
						next[key] = repo
					}
				}
				self.sources = next
				self.contentRevision &+= 1
			}
		}

		// 2) Network refresh in batches; replace entries as they arrive (no blank flash)
		var anyNetworkSuccess = false
		for startIndex in stride(from: 0, to: sourcesArray.count, by: batchSize) {
			let endIndex = min(startIndex + batchSize, sourcesArray.count)
			let batch = sourcesArray[startIndex..<endIndex]

			let batchResults = await withTaskGroup(
				of: (String, ASRepository?, Data?).self,
				returning: [(String, ASRepository, Data)].self
			) { group in
				let boundUDID = BoundDeviceUDID.current
				for source in batch {
					group.addTask {
						guard
							let url = source.sourceURL,
							let key = Self.cacheKey(for: source)
						else {
							return ("", nil, nil)
						}
						do {
							// 只带 UDID 拉列表。code= 会走服务端「提交卡密」分支，返回的不是应用 JSON。
							let (repo, payload) = try await ASRepositoryFetcher.fetchPayload(
								from: url,
								udid: boundUDID,
								unlockCode: nil
							)
							return (key, repo, payload)
						} catch {
							return (key, nil, nil)
						}
					}
				}

				var results: [(String, ASRepository, Data)] = []
				for await (key, repo, payload) in group {
					if !key.isEmpty, let repo, let payload {
						results.append((key, repo, payload))
					}
				}
				return results
			}

			if !batchResults.isEmpty {
				anyNetworkSuccess = true
			}

			await MainActor.run {
				guard !batchResults.isEmpty else { return }
				var next = self.sources
				for (key, repo, payload) in batchResults {
					next[key] = repo
					self._saveCache(payload, forKey: key)
					// 同步源站配置的图标/名称到 Core Data，避免列表一直钉死首次添加时的旧图标
					Self._syncSourceMetadata(key: key, repo: repo)
				}
				self.sources = next
				self.contentRevision &+= 1
			}
		}

		if anyNetworkSuccess {
			let now = Date()
			await MainActor.run {
				self.lastUpdatedAt = now
			}
			UserDefaults.standard.set(now, forKey: _lastUpdatedKey)
		}
	}

	// MARK: - Disk cache

	@MainActor
	private static func _syncSourceMetadata(key: String, repo: ASRepository) {
		let sources = Storage.shared.getSources()
		guard let match = sources.first(where: {
			($0.identifier == key)
				|| ($0.sourceURL?.absoluteString == key)
				|| (Self.cacheKey(for: $0) == key)
		}) else { return }
		var dirty = false
		if let name = repo.name, !name.isEmpty, match.name != name {
			match.name = name
			dirty = true
		}
		if let icon = repo.currentIconURL, match.iconURL != icon {
			match.iconURL = icon
			dirty = true
		}
		if dirty {
			Storage.shared.saveContext()
		}
	}

	private static func _hasDownloadableApps(_ repo: ASRepository) -> Bool {
		repo.apps.contains { $0.currentDownloadUrl != nil }
	}

	private func _cacheURL(forKey key: String) -> URL {
		let digest = SHA256.hash(data: Data(key.utf8))
		let name = digest.map { String(format: "%02x", $0) }.joined()
		return _cacheFolder.appendingPathComponent(name).appendingPathExtension("json")
	}

	private func _loadCache(forKey key: String, relativeTo sourceURL: URL?) -> ASRepository? {
		guard
			let data = try? Data(contentsOf: _cacheURL(forKey: key)),
			let base = sourceURL ?? URL(string: key)
		else {
			return nil
		}
		return try? ASRepositoryFetcher.decodeRepository(from: data, relativeTo: base)
	}

	private func _saveCache(_ data: Data, forKey key: String) {
		try? data.write(to: _cacheURL(forKey: key), options: .atomic)
	}
}
