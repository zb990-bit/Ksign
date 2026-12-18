//
//  RecommendedSourcesService.swift
//  Ksign
//
//  从 i.kyzsalist.cn 拉取「推荐源」静态列表（名称/图标/地址），不请求源 JSON。
//

import Foundation
import Combine
import CoreData

struct RecommendedSourceItem: Identifiable, Equatable {
	var id: String { url }
	let name: String
	let url: String
	let iconURL: URL?
}

@MainActor
final class RecommendedSourcesService: ObservableObject {
	static let shared = RecommendedSourcesService()

	@Published private(set) var items: [RecommendedSourceItem] = []
	@Published private(set) var isLoading = false

	private let endpoints: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/recommended-sources.php")!,
		URL(string: "https://i.kyzsalist.cn/api/recommended-sources")!,
	]

	private var refreshTask: Task<Void, Never>?

	func refresh() async {
		if let refreshTask {
			await refreshTask.value
			return
		}
		let task = Task { @MainActor in
			await self._refreshBody()
		}
		refreshTask = task
		await task.value
		refreshTask = nil
	}

	private func _refreshBody() async {
		isLoading = true
		defer { isLoading = false }
		do {
			let fetched = try await fetchRemote()
			items = fetched
			// 接口成功才对齐。失败时保留已添加的源和上次推荐列表。
			ServerSourceLedger.applyRecommendedList(fetched.map(\.url))
		} catch {
			if items.isEmpty {
				items = []
			}
		}
	}

	private func fetchRemote() async throws -> [RecommendedSourceItem] {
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
				return try Self.parse(data)
			} catch {
				lastError = error
			}
		}
		if let lastError { throw lastError }
		throw URLError(.badServerResponse)
	}

	private static func parse(_ data: Data) throws -> [RecommendedSourceItem] {
		guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
			throw URLError(.cannotParseResponse)
		}
		let code = obj["code"] as? Int ?? 1
		guard code == 0 else { return [] }
		let enabled = (obj["enabled"] as? Bool) ?? true
		guard enabled else { return [] }
		guard let rows = obj["sources"] as? [[String: Any]] else { return [] }

		var out: [RecommendedSourceItem] = []
		var seen = Set<String>()
		for row in rows {
			guard let rawURL = (row["url"] as? String)?
				.trimmingCharacters(in: .whitespacesAndNewlines),
				  !rawURL.isEmpty,
				  let norm = normalize(rawURL),
				  seen.insert(norm).inserted
			else { continue }
			let name = ((row["name"] as? String) ?? "")
				.trimmingCharacters(in: .whitespacesAndNewlines)
			let iconRaw = ((row["icon"] as? String) ?? "")
				.trimmingCharacters(in: .whitespacesAndNewlines)
			out.append(
				RecommendedSourceItem(
					name: name.isEmpty ? (URL(string: norm)?.host ?? norm) : name,
					url: norm,
					iconURL: iconRaw.isEmpty ? nil : URL(string: iconRaw)
				)
			)
		}
		return out
	}

	static func normalize(_ raw: String?) -> String? {
		guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
			return nil
		}
		while s.hasSuffix("/") { s.removeLast() }
		return s
	}

	static func isAlreadyAdded(_ item: RecommendedSourceItem, among sources: [AltSource]) -> Bool {
		guard let target = normalize(item.url) else { return false }
		for source in sources {
			if let existing = normalize(source.sourceURL?.absoluteString), existing == target {
				return true
			}
			if let id = source.identifier, normalize(id) == target {
				return true
			}
		}
		return false
	}
}
