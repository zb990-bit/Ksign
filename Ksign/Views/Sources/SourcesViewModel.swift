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
	@Published var sources: [AltSource: ASRepository] = [:]
	/// Soft refresh banner (does not clear cached list)
	@Published private(set) var isRefreshing = false
	@Published private(set) var lastUpdatedAt: Date? = nil

	private let _lastUpdatedKey = "Feather.sourcesLastUpdatedAt"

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

	func fetchSources(_ sources: FetchedResults<AltSource>, refresh: Bool = false, batchSize: Int = 8) async {
		await fetchSources(Array(sources), refresh: refresh, batchSize: batchSize)
	}

	func fetchSources(_ sourcesArray: [AltSource], refresh: Bool = false, batchSize: Int = 8) async {
		guard isFinished else { return }

		guard !sourcesArray.isEmpty else {
			await MainActor.run { self.sources = [:] }
			return
		}

		// Already warm in memory and not an explicit refresh → keep showing
		if !refresh, sourcesArray.allSatisfy({ self.sources[$0] != nil }) {
			return
		}

		isFinished = false
		await MainActor.run { self.isRefreshing = refresh || self.sources.isEmpty }
		defer {
			isFinished = true
			Task { @MainActor in self.isRefreshing = false }
		}

		// 1) Instant: hydrate from disk cache (do NOT clear existing memory)
		var hydrated: [AltSource: ASRepository] = [:]
		for source in sourcesArray {
			if let cached = _loadCache(for: source) {
				hydrated[source] = cached
			} else if let existing = self.sources[source] {
				hydrated[source] = existing
			}
		}
		if !hydrated.isEmpty {
			await MainActor.run {
				for (source, repo) in hydrated {
					// 带 payURL/unlockURL 的中文源：刷新时先锁住下载，等网络结果再放行，避免过期仍能点「获取」
					if refresh, (repo.payURL != nil || repo.unlockURL != nil || repo.sourceURL != nil) {
						let looksChinesePaid = repo.payURL != nil || repo.unlockURL != nil
							|| repo.apps.contains { $0.lock != nil }
						self.sources[source] = looksChinesePaid ? repo.lockedForDisplay() : repo
					} else {
						self.sources[source] = repo
					}
				}
			}
		}

		// 2) Network refresh in batches; replace entries as they arrive (no blank flash)
		var anyNetworkSuccess = false
		for startIndex in stride(from: 0, to: sourcesArray.count, by: batchSize) {
			let endIndex = min(startIndex + batchSize, sourcesArray.count)
			let batch = sourcesArray[startIndex..<endIndex]

			let batchResults = await withTaskGroup(
				of: (AltSource, ASRepository?, Data?).self,
				returning: [(AltSource, ASRepository, Data)].self
			) { group in
				let boundUDID = BoundDeviceUDID.current
				for source in batch {
					group.addTask {
						guard let url = source.sourceURL else {
							return (source, nil, nil)
						}
						do {
							// UDID + 本地保存的解锁码：中文源靠它们下发 downloadURL
							let unlockCode = SourceUnlockStore.code(for: url)
							let (repo, payload) = try await ASRepositoryFetcher.fetchPayload(
								from: url,
								udid: boundUDID,
								unlockCode: unlockCode
							)
							return (source, repo, payload)
						} catch {
							return (source, nil, nil)
						}
					}
				}

				var results: [(AltSource, ASRepository, Data)] = []
				for await (source, repo, payload) in group {
					if let repo, let payload {
						results.append((source, repo, payload))
					}
				}
				return results
			}

			if !batchResults.isEmpty {
				anyNetworkSuccess = true
			}

			await MainActor.run {
				for (source, repo, payload) in batchResults {
					self.sources[source] = repo
					self._saveCache(payload, for: source)
				}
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

	private func _cacheURL(for source: AltSource) -> URL? {
		guard let url = source.sourceURL?.absoluteString.data(using: .utf8) else { return nil }
		let digest = SHA256.hash(data: url)
		let name = digest.map { String(format: "%02x", $0) }.joined()
		return _cacheFolder.appendingPathComponent(name).appendingPathExtension("json")
	}

	private func _loadCache(for source: AltSource) -> ASRepository? {
		guard
			let file = _cacheURL(for: source),
			let data = try? Data(contentsOf: file),
			let sourceURL = source.sourceURL
		else {
			return nil
		}
		return try? ASRepositoryFetcher.decodeRepository(from: data, relativeTo: sourceURL)
	}

	private func _saveCache(_ data: Data, for source: AltSource) {
		guard let file = _cacheURL(for: source) else { return }
		try? data.write(to: file, options: .atomic)
	}
}
