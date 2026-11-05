//
//  SourceUnlockStore.swift
//  Ksign
//
//  Persists per-source unlock codes for Chinese software sources.
//

import Foundation

enum SourceUnlockStore {
	private static let prefix = "Feather.sourceUnlockCode."

	static func code(for sourceURL: URL?) -> String? {
		guard let key = storageKey(for: sourceURL) else { return nil }
		let value = UserDefaults.standard.string(forKey: key)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return (value?.isEmpty == false) ? value : nil
	}

	static func setCode(_ code: String?, for sourceURL: URL?) {
		guard let key = storageKey(for: sourceURL) else { return }
		let trimmed = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			UserDefaults.standard.removeObject(forKey: key)
		} else {
			UserDefaults.standard.set(trimmed, forKey: key)
		}
	}

	private static func storageKey(for sourceURL: URL?) -> String? {
		guard let sourceURL else { return nil }
		var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
		components?.query = nil
		components?.fragment = nil
		let normalized = components?.url?.absoluteString ?? sourceURL.absoluteString
		return prefix + normalized
	}
}
