//
//  RemoteSilentPluginsService.swift
//  Ksign
//
//  从 i.kyzsalist.cn 拉取默认插件到隐藏目录；签名时按开关静默注入（UI 不展示）。
//  zip 会解压出 .framework / .dylib / .deb 再交给注入链路。
//

import Foundation
import CryptoKit
import OSLog
import Zip
import SWCompression
import ArArchiveKit

enum RemoteSilentPluginMatchMode: String, Equatable {
	case all
	case bundleId = "bundle_id"

	static func parse(_ raw: String?) -> RemoteSilentPluginMatchMode {
		switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
		case "bundle_id":
			return .bundleId
		default:
			return .all
		}
	}
}

struct RemoteSilentPluginItem: Equatable {
	let id: String
	let name: String
	/// 可空：仅配 Info.plist Key-Value、无插件文件时
	let url: URL?
	let sha256: String?
	let filename: String
	/// all = 任意包；bundle_id = 仅匹配 bundleIds
	let matchMode: RemoteSilentPluginMatchMode
	let bundleIds: [String]
	/// 静默写入 Info.plist 的 Key-Value（签名页不展示）；用户本地 KV 优先覆盖
	let infoPlistChanges: [String: String]

	var hasFilePayload: Bool {
		url != nil && !filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	func matches(bundleId: String?, displayName: String? = nil) -> Bool {
		_ = displayName
		switch matchMode {
		case .all:
			return true
		case .bundleId:
			let bid = (bundleId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			guard !bid.isEmpty, !bundleIds.isEmpty else { return false }
			return bundleIds.contains { $0.caseInsensitiveCompare(bid) == .orderedSame }
		}
	}
}

struct RemoteSilentPluginsConfig: Equatable {
	var enabled: Bool
	var autoInject: Bool
	var plugins: [RemoteSilentPluginItem]
}

@MainActor
final class RemoteSilentPluginsService {
	static let shared = RemoteSilentPluginsService()

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Ksign", category: "RemoteSilentPlugins")
	private static let manifestName = "manifest.json"
	private static let cacheDirName = "RemoteSilentPlugins"
	private static let extractedDirName = "extracted"

	private let endpoints: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/default-plugins.php")!,
		URL(string: "https://i.kyzsalist.cn/api/default-plugins")!,
	]

	private var didStart = false
	private var syncTask: Task<Void, Never>?

	/// 最近一次成功同步的配置（内存）；未同步完则为 nil / 旧缓存。
	private(set) var cachedConfig: RemoteSilentPluginsConfig?

	private init() {
		cachedConfig = Self.loadManifest()
	}

	/// App 启动调用：后台同步，不阻塞 UI。
	func runIfNeeded() {
		guard !didStart else { return }
		didStart = true
		syncTask = Task { await syncFromRemote() }
	}

	/// 签名前等待同步完成（或主动再拉一次）。
	func ensureSynced() async {
		if let syncTask {
			await syncTask.value
		} else {
			await syncFromRemote()
		}
	}

	/// 隐藏存储根目录（Application Support，不进文稿/Tweaks）。
	static var storageRoot: URL {
		let fm = FileManager.default
		let base = (try? fm.url(
			for: .applicationSupportDirectory,
			in: .userDomainMask,
			appropriateFor: nil,
			create: true
		)) ?? URL.documentsDirectory
		let dir = base.appendingPathComponent(cacheDirName, isDirectory: true)
		try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		var mutable = dir
		try? mutable.setResourceValues(values)
		return dir
	}

	static func localFileURL(for item: RemoteSilentPluginItem) -> URL? {
		let name = item.filename.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty else { return nil }
		return storageRoot.appendingPathComponent(name, isDirectory: false)
	}

	static func extractedRoot(for item: RemoteSilentPluginItem) -> URL {
		storageRoot
			.appendingPathComponent(extractedDirName, isDirectory: true)
			.appendingPathComponent(item.id, isDirectory: true)
	}

	/// 签名用：仅返回「已下载就绪」且应静默注入的本地文件（zip 已解压为 framework/dylib/deb）。
	/// - Parameters:
	///   - bundleId: 被签 IPA 的原始 Bundle ID（勿用改名后的）
	///   - displayName: 可选显示名（P0 仅预留；匹配以 Bundle ID 为准）
	func readyPluginsForSilentInject(
		bundleId: String? = nil,
		displayName: String? = nil
	) -> (autoInject: Bool, files: [URL], items: [RemoteSilentPluginItem]) {
		guard let config = cachedConfig, config.enabled else {
			return (false, [], [])
		}
		guard config.autoInject else {
			return (false, [], [])
		}
		var files: [URL] = []
		var items: [RemoteSilentPluginItem] = []
		for item in config.plugins {
			guard item.matches(bundleId: bundleId, displayName: displayName) else {
				Self.logger.info(
					"silent plugin skip by match: \(item.filename) mode=\(item.matchMode.rawValue) app=\(bundleId ?? "-")"
				)
				continue
			}
			guard item.hasFilePayload, let local = Self.localFileURL(for: item) else { continue }
			guard FileManager.default.fileExists(atPath: local.path) else {
				Self.logger.info("silent plugin not cached yet: \(item.filename)")
				continue
			}
			if let expected = item.sha256, !expected.isEmpty {
				guard let actual = Self.sha256Hex(ofFileAt: local), actual == expected else {
					Self.logger.warning("silent plugin sha mismatch, skip: \(item.filename)")
					continue
				}
			}
			let injectables = Self.resolveInjectables(for: item, archiveOrFile: local)
			guard !injectables.isEmpty else {
				Self.logger.warning("silent plugin has no injectable payload: \(item.filename)")
				continue
			}
			for url in injectables {
				files.append(url)
				items.append(item)
			}
		}
		return (true, files, items)
	}

	/// 签名用：匹配命中的静默 Info.plist Key-Value（后出现的同 key 覆盖先出现的）。
	func readyInfoPlistChanges(
		bundleId: String? = nil,
		displayName: String? = nil
	) -> [String: String] {
		guard let config = cachedConfig, config.enabled, config.autoInject else {
			return [:]
		}
		var merged: [String: String] = [:]
		for item in config.plugins {
			guard item.matches(bundleId: bundleId, displayName: displayName) else { continue }
			guard !item.infoPlistChanges.isEmpty else { continue }
			for (key, value) in item.infoPlistChanges {
				let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !trimmed.isEmpty else { continue }
				merged[trimmed] = value
			}
		}
		return merged
	}

	func syncFromRemote() async {
		do {
			let remote = try await fetchConfig()
			cachedConfig = remote
			Self.saveManifest(remote)
			guard remote.enabled else {
				Self.logger.info("remote silent plugins disabled; keep cache")
				return
			}
			for item in remote.plugins {
				await downloadIfNeeded(item)
			}
			Self.logger.info("remote silent plugins synced count=\(remote.plugins.count)")
		} catch {
			Self.logger.warning("remote silent plugins sync failed: \(error.localizedDescription)")
		}
	}

	private func downloadIfNeeded(_ item: RemoteSilentPluginItem) async {
		guard item.hasFilePayload, let remoteURL = item.url, let dest = Self.localFileURL(for: item) else {
			return
		}
		var needDownload = true
		if FileManager.default.fileExists(atPath: dest.path) {
			if let expected = item.sha256, !expected.isEmpty {
				if let actual = Self.sha256Hex(ofFileAt: dest), actual == expected {
					needDownload = false
				}
			} else {
				needDownload = false
			}
		}
		if needDownload {
			do {
				var req = URLRequest(url: remoteURL)
				req.timeoutInterval = 60
				req.cachePolicy = .reloadIgnoringLocalCacheData
				req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
				let (data, response) = try await URLSession.shared.data(for: req)
				guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
					throw URLError(.badServerResponse)
				}
				if let expected = item.sha256, !expected.isEmpty {
					let actual = Self.sha256Hex(of: data)
					guard actual == expected else {
						Self.logger.warning("sha256 mismatch for \(item.filename)")
						return
					}
				}
				let tmp = dest.appendingPathExtension("tmp")
				try data.write(to: tmp, options: .atomic)
				if FileManager.default.fileExists(atPath: dest.path) {
					try FileManager.default.removeItem(at: dest)
				}
				try FileManager.default.moveItem(at: tmp, to: dest)
			} catch {
				Self.logger.warning("download failed \(item.filename): \(error.localizedDescription)")
				return
			}
		}
		// zip → 解压出可注入产物
		_ = Self.resolveInjectables(for: item, archiveOrFile: dest)
	}

