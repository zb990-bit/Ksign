//
//  BoundDeviceUDID.swift
//  Ksign
//
//  Bound UDID from signed package / settings (for source unlock requests).
//

import Foundation

extension Notification.Name {
	static let boundDeviceUDIDDidChange = Notification.Name("kyq.bound.udid.didChange")
}

enum BoundDeviceUDID {
	static let defaultsKey = "kyq.bound.udid"

	static var current: String? {
		let candidates: [String?] = [
			Bundle.main.object(forInfoDictionaryKey: "com.yyy.sign.udid") as? String,
			Bundle.main.object(forInfoDictionaryKey: "com.kyq.sign.udid") as? String,
			UserDefaults.standard.string(forKey: defaultsKey),
			_bundledFileUDID(),
		]
		for raw in candidates {
			let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			if value.count == 25 || value.count == 40 {
				return value
			}
		}
		return nil
	}

	private static func _bundledFileUDID() -> String? {
		let urls: [URL?] = [
			Bundle.main.bundleURL.appendingPathComponent("kyq-udid.txt"),
			Bundle.main.url(forResource: "kyq-udid", withExtension: "txt"),
		]
		for url in urls {
			guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
			let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
			if !value.isEmpty { return value }
		}
		return nil
	}
}
