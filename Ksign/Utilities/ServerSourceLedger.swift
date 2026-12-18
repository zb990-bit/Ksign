//
//  ServerSourceLedger.swift
//  Ksign
//
//  区分三类软件源：
//  - 自动下发的默认源（lastApplied）
//  - 从推荐源点「添加」后，被后台列表登记过的源
//  - 用户用加号、导入或链接自己加的源
//  后台关闭或删除时，只撤前两类。用户自己的源不动。
//  用户亲手删过的下发地址记入跳过名单，同一地址不再自动加回。
//

import CoreData
import Foundation

enum SourceAddOrigin {
	case user
	case managedDefault
}

enum ServerSourceLedger {
	private static let skippedURLsKey = "Feather.defaultSource.skippedURLs"
	private static let lastAppliedKey = "Feather.defaultSource.lastAppliedURL"
	private static let userOwnedKey = "Feather.sources.userOwnedURLs"
	/// 上一次成功拉到的推荐源地址。用来判断后台后来删了哪几条。
	private static let trackedRecommendedKey = "Feather.sources.trackedRecommendedURLs"

	static func normalize(_ raw: String?) -> String? {
		guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
			return nil
		}
		while s.hasSuffix("/") { s.removeLast() }
		return s
	}

	static func isUserOwned(_ raw: String?) -> Bool {
		guard let url = normalize(raw) else { return false }
		return userOwnedSet().contains(url)
	}

	static func isSkipped(_ raw: String?) -> Bool {
		guard let url = normalize(raw) else { return false }
		return skippedSet().contains(url)
	}

	static func managedDefaultURL() -> String? {
		normalize(UserDefaults.standard.string(forKey: lastAppliedKey))
	}

	/// 加号、导入、外链：记成用户自己的源，之后后台不能删。
	static func markUserOwned(_ raw: String?) {
		guard let url = normalize(raw) else { return }
		var owned = userOwnedSet()
		owned.insert(url)
		write(owned, forKey: userOwnedKey)
		var skipped = skippedSet()
		if skipped.remove(url) != nil {
			write(skipped, forKey: skippedURLsKey)
		}
		if managedDefaultURL() == url {
			UserDefaults.standard.removeObject(forKey: lastAppliedKey)
		}
	}

	/// 自动下发成功后记住这条，关闭时只撤它。
	static func markManagedDefault(_ raw: String?) {
		guard let url = normalize(raw), !isUserOwned(url) else { return }
		UserDefaults.standard.set(url, forKey: lastAppliedKey)
	}

	/// 从推荐源点「添加」：纳入后台可撤回的名单，并允许同一地址再次出现。
	static func rememberRecommendedAdd(_ raw: String?) {
		guard let url = normalize(raw), !isUserOwned(url) else { return }
		var tracked = trackedRecommendedSet()
		tracked.insert(url)
		write(tracked, forKey: trackedRecommendedKey)
		var skipped = skippedSet()
		if skipped.remove(url) != nil {
			write(skipped, forKey: skippedURLsKey)
		}
	}

	/// 用户在列表里删除。下发过的地址不再自动加回。
	static func userRemoved(_ raw: String?) {
		guard let url = normalize(raw) else { return }
		var skipped = skippedSet()
		skipped.insert(url)
		write(skipped, forKey: skippedURLsKey)
		var owned = userOwnedSet()
		if owned.remove(url) != nil {
			write(owned, forKey: userOwnedKey)
		}
		if managedDefaultURL() == url {
			UserDefaults.standard.removeObject(forKey: lastAppliedKey)
		}
	}

	/// 关掉自动下发，或后台换成了别的地址：撤掉上次自动加上的那一条。
	@MainActor
	static func removeManagedDefaultSource() {
		guard let url = managedDefaultURL() else { return }
		if isUserOwned(url) {
			UserDefaults.standard.removeObject(forKey: lastAppliedKey)
			return
		}
		if let source = sourceMatching(url) {
			Storage.shared.removeManagedSource(source)
		}
		UserDefaults.standard.removeObject(forKey: lastAppliedKey)
	}

	/// 用本次接口结果对齐推荐源。网络失败时不要调用。
	@MainActor
	static func applyRecommendedList(_ urls: [String]) {
		let fetched = Set(urls.compactMap(normalize))
		let gone = trackedRecommendedSet().subtracting(fetched)
		let protected = managedDefaultURL()
		for url in gone {
			if isUserOwned(url) { continue }
			if url == protected { continue }
			guard let source = sourceMatching(url) else { continue }
			Storage.shared.removeManagedSource(source)
		}
		write(fetched, forKey: trackedRecommendedKey)
	}

	@MainActor
	static func sourceMatching(_ raw: String?) -> AltSource? {
		guard let target = normalize(raw) else { return nil }
		let sources = Storage.shared.getSources()
		if let hit = sources.first(where: { normalize($0.sourceURL?.absoluteString) == target }) {
			return hit
		}
		return sources.first(where: { normalize($0.identifier) == target })
	}

	private static func userOwnedSet() -> Set<String> {
		read(userOwnedKey)
	}

	private static func skippedSet() -> Set<String> {
		read(skippedURLsKey)
	}

	private static func trackedRecommendedSet() -> Set<String> {
		read(trackedRecommendedKey)
	}

	private static func read(_ key: String) -> Set<String> {
		let values = UserDefaults.standard.stringArray(forKey: key) ?? []
		return Set(values.compactMap(normalize))
	}

	private static func write(_ values: Set<String>, forKey key: String) {
		UserDefaults.standard.set(Array(values).sorted(), forKey: key)
	}
}