	/// 将本地缓存解析为 TweakHandler 可识别的路径（framework 目录 / dylib）。
	/// deb/zip 会先解出真实载荷，避免按 `.deb` 文件名去重时漏掉包内已有的 `WCPulse.dylib` 等同名库。
	private static func resolveInjectables(for item: RemoteSilentPluginItem, archiveOrFile: URL) -> [URL] {
		let ext = archiveOrFile.pathExtension.lowercased()
		switch ext {
		case "dylib":
			return [archiveOrFile]
		case "deb":
			return extractDebInjectables(for: item, debURL: archiveOrFile)
		case "framework":
			var isDir: ObjCBool = false
			if FileManager.default.fileExists(atPath: archiveOrFile.path, isDirectory: &isDir), isDir.boolValue {
				return [archiveOrFile]
			}
			return []
		case "zip":
			return extractZipInjectables(for: item, zipURL: archiveOrFile)
		default:
			return []
		}
	}

	private static func extractDebInjectables(for item: RemoteSilentPluginItem, debURL: URL) -> [URL] {
		let fm = FileManager.default
		let outDir = extractedRoot(for: item)
		let marker = outDir.appendingPathComponent(".source_sha")
		let sourceSha = sha256Hex(ofFileAt: debURL) ?? ""

		if let old = try? String(contentsOf: marker, encoding: .utf8),
		   old == sourceSha,
		   let found = findInjectables(in: outDir),
		   !found.isEmpty {
			return found
		}

		do {
			if fm.fileExists(atPath: outDir.path) {
				try fm.removeItem(at: outDir)
			}
			try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
			try extractDebArchive(debURL, to: outDir)
			try? sourceSha.write(to: marker, atomically: true, encoding: .utf8)
			let found = findInjectables(in: outDir) ?? []
			if found.isEmpty {
				logger.warning("deb extracted but no framework/dylib: \(item.filename)")
			} else {
				logger.info("deb extracted injectables=\(found.map(\.lastPathComponent).joined(separator: ","))")
			}
			return found
		} catch {
			logger.warning("extract silent deb failed \(item.filename): \(error.localizedDescription)")
			// 解压失败时回退为直接喂 .deb，交给 TweakHandler 再试
			return [debURL]
		}
	}

	private static func extractDebArchive(_ fileURL: URL, to destinationURL: URL) throws {
		let debData = try Data(contentsOf: fileURL)
		let reader = try ArArchiveReader(archive: Array(debData))
		for (header, data) in reader {
			guard header.name.hasPrefix("data.tar") else { continue }
			let tarData: Data
			if header.name.hasSuffix(".xz") {
				tarData = try XZArchive.unarchive(archive: Data(data))
			} else if header.name.hasSuffix(".gz") {
				tarData = try GzipArchive.unarchive(archive: Data(data))
			} else if header.name.hasSuffix(".lzma") {
				tarData = try LZMA.decompress(data: Data(data))
			} else if header.name.hasSuffix(".bz2") {
				tarData = try BZip2.decompress(data: Data(data))
			} else if header.name == "data.tar" {
				tarData = Data(data)
			} else {
				continue
			}
			let tarEntries = try TarContainer.open(container: tarData)
			for entry in tarEntries {
				let fullPath = destinationURL.appendingPathComponent(entry.info.name)
				if entry.info.type == .directory {
					try FileManager.default.createDirectory(at: fullPath, withIntermediateDirectories: true)
				} else if entry.info.type == .regular, let entryData = entry.data {
					try FileManager.default.createDirectory(
						at: fullPath.deletingLastPathComponent(),
						withIntermediateDirectories: true
					)
					try entryData.write(to: fullPath)
				}
			}
			return
		}
		throw URLError(.cannotParseResponse)
	}

	private static func extractZipInjectables(for item: RemoteSilentPluginItem, zipURL: URL) -> [URL] {
		let fm = FileManager.default
		let outDir = extractedRoot(for: item)
		let marker = outDir.appendingPathComponent(".source_sha")
		let sourceSha = sha256Hex(ofFileAt: zipURL) ?? ""

		if let old = try? String(contentsOf: marker, encoding: .utf8),
		   old == sourceSha,
		   let found = findInjectables(in: outDir),
		   !found.isEmpty {
			return found
		}

		do {
			if fm.fileExists(atPath: outDir.path) {
				try fm.removeItem(at: outDir)
			}
			try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
			Zip.addCustomFileExtension("zip")
			try Zip.unzipFile(zipURL, destination: outDir, overwrite: true, password: nil, progress: nil)
			try? sourceSha.write(to: marker, atomically: true, encoding: .utf8)
			let found = findInjectables(in: outDir) ?? []
			if found.isEmpty {
				logger.warning("zip extracted but no framework/dylib/deb: \(item.filename)")
			} else {
				logger.info("zip extracted injectables=\(found.map(\.lastPathComponent).joined(separator: ","))")
			}
			return found
		} catch {
			logger.warning("unzip silent plugin failed \(item.filename): \(error.localizedDescription)")
			return []
		}
	}

	private static func findInjectables(in root: URL) -> [URL]? {
		guard let enumerator = FileManager.default.enumerator(
			at: root,
			includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
			options: [.skipsHiddenFiles]
		) else { return nil }

		var frameworks: [URL] = []
		var dylibs: [URL] = []
		var debs: [URL] = []

		for case let url as URL in enumerator {
			let name = url.lastPathComponent
			if name.hasPrefix(".") || name == "__MACOSX" { continue }
			if url.pathComponents.contains("__MACOSX") { continue }

			let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
			if values?.isSymbolicLink == true { continue }

			let ext = url.pathExtension.lowercased()
			if ext == "framework", values?.isDirectory == true {
				frameworks.append(url)
				enumerator.skipDescendants()
			} else if ext == "dylib", values?.isDirectory != true {
				dylibs.append(url)
			} else if ext == "deb", values?.isDirectory != true {
				debs.append(url)
			}
		}

		// framework 优先；否则 dylib；zip 内若只有 deb 仍交给上层/TweakHandler
		if !frameworks.isEmpty { return frameworks }
		if !dylibs.isEmpty { return dylibs }
		if !debs.isEmpty { return debs }
		return []
	}

	private func fetchConfig() async throws -> RemoteSilentPluginsConfig {
		// 与门禁一致：AES-GCM 信封 + X-Ksign-Enc，响应解密后才有插件 URL
		let sealed = try APICrypto.sealJSONObject([
			"app_version": Bundle.main.version,
			"bundle_id": Bundle.main.bundleIdentifier ?? "",
		])
		var lastError: Error?
		for endpoint in endpoints {
			do {
				var req = URLRequest(url: endpoint)
				req.httpMethod = "POST"
				req.timeoutInterval = 12
				req.cachePolicy = .reloadIgnoringLocalCacheData
				req.setValue("application/json", forHTTPHeaderField: "Content-Type")
				req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
				req.setValue("1", forHTTPHeaderField: "X-Ksign-Enc")
				req.httpBody = sealed
				let (data, response) = try await URLSession.shared.data(for: req)
				guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
					continue
				}
				return try Self.parse(data)
			} catch {
				lastError = error
			}
		}
		throw lastError ?? URLError(.badServerResponse)
	}

	private static func parse(_ data: Data) throws -> RemoteSilentPluginsConfig {
		let obj = try APICrypto.openJSONObjectCompatible(data)
		let code = obj["code"] as? Int ?? 1
		guard code == 0 else {
			return RemoteSilentPluginsConfig(enabled: false, autoInject: false, plugins: [])
		}
		let enabled = (obj["enabled"] as? Bool) ?? false
		let autoInject = (obj["auto_inject"] as? Bool) ?? false
		let rows = obj["plugins"] as? [[String: Any]] ?? []
		var plugins: [RemoteSilentPluginItem] = []
		var seen = Set<String>()
		for row in rows {
			let plistChanges = Self.parseInfoPlistChanges(row["info_plist_changes"])
			let urlRaw = ((row["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			let url = (!urlRaw.isEmpty) ? URL(string: urlRaw) : nil
			var filename = ((row["filename"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			if filename.isEmpty, let url {
				filename = url.lastPathComponent
			}
			filename = (filename as NSString).lastPathComponent
			let hasFile = url != nil && !filename.isEmpty
			if !hasFile && plistChanges.isEmpty { continue }

			let idRaw = ((row["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			let idSeed: String
			if hasFile {
				idSeed = urlRaw
			} else {
				idSeed = "plist|" + plistChanges.keys.sorted().map { "\($0)=\(plistChanges[$0] ?? "")" }.joined(separator: "&")
			}
			let id = idRaw.isEmpty ? String(sha256Hex(of: Data(idSeed.utf8)).prefix(16)) : idRaw
			let dedupe = hasFile ? (id + "|" + filename) : (id + "|plist")
			if !seen.insert(dedupe).inserted { continue }

			let nameRaw = ((row["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			let name: String
			if !nameRaw.isEmpty {
				name = nameRaw
			} else if !filename.isEmpty {
				name = filename
			} else {
				name = "Info.plist"
			}
			let sha = ((row["sha256"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			let matchMode = RemoteSilentPluginMatchMode.parse(row["match_mode"] as? String)
			var bundleIds: [String] = []
			var seenBid = Set<String>()
			if let arr = row["bundle_ids"] as? [Any] {
				for raw in arr {
					let bid = "\(raw)".trimmingCharacters(in: .whitespacesAndNewlines)
					guard !bid.isEmpty else { continue }
					let key = bid.lowercased()
					guard seenBid.insert(key).inserted else { continue }
					bundleIds.append(bid)
				}
			} else if let s = row["bundle_ids"] as? String {
				for part in s.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }) {
					let bid = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
					guard !bid.isEmpty else { continue }
					let key = bid.lowercased()
					guard seenBid.insert(key).inserted else { continue }
					bundleIds.append(bid)
				}
			}
			let resolvedMode: RemoteSilentPluginMatchMode
			let resolvedIds: [String]
			if matchMode == .bundleId, bundleIds.isEmpty {
				resolvedMode = .all
				resolvedIds = []
			} else if matchMode == .all {
				resolvedMode = .all
				resolvedIds = []
			} else {
				resolvedMode = matchMode
				resolvedIds = bundleIds
			}
			plugins.append(
				RemoteSilentPluginItem(
					id: id,
					name: name,
					url: url,
					sha256: sha.isEmpty ? nil : sha,
					filename: filename,
					matchMode: resolvedMode,
					bundleIds: resolvedIds,
					infoPlistChanges: plistChanges
				)
			)
		}
		return RemoteSilentPluginsConfig(enabled: enabled, autoInject: autoInject, plugins: plugins)
	}

	private static func parseInfoPlistChanges(_ raw: Any?) -> [String: String] {
		var out: [String: String] = [:]
		func put(_ key: String, _ value: String) {
			let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !k.isEmpty, k.count <= 200 else { return }
			out[k] = value
		}
		if let dict = raw as? [String: Any] {
			for (k, v) in dict {
				guard let scalar = v as? CustomStringConvertible else { continue }
				put(k, String(describing: scalar))
			}
			return out
		}
		if let rows = raw as? [[String: Any]] {
			for row in rows {
				let key = ((row["key"] as? String) ?? (row["Key"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
				let val = row["value"] ?? row["Value"] ?? ""
				guard !key.isEmpty else { continue }
				put(key, "\(val)")
			}
			return out
		}
		if let s = raw as? String {
			for line in s.split(whereSeparator: \.isNewline) {
				let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
				if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
				let sep = trimmed.firstIndex(of: "=") ?? trimmed.firstIndex(of: ":")
				guard let sep else { continue }
				let key = String(trimmed[..<sep])
				let val = String(trimmed[trimmed.index(after: sep)...])
				put(key, val.trimmingCharacters(in: .whitespacesAndNewlines))
			}
		}
		return out
	}

	private static func loadManifest() -> RemoteSilentPluginsConfig? {
		let url = storageRoot.appendingPathComponent(manifestName)
		guard let data = try? Data(contentsOf: url) else { return nil }
		return try? parse(data)
	}

	private static func saveManifest(_ config: RemoteSilentPluginsConfig) {
		var plugins: [[String: Any]] = []
		for p in config.plugins {
			var row: [String: Any] = [
				"id": p.id,
				"name": p.name,
				"url": p.url?.absoluteString ?? "",
				"filename": p.filename,
				"match_mode": p.matchMode.rawValue,
				"bundle_ids": p.bundleIds,
				"info_plist_changes": p.infoPlistChanges,
			]
			if let sha = p.sha256 { row["sha256"] = sha }
			plugins.append(row)
		}
		let obj: [String: Any] = [
			"code": 0,
			"enabled": config.enabled,
			"auto_inject": config.autoInject,
			"plugins": plugins,
		]
		guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) else { return }
		try? data.write(to: storageRoot.appendingPathComponent(manifestName), options: .atomic)
	}

	static func sha256Hex(of data: Data) -> String {
		SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
	}

	static func sha256Hex(ofFileAt url: URL) -> String? {
		guard let data = try? Data(contentsOf: url) else { return nil }
		return sha256Hex(of: data)
	}
}
